{-# LANGUAGE RecordWildCards #-}

{- |
Module      : Cardano.Tx.Definition
Description : Is this transaction what its owners approved?
License     : Apache-2.0

Judges one transaction against a /definition/ (the rules of a kind of
transaction), a /context/ (the facts the rules rely on), an /intent/ (the
terms the owners approved, with their signatures) and a /witness/ (the
proposer's account of what every part of the transaction is for).

Only the definition and the context are trusted, and both are pinned by
identity. Everything else may come from an attacker:

* the graph is made here, from the transaction and the transactions that
  produced its inputs, so nobody can describe a transaction it is not;
* the witness and the intent are each judged alone first, so neither can
  carry facts that are not its own;
* the approvals are checked here, and are the only source of approval
  facts.

One thing is not bound to what is signed: the redeemers. The body commits
to them through a hash that also covers the network's cost models, which are
not an input here. Whoever submits the transaction could change a redeemer;
the outputs, the mint and the withdrawals, which are in the body, they
cannot.

The verdict is three-valued. 'Unusable' is not a refusal: it says that no
verdict was reached.
-}
module Cardano.Tx.Definition (
    -- * Judging
    judge,
    Question (..),
    Verdict (..),
    Acceptance (..),
    Step (..),
    Unusable (..),

    -- * Intents
    canonicalIntent,
) where

import Cardano.Crypto.Hash (hashToBytes)
import Cardano.Ledger.Api.Tx (auxDataTxL, bodyTxL)
import Cardano.Ledger.Api.Tx.Body (
    auxDataHashTxBodyL,
    inputsTxBodyL,
    outputsTxBodyL,
    referenceInputsTxBodyL,
 )
import Cardano.Ledger.Api.Tx.Out (TxOut)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (hashTxAuxData)
import Cardano.Ledger.Hashes (extractHash, hashAnnotated)
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Tx.Decode (ConwayTx, decodeConwayTxInput)
import Cardano.Tx.Definition.Approval
import Cardano.Tx.Graph.Emit (
    EmitFormat (Turtle),
    emit,
    renderEmitError,
    serializeScoped,
 )
import Cardano.Tx.Graph.Emit.Vocab (typedPredicateSlug)
import Cardano.Tx.RuleSet (
    PackageIdentity,
    identityOfListing,
    renderPackageIdentity,
 )
import Cardano.Tx.Shacl
import Cardano.Tx.Shacl.Rdf (graphFromList, rdfType, xsd)
import Control.Monad (forM, forM_, unless, when)
import Data.Bifunctor (first)
import Data.ByteString (ByteString)
import Data.ByteString.Base16 qualified as Base16
import Data.Foldable (toList)
import Data.List (isSuffixOf, sort, stripPrefix)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (listToMaybe)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Lens.Micro ((^.))

-- | Everything a verdict depends on.
data Question = Question
    { questionDefinition :: [(FilePath, ByteString)]
    -- ^ the files of the definition, by path relative to its root
    , questionDefinitionPin :: PackageIdentity
    -- ^ the definition the caller trusts
    , questionContext :: [(FilePath, ByteString)]
    -- ^ the files of the context, by path relative to its root
    , questionContextPin :: PackageIdentity
    -- ^ the context the caller trusts
    , questionIntent :: ByteString
    -- ^ the intent, in canonical form
    , questionApprovals :: [(FilePath, ByteString)]
    -- ^ the owners' approvals, by the name to report them under
    , questionWitness :: ByteString
    -- ^ the witness, in Turtle
    , questionTransaction :: ByteString
    -- ^ the transaction
    , questionProducers :: [(FilePath, ByteString)]
    -- ^ the transactions that produced its inputs and reference inputs
    }

-- | The answer.
data Verdict
    = -- | the transaction is what the owners approved
      Accepted Acceptance
    | -- | it is not, at the first step that refused, and why
      Refused Step [Text]
    deriving stock (Eq, Show)

-- | What was accepted.
data Acceptance = Acceptance
    { acceptedTransaction :: Text
    -- ^ the transaction id, in hex
    , acceptedApprovers :: [Text]
    -- ^ the key hashes that approved the intent, in hex
    }
    deriving stock (Eq, Show)

-- | The steps of a judgement, in order.
data Step
    = -- | the witness holds claims only
      WitnessClosure
    | -- | the intent holds its own terms only, all of them
      IntentClosure
    | -- | the intent is for this definition and context, and signed
      Approvals
    | -- | the transaction follows the rules
      Rules
    deriving stock (Eq, Show)

-- | Why no verdict was reached.
newtype Unusable = Unusable Text
    deriving stock (Eq, Show)

-- | Either no verdict, or the step that refused, or a value to go on with.
type Judging = Either (Either Unusable (Step, [Text]))

-- | Judges a transaction.
judge :: Question -> Either Unusable Verdict
judge question = case judging question of
    Right acceptance -> Right (Accepted acceptance)
    Left (Right (step, reasons)) -> Right (Refused step reasons)
    Left (Left why) -> Left why

judging :: Question -> Judging Acceptance
judging Question{..} = do
    pinned "definition" questionDefinitionPin questionDefinition
    pinned "context" questionContextPin questionContext
    Definition{..} <- readDefinition questionDefinition
    context <- readFacts "context" questionContext

    witness <- turtle "witness" questionWitness
    closed WitnessClosure witnessShapes witness

    intent <- turtle "intent" questionIntent
    closed IntentClosure intentShapes intent

    (subject, network) <- intentTerms intent
    approvers <- fmap Set.fromList . forM questionApprovals $
        \(name, bytes) -> do
            approval <-
                first
                    (\why -> unusable (Text.pack name <> ": " <> why))
                    (parseApproval bytes)
            first
                (\why -> refused Approvals [Text.pack name <> ": " <> why])
                (approvingKey network questionIntent approval)
    let approverHexes = map hex (Set.toAscList approvers)

    (txid, transaction) <-
        transactionGraph questionTransaction questionProducers
    let facts =
            [ Triple subject approvedBy (string approver)
            | approver <- approverHexes
            ]
        joined =
            graphFromList . concat $
                [ graphTriples transaction
                , scoped "definition" definitionFacts
                , scoped "context" context
                , scoped "witness" witness
                , graphTriples intent
                , facts
                ]
    conforms Rules rules joined
    pure (Acceptance txid approverHexes)
  where
    intentTerms intent = do
        canonical <- first (refused Approvals . pure) (canonicalIntent intent)
        unless (canonical == questionIntent) $
            Left (refused Approvals ["the intent is not in canonical form"])
        subject <-
            case [s | Triple s p (Iri _) <- graphTriples intent, p == rdfType] of
                [s] -> Right s
                _ -> Left (refused Approvals ["not exactly one intent"])
        let term name =
                case [o | Triple s p o <- graphTriples intent, s == subject, p == int name] of
                    [Lit (Literal text _ _)] -> Just text
                    _ -> Nothing
        forM_
            [ ("rules", questionDefinitionPin, "definition")
            , ("context", questionContextPin, "context")
            ]
            $ \(name, pin, what) ->
                unless (term name == Just (renderPackageIdentity pin)) $
                    Left (refused Approvals ["the intent was approved for another " <> what])
        network <- case term "network" of
            Just "mainnet" -> Right 1
            Just "preprod" -> Right 0
            Just "preview" -> Right 0
            _ -> Left (refused Approvals ["the intent names no known network"])
        pure (subject, network)

-- * Definitions and facts

-- | A definition, read.
data Definition = Definition
    { witnessShapes :: ShapeSet
    , intentShapes :: ShapeSet
    , rules :: ShapeSet
    , definitionFacts :: Graph
    }

{- | Reads @witness-closure\/@, @intent-closure\/@ and @rules\/@ (shapes)
and @facts\/@ (Turtle). A file anywhere else is refused, so that nothing
in a definition is silently without effect.
-}
readDefinition :: [(FilePath, ByteString)] -> Judging Definition
readDefinition files = do
    forM_ files $ \(path, _) ->
        unless (any (`known` path) layout) . Left . unusable $
            "definition: unexpected file " <> Text.pack path
    Definition
        <$> shapes "witness-closure/"
        <*> shapes "intent-closure/"
        <*> shapes "rules/"
        <*> readFacts "definition" (under "facts/")
  where
    layout =
        [ ("witness-closure/", ".shacl.ttl")
        , ("intent-closure/", ".shacl.ttl")
        , ("rules/", ".shacl.ttl")
        , ("facts/", ".ttl")
        ]
    known (directory, extension) path =
        case stripPrefix directory path of
            Just name -> '/' `notElem` name && extension `isSuffixOf` name
            Nothing -> False
    under directory =
        [file | file@(path, _) <- files, Just _ <- [stripPrefix directory path]]
    shapes directory =
        first
            (\why -> unusable ("definition: " <> directory' <> ": " <> renderRefusal why))
            (loadShapes defaultLimits (under directory))
      where
        directory' = Text.pack directory

-- | Joins Turtle files, keeping the blank nodes of each apart.
readFacts :: Text -> [(FilePath, ByteString)] -> Judging Graph
readFacts what files = do
    when (null files) . Left $ unusable (what <> ": no facts")
    graphFromList . concat <$> forM files read1
  where
    read1 (path, bytes) = do
        unless (".ttl" `isSuffixOf` path) . Left . unusable $
            what <> ": unexpected file " <> Text.pack path
        scoped (Text.pack path) <$> turtle (what <> "/" <> Text.pack path) bytes

pinned ::
    Text -> PackageIdentity -> [(FilePath, ByteString)] -> Judging ()
pinned what pin files =
    unless (found == pin) . Left . unusable . Text.concat $
        [ what
        , ": identity mismatch: pinned "
        , renderPackageIdentity pin
        , ", found "
        , renderPackageIdentity found
        ]
  where
    found = identityOfListing files

-- * The transaction graph

{- | The graph of a transaction, with every spent and every reference
input resolved. A missing producer gives no verdict: rules that add up
inputs would otherwise not see the missing one.
-}
transactionGraph ::
    ByteString -> [(FilePath, ByteString)] -> Judging (Text, Graph)
transactionGraph bytes producers = do
    transaction <- decode "transaction" bytes
    parents <-
        Map.fromList
            <$> forM
                producers
                ( \(name, producer) -> do
                    tx <- decode (Text.pack name) producer
                    pure (txIdOf tx, tx)
                )
    let body = transaction ^. bodyTxL
        needed =
            (body ^. inputsTxBodyL) <> (body ^. referenceInputsTxBodyL)
    -- signatures cover the body, and the body only the hash of the metadata
    unless
        ( (hashTxAuxData <$> transaction ^. auxDataTxL)
            == body ^. auxDataHashTxBodyL
        )
        . Left
        $ unusable "transaction: the metadata is not the one the body commits to"
    outputs <- forM (Set.toList needed) $ \input ->
        case outputOf parents input of
            Just output -> Right (input, output)
            Nothing ->
                Left . unusable $
                    "no producer given for input " <> renderInput input
    emitted <-
        first
            (unusable . ("transaction: " <>) . Text.pack . renderEmitError)
            (emit transaction (Map.fromList outputs) [] [])
    let txid = renderTxId (txIdOf transaction)
    graph <-
        turtle "transaction graph" $
            serializeScoped
                Turtle
                (Text.unpack typedPredicateSlug)
                txid
                emitted
    pure (txid, graph)
  where
    decode name =
        first
            (\why -> unusable (name <> ": " <> Text.pack (show why)))
            . decodeConwayTxInput

outputOf ::
    Map TxId ConwayTx -> TxIn -> Maybe (TxOut ConwayEra)
outputOf parents (TxIn parent (TxIx index)) = do
    tx <- Map.lookup parent parents
    listToMaybe . drop (fromIntegral index) . toList $
        tx ^. bodyTxL . outputsTxBodyL

txIdOf :: ConwayTx -> TxId
txIdOf tx = TxId (hashAnnotated (tx ^. bodyTxL))

renderTxId :: TxId -> Text
renderTxId (TxId hash) = hex (hashToBytes (extractHash hash))

renderInput :: TxIn -> Text
renderInput (TxIn parent (TxIx index)) =
    renderTxId parent <> "#" <> Text.pack (show index)

-- * Intents

{- | The one byte form of an intent: N-Triples, one statement a line, the
lines sorted by their bytes. An intent with a blank node has none.
-}
canonicalIntent :: Graph -> Either Text ByteString
canonicalIntent graph =
    fmap (mconcat . sort) . forM (graphTriples graph) $
        \(Triple s p o) ->
            if any blank [s, p, o]
                then Left "the intent contains a blank node"
                else
                    Right . TextEncoding.encodeUtf8 $
                        Text.unwords (map renderTerm [s, p, o]) <> " .\n"
  where
    blank = \case
        Blank _ -> True
        _ -> False

-- * Checks

{- | Judges a document alone. The shapes of a closure target the subject of
one marker statement, which is added here.
-}
closed :: Step -> ShapeSet -> Graph -> Judging ()
closed step shapes graph =
    conforms step shapes (graphFromList (marker : graphTriples graph))
  where
    marker = Triple closure (Iri "urn:closure#check") closure
    closure = Iri "urn:closure"

-- | A result of any severity refuses.
conforms :: Step -> ShapeSet -> Graph -> Judging ()
conforms step shapes graph = do
    report <-
        first (unusable . renderRefusal) (validate defaultLimits shapes graph)
    unless (reportConforms report) . Left . refused step $
        map resultMessage (reportResults report)

turtle :: Text -> ByteString -> Judging Graph
turtle name =
    first (unusable . renderRefusal)
        . readTurtleGraph defaultLimits (Text.unpack name)

{- | The statements of a document, its blank nodes named after it: a label
means nothing outside the document it is written in.
-}
scoped :: Text -> Graph -> [Triple]
scoped name graph =
    [Triple (scope s) p (scope o) | Triple s p o <- graphTriples graph]
  where
    scope = \case
        Blank label -> Blank (name <> "/" <> label)
        other -> other

unusable :: Text -> Either Unusable a
unusable = Left . Unusable

refused :: Step -> [Text] -> Either Unusable (Step, [Text])
refused step reasons = Right (step, reasons)

-- * Vocabulary

int :: Text -> Term
int = Iri . ("https://example.test/intent#" <>)

approvedBy :: Term
approvedBy = Iri "https://example.test/approval#approvedBy"

string :: Text -> Term
string text = Lit (Literal text (xsd "string") Nothing)

hex :: ByteString -> Text
hex = TextEncoding.decodeUtf8 . Base16.encode
