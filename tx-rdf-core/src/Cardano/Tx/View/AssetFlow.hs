{-# LANGUAGE RecordWildCards #-}

{- |
Module      : Cardano.Tx.View.AssetFlow
Description : asset-flow projection of one transaction of a canonical graph.
License     : Apache-2.0

Implements the @asset-flow@ view contract (see @views\/asset-flow.rq@):
a flat TSV summary of the value one transaction moves. The transaction
is chosen by its full id; a graph that holds several transactions is
refused unless one is named.

Row format (tab-separated, terminated by a newline):

@
kind  tx  ref  asset  label  quantity  party  trust
@

* @kind@: @fee@, @donation@, @deposit@, @input@, @output@, @mint@,
  @withdrawal@ or @refund@. Rows come in that order, inputs and outputs in
  their body order. The @donation@ row exists only when the transaction
  donates to the treasury (body field 22) and is rendered like @fee@: ref,
  label and party @-@, asset @ada@, the donated lovelace, trust @body@.
  A @deposit@ row is one deposit the transaction pays (a stake, pool or
  DRep registration certificate, or a proposal) and a @refund@ row one it
  takes back (a stake or DRep deregistration certificate). Both are
  rendered like @fee@, with the certificate class or @Proposal@ as ref and
  the deposit the graph carries as quantity, @\<unknown\>@ when it carries
  none (a pool registration, an older registration or deregistration form).
  Certificates come before proposals, each in body order.
* @tx@: the 64-hex id of the selected transaction.
* @ref@: an input's out-ref @txid#index@, an output's index, a
  withdrawal's reward account (bech32), what a deposit or refund is for
  (a certificate class or @Proposal@), else @-@.
* @asset@: @ada@ or @\<policy hex\>.\<asset name hex\>@.
* @label@: the label of the @cardano:Entity@ that declares the asset,
  else @-@.
* @quantity@: an integer; @\<unresolved\>@ for an input with no entry;
  @\<unknown\>@ for a deposit or refund whose amount the graph does not
  carry.
* @party@: an output's address, followed by @(label)@ when an entity
  declares its payment credential; a resolved input's address; the
  literal @\<mint\>@; a withdrawal account's label or credential hash;
  else @-@.
* @trust@: @body@ for what the signed transaction body states;
  @resolved@ for an input value taken from the operator-supplied UTxO
  map; @unresolved@ for an input with no such entry, which has one row
  with asset @-@ and no value.

No row pairs an input with an output: input rows name no destination
and output rows name no source. A fact the graph does not carry is
printed as @\<unknown\>@.
-}
module Cardano.Tx.View.AssetFlow (
    -- * Selection
    TxIdHex,
    txIdHexText,
    parseTxIdHex,

    -- * Refusals
    AssetFlowRefusal (..),
    renderAssetFlowRefusal,

    -- * Projection
    renderAssetFlowOf,
) where

import Control.Applicative ((<|>))
import Control.Monad (guard)
import Data.Bits ((.|.))
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Base16 qualified as Base16
import Data.Char (isControl, isDigit)
import Data.Containers.ListUtils (nubOrd)
import Data.List (find, sortOn)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, listToMaybe, mapMaybe)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding

import Cardano.Ledger.Api.Tx.Cert (
    pattern RegTxCert,
    pattern UnRegTxCert,
 )
