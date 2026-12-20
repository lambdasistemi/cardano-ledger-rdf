{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.Tx.Graph.Emit.RedeemerFixtures
Description : Transactions with redeemers, and the graph the emitter writes for them.
License     : Apache-2.0

Shared by the specs of the redeemer link and typing (issue 123): small
transactions whose redeemers drive inputs, policies, withdrawals,
certificates, votes and proposals, built with the transaction DSL so the
index of each redeemer is the one the ledger assigns, and the parsed graph
of what the emitter writes for them.
-}
module Cardano.Tx.Graph.Emit.RedeemerFixtures (
    -- * Transactions
    Raw (..),
    scriptHashOf,
    hexOfScript,
    scriptInput,
    hexOfTxId,
    scriptOutputOf,
    resolving,
    scriptAccount,
    scriptDelegation,
    withRedeemer,
    redeemersOf,
    govActionIdOf,

    -- * The emitted graph
    emittedWith,
    emittedWithEntities,

    -- * Reading redeemers from a graph
    RedeemerNode (..),
    redeemerNodes,
    literalText,
    outRefOf,
    identifierOf,
    blankLabel,

    -- * A blueprint typing the redeemer
    redeemerBlueprint,
    blueprintFor,
) where

import Data.ByteString.Lazy qualified as BSL
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Lens.Micro (over, (^.))
import PlutusCore.Data qualified as PLC
import PlutusTx.Builtins.Internal (BuiltinData (..))
import PlutusTx.IsData.Class (ToData (..))
import Text.Read (readMaybe)

import Cardano.Crypto.Hash (hashFromStringAsHex)
import Cardano.Ledger.Address (AccountAddress (..), AccountId (..), Addr (..))
import Cardano.Ledger.Alonzo.Scripts (AsIx)
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..))
import Cardano.Ledger.Api.Tx (witsTxL)
import Cardano.Ledger.Api.Tx.Cert (TxCert, pattern DelegStakeTxCert)
import Cardano.Ledger.Api.Tx.Out (TxOut, mkBasicTxOut)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL)
import Cardano.Ledger.BaseTypes (Network (Testnet))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Governance (GovActionId (..), GovActionIx (..))
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose)
import Cardano.Ledger.Credential (
    Credential (ScriptHashObj),
    StakeReference (StakeRefNull),
 )
import Cardano.Ledger.Hashes (ScriptHash (..), unsafeMakeSafeHash)
import Cardano.Ledger.Keys (KeyHash (..), KeyRole (StakePool))
import Cardano.Ledger.Mary.Value (MaryValue (..), MultiAsset (..))
import Cardano.Ledger.Plutus.Data (Data (..))
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))

import Cardano.Tx.Blueprint (Blueprint, parseBlueprintJSON)
import Cardano.Tx.Decode (ConwayTx)
import Cardano.Tx.Graph.Emit (
    EmitFormat (Turtle),
    ResolvedUTxO,
    emit,
    renderEmitError,
    serialize,
 )
import Cardano.Tx.Graph.Rules.Load.Types (EntityDecl)
import Cardano.Tx.Shacl (
    Literal (..),
    Term (..),
    Triple (..),
    defaultLimits,
    graphTriples,
    readTurtleGraph,
    renderRefusal,
 )

import Cardano.Tx.Graph.Emit.PlutusDataFixtures (
    Index,
    cardano,
    objectOf,
    objectsOf,
    rdfType,
    txInOf,
 )

-- | Plutus data as the redeemer of the transaction DSL, unchanged.
newtype Raw = Raw PLC.Data

instance ToData Raw where
    toBuiltinData (Raw d) = BuiltinData d

twoHex :: Int -> String
twoHex n = [digit (n `div` 16), digit (n `mod` 16)]
  where
    digit k = "0123456789abcdef" !! k

-- | The script hash made of the byte @n@, 28 times.
scriptHashOf :: Int -> ScriptHash
scriptHashOf n =
    ScriptHash (fromJust (hashFromStringAsHex (hexOfScript n)))

-- | The hex of 'scriptHashOf'.
hexOfScript :: Int -> String
hexOfScript n = concat (replicate 28 (twoHex n))

-- | The input of the transaction whose id is the byte @n@, 32 times.
scriptInput :: Int -> Integer -> TxIn
scriptInput n = txInOf (hexOfTxId n)

-- | The hex of the id of the transaction of 'scriptInput'.
hexOfTxId :: Int -> String
hexOfTxId n = concat (replicate 32 (twoHex n))

-- | An output at the address of the given script.
scriptOutputOf :: ScriptHash -> TxOut ConwayEra
scriptOutputOf sh =
    mkBasicTxOut
        (Addr Testnet (ScriptHashObj sh) StakeRefNull)
        (MaryValue (Coin 2_000_000) (MultiAsset mempty))

-- | The outputs the given inputs spend, each at the address of its script.
resolving :: [(TxIn, ScriptHash)] -> ResolvedUTxO
resolving pairs = Map.fromList [(i, scriptOutputOf sh) | (i, sh) <- pairs]

-- | The reward account of the script @n@.
scriptAccount :: Int -> AccountAddress
scriptAccount n =
    AccountAddress Testnet (AccountId (ScriptHashObj (scriptHashOf n)))

-- | A stake delegation of the credential of the script @n@.
scriptDelegation :: Int -> TxCert ConwayEra
scriptDelegation n =
    DelegStakeTxCert
        (ScriptHashObj (scriptHashOf n))
        (KeyHash (fromJust (hashFromStringAsHex (concat (replicate 28 "aa")))) :: KeyHash StakePool)