import Cardano.Ledger.Binary (decodeFull')
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (TxCert, eraProtVerLow)

import Cardano.Tx.Bech32 (encodeBech32Text)
import Cardano.Tx.View.Turtle (
    Graph,
    Object (..),
    Predicate (..),
    Subject (..),
    findAllObjects,
    findFirstObject,
    lookupPreds,
 )

----------------------------------------------------------------------
-- Selection
----------------------------------------------------------------------

-- | A transaction id: 64 lowercase hex digits.
newtype TxIdHex = TxIdHex
    { txIdHexText :: Text
    -- ^ The 64 hex digits.
    }
    deriving stock (Eq, Ord, Show)

-- | Accept exactly 64 lowercase hex digits.
parseTxIdHex :: Text -> Either AssetFlowRefusal TxIdHex
parseTxIdHex t
    | Text.length t == 64 && Text.all isLowerHex t = Right (TxIdHex t)
    | otherwise = Left (MalformedTxId t)
  where
    isLowerHex c = isDigit c || (c >= 'a' && c <= 'f')

----------------------------------------------------------------------
-- Refusals
----------------------------------------------------------------------

-- | Why no rows were rendered.
data AssetFlowRefusal
    = -- | The graph holds no transaction with a transaction id.
      NoTransaction
    | -- | No transaction was named and the graph holds several.
      SeveralTransactions [TxIdHex]
    | -- | The named transaction is not in the graph.
      TransactionNotInGraph TxIdHex
    | -- | The selection is not a transaction id.
      MalformedTxId Text
    deriving stock (Eq, Show)

-- | A refusal as one line.
renderAssetFlowRefusal :: AssetFlowRefusal -> Text
renderAssetFlowRefusal = \case
    NoTransaction ->
        "asset-flow: the graph holds no transaction with a transaction id"
    SeveralTransactions ids ->
        "asset-flow: the graph holds several transactions, name one: "
            <> Text.unwords (map txIdHexText ids)
    TransactionNotInGraph txid ->
        "asset-flow: transaction "
            <> txIdHexText txid
            <> " is not in the graph"
    MalformedTxId t ->
        "asset-flow: not a transaction id (64 lowercase hex digits): "
            <> oneField t

----------------------------------------------------------------------
-- Projection
----------------------------------------------------------------------

{- | Render the asset-flow rows of the named transaction, or of the
only transaction when none is named.
-}
renderAssetFlowOf ::
    Maybe TxIdHex -> Graph -> Either AssetFlowRefusal ByteString
renderAssetFlowOf wanted g = do
    (txid, tx) <- select wanted g
    pure . TextEncoding.encodeUtf8 . Text.concat $
        map (renderRow txid) (rows (entityLabels g) g tx)

select ::
    Maybe TxIdHex ->
    Graph ->
    Either AssetFlowRefusal (TxIdHex, Subject)
select wanted g = case wanted of
    Just txid ->
        maybe
            (Left (TransactionNotInGraph txid))
            (Right . (txid,))
            (lookup txid identified)
    Nothing -> case (transactions, identified) of
        (_, []) -> Left NoTransaction
        ([_], [only]) -> Right only
        _ -> Left (SeveralTransactions (map fst identified))
  where
    transactions =
        [ s
        | (s, preds) <- Map.toList g
        , (PA, OIri "cardano:Transaction") `elem` preds
        ]
    identified =
        [ (txid, s)
        | s <- transactions
        , Just txid <- [txIdOf g s]
        ]

-- | The id behind a subject's @cardano:hasTxId@ identifier.
txIdOf :: Graph -> Subject -> Maybe TxIdHex
txIdOf g s = do
    identifier <- resource g "cardano:hasTxId" s
    hex <- string g "cardano:bytesHex" identifier
    either (const Nothing) Just (parseTxIdHex hex)

----------------------------------------------------------------------
-- Rows
----------------------------------------------------------------------

-- | One row, without the transaction id every row shares.
data Row = Row
    { rowKind :: Text
    , rowRef :: Text
    , rowAsset :: Text
    , rowLabel :: Text
    , rowQuantity :: Text
    , rowParty :: Text
    , rowTrust :: Text
    }

renderRow :: TxIdHex -> Row -> Text
renderRow txid Row{..} =
    Text.intercalate
        "\t"
        [ rowKind
        , txIdHexText txid
        , rowRef
        , rowAsset
        , rowLabel
        , rowQuantity
        , rowParty
        , rowTrust
        ]
        <> "\n"

rows :: Map Subject Text -> Graph -> Subject -> [Row]
rows labels g tx =
    feeRow g tx
        : donationRows g tx
            <> depositRows
            <> concatMap (inputRows labels g) (edges "cardano:hasInput")
            <> concatMap
                (outputRows labels g)
                (sortOn outputIndex (edges "cardano:hasOutput"))
            <> map (mintRow labels g) (edges "cardano:hasMint")
            <> map (withdrawalRow labels g) (edges "cardano:hasWithdrawal")
            <> refundRows
  where
    -- A graph is a set of triples: a repeated edge is the same edge.
    edges predicate = nubOrd (resources g predicate tx)
    outputIndex = integer g "cardano:hasIndex"
    moved = movements g (edges "cardano:hasCertificate") (edges "cardano:hasProposal")
    depositRows = [row | (Paid, row) <- moved]
    refundRows = [row | (Taken, row) <- moved]

feeRow :: Graph -> Subject -> Row
feeRow g tx =
    Row "fee" none ada none (amount g "cardano:hasFee" tx) none body

-- | The treasury donation, rendered like the fee; none when the body has none.
donationRows :: Graph -> Subject -> [Row]
donationRows g tx =
    [ Row "donation" none ada none (showText lovelace) none body
    | lovelace <- maybe [] pure (integer g "cardano:hasDonation" tx)
    ]

inputRows :: Map Subject Text -> Graph -> Subject -> [Row]
inputRows labels g input =
    case resource g "cardano:resolvedTo" input of
        Nothing ->
            [ Row
                "input"
                outRef
                none
                none
                unresolved
                unresolved
                "unresolved"
            ]
        Just spent ->
            let source = address g spent
             in [ Row "input" outRef asset label quantity source "resolved"
                | (asset, label, quantity) <- value labels g spent
                ]
  where
    outRef = fromMaybe unknown $ do
        ref <- resource g "cardano:fromTxOutRef" input
        txid <- txIdOf g ref
        index <- integer g "cardano:hasIndex" ref
        pure (txIdHexText txid <> "#" <> showText index)

outputRows :: Map Subject Text -> Graph -> Subject -> [Row]
outputRows labels g output =
    [ Row "output" index asset label quantity destination body
    | (asset, label, quantity) <- value labels g output
    ]
  where
    index = amount g "cardano:hasIndex" output
    destination = address g output <> maybe "" parenthesised owner
    parenthesised label = " (" <> label <> ")"
    owner = do
        addr <- resource g "cardano:atAddress" output
        credential <- resource g "cardano:hasPaymentCredential" addr
        identifier <- resource g "cardano:hasIdentifier" credential
        Map.lookup identifier labels

mintRow :: Map Subject Text -> Graph -> Subject -> Row
mintRow labels g mint =
    Row "mint" none asset label quantity "<mint>" body
  where
    (asset, label) =
        assetIdentity labels g (resource g "cardano:mintsAsset" mint)
    quantity = amount g "cardano:quantity" mint

withdrawalRow :: Map Subject Text -> Graph -> Subject -> Row
withdrawalRow labels g withdrawal =
    Row
        "withdrawal"
        (fromMaybe unknown rewardAccount)
        ada
        none
        (amount g "cardano:lovelace" withdrawal)
        (fromMaybe unknown party)
        body
  where
    account = resource g "cardano:withdrawalAccount" withdrawal
    party = do
        identifier <- account
        Map.lookup identifier labels
            <|> string g "cardano:bytesHex" identifier
    rewardAccount = do
        identifier <- account
        kind <- string g "cardano:leafType" identifier >>= headerKind
        network <- integer g "cardano:network" withdrawal
        (prefix, networkId) <- case network of
            0 -> Just ("stake_test", 0)
            1 -> Just ("stake", 1)
            _ -> Nothing
        hash <- string g "cardano:bytesHex" identifier >>= fromHex
        pure $
            encodeBech32Text prefix (BS.cons (kind .|. networkId) hash)
    -- CIP-19 reward account headers.
    headerKind = \case
        "StakeKey" -> Just 0xe0
        "StakeScript" -> Just 0xf0
        _ -> Nothing
    fromHex =
        either (const Nothing) Just
            . Base16.decode
            . TextEncoding.encodeUtf8

----------------------------------------------------------------------
-- Deposits and refunds
----------------------------------------------------------------------

-- | Which way a deposit moves.
data Direction
    = -- | Paid by the transaction.
      Paid
    | -- | Taken back by the transaction.
      Taken
    deriving stock (Eq)

{- | The deposits and refunds of the certificates, then of the proposals,
in body order. Every row is rendered like the fee; its reference names
what the deposit is for, its quantity is the deposit the graph carries
for it, or unknown.
-}
movements :: Graph -> [Subject] -> [Subject] -> [(Direction, Row)]
movements g certificates proposals =
    mapMaybe certificateMovement certificates
        <> [ (Paid, movementRow "deposit" "Proposal" proposal)
           | proposal <- proposals
           , hasClass proposal "Proposal"
           ]
  where
    certificateMovement cert =
        case find (hasClass cert) paidCertificates of
            Just name -> Just (Paid, movementRow "deposit" name cert)
            Nothing -> case find (hasClass cert) takenCertificates of
                Just name -> Just (Taken, movementRow "refund" name cert)
                Nothing -> legacyMovement cert
    -- An older form carries no deposit: the amount is not in the graph.
    legacyMovement cert = do
        (direction, name) <- legacyForm cert
        pure $ case direction of
            Paid -> (Paid, movementRow "deposit" name cert)
            Taken -> (Taken, movementRow "refund" name cert)
    legacyForm cert = do
        guard (hasClass cert "OpaqueLeaf")
        guard (string g "cardano:leafType" cert == Just "ConwayLegacyCertPassThrough")
        bytes <-
            string g "cardano:hasRawBytes" cert
                >>= either (const Nothing) Just
                    . Base16.decode
                    . TextEncoding.encodeUtf8
        decoded <-
            either (const Nothing) Just $
                decodeFull' (eraProtVerLow @ConwayEra) bytes
        case (decoded :: TxCert ConwayEra) of
            RegTxCert _ -> Just (Paid, "LegacyRegistration")
            UnRegTxCert _ -> Just (Taken, "LegacyDeregistration")
            _ -> Nothing
    hasClass subject name =
        (PA, OIri ("cardano:" <> name)) `elem` lookupPreds subject g
    movementRow kind name subject =
        Row
            kind
            name
            ada
            none
            (amount g "cardano:hasDeposit" subject)
            none
            body

-- | The certificate classes that pay a deposit.
paidCertificates :: [Text]
paidCertificates =
    [ "RegDeposit"
    , "StakeRegDeleg"
    , "VoteRegDeleg"
    , "StakeVoteRegDeleg"
    , "RegDRep"
    , "PoolRegistration"
    ]

-- | The certificate classes that take a deposit back.
takenCertificates :: [Text]
takenCertificates = ["UnRegDeposit", "UnRegDRep"]

----------------------------------------------------------------------
-- Values, assets and addresses
----------------------------------------------------------------------

{- | @(asset, label, quantity)@ of an output-shaped node: ada first,
then every native asset in its list.
-}
value :: Map Subject Text -> Graph -> Subject -> [(Text, Text, Text)]
value labels g holder =
    (ada, none, amount g "cardano:lovelace" holder)
        : [ (asset, label, amount g "cardano:quantity" entry)
          | entry <- assetList
          , let (asset, label) = assetIdentity labels g (Just entry)
          ]
  where
    assetList =
        maybe [] walk (resource g "cardano:hasAssetValue" holder)
    walk cell =
        maybe [] pure (resource g "rdf:first" cell)
            <> maybe [] walk (resource g "rdf:rest" cell)

-- | The full identity of an asset node, and its label.
assetIdentity ::
    Map Subject Text -> Graph -> Maybe Subject -> (Text, Text)
assetIdentity labels g node =
    ( maybe unknown dotted hex
    , fromMaybe none (identifier >>= (`Map.lookup` labels))
    )
  where
    identifier = node >>= resource g "cardano:hasIdentifier"
    hex = identifier >>= string g "cardano:bytesHex"
    -- A policy id is 28 bytes; the rest is the asset name.
    dotted h = Text.take 56 h <> "." <> Text.drop 56 h

address :: Graph -> Subject -> Text
address g holder =
    fromMaybe unknown $
        resource g "cardano:atAddress" holder
            >>= string g "cardano:bech32"

----------------------------------------------------------------------
-- Entity labels
----------------------------------------------------------------------

-- | Identifier node to the label of the entity that declares it.
entityLabels :: Graph -> Map Subject Text
entityLabels g =
    Map.fromList
        [ (identifier, oneField label)
        | (entity, preds) <- Map.toList g
        , (PA, OIri "cardano:Entity") `elem` preds
        , Just label <- [string g "rdfs:label" entity]
        , identifier <- resources g "cardano:hasIdentifier" entity
        ]

{- | Keep free text inside its field: a tab or a line break in an
operator's label would otherwise add fields or rows.
-}
oneField :: Text -> Text
oneField = Text.map (\c -> if isControl c then ' ' else c)

----------------------------------------------------------------------
-- Cells
----------------------------------------------------------------------

ada, body, none, unknown, unresolved :: Text
ada = "ada"
body = "body"
none = "-"
unknown = "<unknown>"
unresolved = "<unresolved>"

showText :: Integer -> Text
showText = Text.pack . show

amount :: Graph -> Text -> Subject -> Text
amount g predicate = maybe unknown showText . integer g predicate

----------------------------------------------------------------------
-- Graph lookups
----------------------------------------------------------------------

resources :: Graph -> Text -> Subject -> [Subject]
resources g predicate s =
    mapMaybe asResource (findAllObjects s (PIri predicate) g)
  where
    asResource = \case
        OBnode n -> Just (SBnode n)
        OIri n
            | n == "rdf:nil" -> Nothing
            | otherwise -> Just (SIri n)
        _ -> Nothing

resource :: Graph -> Text -> Subject -> Maybe Subject
resource g predicate = listToMaybe . resources g predicate

string :: Graph -> Text -> Subject -> Maybe Text
string g predicate s =
    listToMaybe
        [ v
        | (p, OStringLit v) <- lookupPreds s g
        , p == PIri predicate
        ]

integer :: Graph -> Text -> Subject -> Maybe Integer
integer g predicate s = case findFirstObject s (PIri predicate) g of
    Just (OIntLit i) -> Just i
    _ -> Nothing