-- | The governance action @n@ of an unrelated transaction.
govActionIdOf :: Int -> Integer -> GovActionId
govActionIdOf n ix =
    GovActionId
        (TxId (unsafeMakeSafeHash (fromJust (hashFromStringAsHex (concat (replicate 32 (twoHex n)))))))
        (GovActionIx (fromInteger ix))

-- | The transaction with one more redeemer, at the given purpose.
withRedeemer :: ConwayPlutusPurpose AsIx ConwayEra -> PLC.Data -> ConwayTx -> ConwayTx
withRedeemer purpose datum =
    over (witsTxL . rdmrsTxWitsL) $ \(Redeemers redeemers) ->
        Redeemers
            ( Map.insert
                purpose
                (Data datum, ExUnits 1 1)
                redeemers
            )

-- | The redeemers of the ledger: purpose with its index, and the data.
redeemersOf :: ConwayTx -> [(ConwayPlutusPurpose AsIx ConwayEra, PLC.Data)]
redeemersOf tx =
    [ (purpose, getData datum)
    | (purpose, (datum, _)) <- Map.toAscList redeemers
    ]
  where
    Redeemers redeemers = tx ^. witsTxL . rdmrsTxWitsL
    getData (Data d) = d

{- | The triples of the Turtle the emitter writes for a transaction, with
the given blueprints and resolved inputs.
-}
emittedWith ::
    [(ScriptHash, Blueprint, Text)] -> ResolvedUTxO -> ConwayTx -> IO [Triple]
emittedWith = emittedWithEntities []

-- | The graph of a transaction under operator-declared entities.
emittedWithEntities ::
    [EntityDecl] ->
    [(ScriptHash, Blueprint, Text)] ->
    ResolvedUTxO ->
    ConwayTx ->
    IO [Triple]
emittedWithEntities entities blueprints utxo tx =
    either (fail . renderEmitError) pure (emit tx utxo entities blueprints)
        >>= either (fail . Text.unpack . renderRefusal) (pure . graphTriples)
            . readTurtleGraph defaultLimits "transaction.ttl"
            . serialize Turtle "tx"

-- | A redeemer node as the graph says it.
data RedeemerNode = RedeemerNode
    { rnNode :: Term
    , rnPurpose :: Text
    , rnIndex :: Integer
    , rnLinks :: [Term]
    -- ^ every object of @cardano:redeemerFor@
    , rnData :: Term
    }
    deriving stock (Eq, Show)

-- | Every redeemer node of a graph.
redeemerNodes :: Index -> Either String [RedeemerNode]
redeemerNodes index =
    mapM
        node
        [ s
        | (s, ps) <- Map.toList index
        , (p, o) <- ps
        , p == rdfType
        , o == cardano "Redeemer"
        ]
  where
    node s = do
        purpose <- objectOf index s (cardano "hasPurpose") >>= literalText
        ix <- objectOf index s (cardano "hasIndex") >>= literalText
        n <- maybe (Left ("index: " <> Text.unpack ix)) Right (readMaybe (Text.unpack ix))
        d <- objectOf index s (cardano "hasData")
        pure
            RedeemerNode
                { rnNode = s
                , rnPurpose = purpose
                , rnIndex = n
                , rnLinks = objectsOf index s (cardano "redeemerFor")
                , rnData = d
                }

-- | The lexical form of a literal term.
literalText :: Term -> Either String Text
literalText = \case
    Lit l -> Right (literalLexical l)
    other -> Left ("not a literal: " <> show other)

{- | The transaction id in hex and the index an output reference node
says.
-}
outRefOf :: Index -> Term -> Either String (Text, Integer)
outRefOf index ref = do
    txId <- objectOf index ref (cardano "hasTxId")
    hex <- objectOf index txId (cardano "bytesHex") >>= literalText
    ix <- objectOf index ref (cardano "hasIndex") >>= literalText
    n <- maybe (Left ("index: " <> Text.unpack ix)) Right (readMaybe (Text.unpack ix))
    pure (hex, n)

{- | The leaf type and the bytes in hex an identifier node says, when it is
one.
-}
identifierOf :: Index -> Term -> Either String (Text, Text)
identifierOf index node = do
    let classes = objectsOf index node rdfType
    if cardano "Identifier" `elem` classes
        then
            (,)
                <$> (objectOf index node (cardano "leafType") >>= literalText)
                <*> (objectOf index node (cardano "bytesHex") >>= literalText)
        else Left ("not an identifier: " <> show node <> " " <> show classes)

-- | The label of a blank node, empty for any other term.
blankLabel :: Term -> Text
blankLabel = \case
    Blank label -> label
    _ -> ""

{- | A blueprint whose validator has a redeemer: the constructor @Go@ with
one integer field @amount@.
-}
redeemerBlueprint :: BSL.ByteString
redeemerBlueprint =
    BSL.fromStrict . TextEncoding.encodeUtf8 . Text.concat $
        [ "{\"preamble\":{\"title\":\"p\",\"version\":\"0\","
        , "\"plutusVersion\":\"v3\"},"
        , "\"validators\":[{\"title\":\"p.spend\",\"redeemer\":{\"title\":\"Go\","
        , "\"schema\":{\"$ref\":\"#/definitions/Go\"}}}],"
        , "\"definitions\":{\"Go\":{\"title\":\"Go\","
        , "\"dataType\":\"constructor\",\"index\":0,\"fields\":["
        , "{\"title\":\"amount\",\"dataType\":\"integer\"}]}}}"
        ]

-- | The blueprint of 'redeemerBlueprint' for the given script.
blueprintFor :: ScriptHash -> [(ScriptHash, Blueprint, Text)]
blueprintFor sh =
    either error (\b -> [(sh, b, "go")]) (parseBlueprintJSON redeemerBlueprint)
