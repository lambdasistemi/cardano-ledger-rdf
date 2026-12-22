{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.Tx.Graph.Emit.ReferenceInputResolvedSpec
Description : A reference input carries its resolved output, as a spent input does (issue 159).
License     : Apache-2.0

A rule that must check an amount fixed by a configuration needs the
configuration's value, and the configuration is read from a reference input.
This specification requires a reference input whose output is supplied to carry
@cardano:resolvedTo@ an output block, the block a resolved spent input gets
for the same output: address, value and datum, and no reference script.

The transaction is a real mainnet one: the Amaru treasury swap
@5fc04113…32ea@ (@test\/fixtures\/amaru-treasury-swap\/swap-1@, provenance in
@swap-1.source.md@), with the five producer transactions that came with it. It
reads four reference inputs: two outputs that carry an inline datum (the keys of
the treasury, a registry entry holding a token) and two that hold a reference
script and no datum. Every expected value is obtained from those producers at
run time: the address bytes, the lovelace, the assets, the datum's data, never
typed here. The cases the real transaction does not hold (a datum hash with its
bytes in the witness set, an output both spent and referenced) are built over
the helpers of the plutus data specifications.
-}
module Cardano.Tx.Graph.Emit.ReferenceInputResolvedSpec (spec) where

import Control.Monad (forM, forM_)
import Data.ByteString qualified as BS
import Data.ByteString.Base16 qualified as Base16
import Data.Foldable (toList)
import Data.List (sort)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Lens.Micro ((^.))
import PlutusCore.Data qualified as PLC
import System.Directory (listDirectory)
import System.FilePath ((</>))
import Test.Hspec (
    Spec,
    describe,
    expectationFailure,
    it,
    runIO,
    shouldBe,
    shouldSatisfy,
 )
import Text.Read (readMaybe)

import Cardano.Crypto.Hash (hashToBytes)
import Cardano.Ledger.Address (serialiseAddr)
import Cardano.Ledger.Api.Scripts.Data (Datum (Datum))
import Cardano.Ledger.Api.Tx (bodyTxL, txIdTx)
import Cardano.Ledger.Api.Tx.Body (outputsTxBodyL, referenceInputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, datumTxOutL, valueTxOutL)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Hashes (extractHash)
import Cardano.Ledger.Mary.Value (MaryValue (..), MultiAsset (..))
import Cardano.Ledger.Plutus.Data (binaryDataToData, getPlutusData)
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Tx.Build (output, reference, spend)

import Cardano.Tx.Decode (ConwayTx, decodeBech32Address, decodeConwayTxInput)
import Cardano.Tx.Graph.Emit (
    EmitFormat (Turtle),
    ResolvedUTxO,
    emit,
    renderEmitError,
    serialize,
 )
import Cardano.Tx.Shacl (
    Literal (..),
    Term (..),
    Triple (..),
    defaultLimits,
    graphTriples,
    readTurtleGraph,
    renderRefusal,
 )

import Cardano.Tx.Graph.Emit.PlutusDataFixtures
import Cardano.Tx.Graph.Emit.PlutusDataStructureSpec (Tree, readTree, treeOf)
import Fixtures.RuleSet.Transactions (byronProducer, byronReferencer)
import Fixtures.TxGraph.Helpers (TxBuilder (..), mkTx)

swapDir :: FilePath
swapDir = "test/fixtures/amaru-treasury-swap"

decodeFile :: FilePath -> IO ConwayTx
decodeFile path =
    BS.readFile path >>= either (fail . show) pure . decodeConwayTxInput

-- | The real transaction, and every output of the producers that came with it.
loadSwap :: IO (ConwayTx, ResolvedUTxO)
loadSwap = do
    tx <- decodeFile (swapDir </> "swap-1.cbor.hex")
    let producersDir = swapDir </> "swap-1.producer-txs"
    files <- listDirectory producersDir
    producers <- mapM (decodeFile . (producersDir </>)) files
    pure
        ( tx
        , Map.fromList
            [ (TxIn (txIdTx producer) (TxIx ix), out)
            | producer <- producers
            , (ix, out) <- zip [0 ..] (toList (producer ^. bodyTxL . outputsTxBodyL))
            ]
        )

-- | The graph's triples for a transaction over resolved outputs.
emittedOver :: ResolvedUTxO -> ConwayTx -> IO [Triple]
emittedOver utxo tx = do
    emitted <- either (fail . renderEmitError) pure (emit tx utxo [] [])
    either
        (fail . Text.unpack . renderRefusal)
        (pure . graphTriples)
        (readTurtleGraph defaultLimits "transaction.ttl" (serialize Turtle "tx" emitted))

{- | A transaction spending and referencing the given inputs and creating the
outputs, in order.
-}
transactionReading :: [TxIn] -> [TxIn] -> [TxOut ConwayEra] -> ConwayTx
transactionReading spent referenced outs = mkTx . TxBuilder $ do
    mapM_ spend spent
    mapM_ reference referenced
    mapM_ output outs

-- | The input nodes of a transaction along a position predicate, by output reference.
inputsVia :: Text -> Index -> Map (Text, Integer) Term
inputsVia position index =
    Map.fromList
        [ ((hex, ix), input)
        | props <- Map.elems index
        , (p, input) <- props
        , p == cardano position
        , Right ref <- [objectOf index input (cardano "fromTxOutRef")]
        , Right (Iri txid) <- [objectOf index ref (cardano "hasTxId")]
        , let hex = Text.takeWhileEnd (/= ':') txid
        , Right (Lit l) <- [objectOf index ref (cardano "hasIndex")]
        , Just ix <- [readMaybe (Text.unpack (literalLexical l))]
        ]

-- | The output block a reference input of the graph points at.
resolvedOf :: Index -> Term -> [Term]
resolvedOf index input = objectsOf index input (cardano "resolvedTo")

-- | The local names of the predicates of a node, with the type as @type@.
predicatesOfNode :: Index -> Term -> [Text]
predicatesOfNode index node =
    sort
        [ Text.takeWhileEnd (\c -> c /= '#' && c /= '/') iri
        | (Iri iri, _) <- Map.findWithDefault [] node index
        ]

{- | What a node is, without the names of its blank nodes: its edges, each
with the shape of what it points at when that is a blank node, in a canonical
order. Two blocks written by one piece of code for one output have one shape.
-}
newtype Shape = Shape [(Term, Either Term Shape)]
    deriving stock (Eq, Ord, Show)

shapeOf :: Index -> Term -> Shape
shapeOf index = go (40 :: Int)
  where
    go 0 _ = Shape []
    go depth node =
        Shape . sort $
            [ (p, case o of Blank _ -> Right (go (depth - 1) o); _ -> Left o)
            | (p, o) <- Map.findWithDefault [] node index
            ]

-- | The nodes reachable from the given ones along any edge.
reach :: Index -> [Term] -> Set.Set Term
reach index = go Set.empty
  where
    go seen [] = seen
    go seen (n : rest)
        | n `Set.member` seen = go seen rest
        | otherwise =
            go
                (Set.insert n seen)
                ([o | (_, o) <- Map.findWithDefault [] n index] <> rest)

hexOfBytes :: BS.ByteString -> Text
hexOfBytes = TextEncoding.decodeUtf8 . Base16.encode

-- | The tree below the datum of an output block.
treeBelow :: Index -> Term -> Either String Tree
treeBelow index out = case objectsOf index out (cardano "hasDatum") of
    [datum] -> objectOf index datum (cardano "hasPlutusData") >>= readTree index
    ds -> Left (show (length ds) <> " hasDatum edges")

-- | The lexical form of each literal along a predicate.
lexicalsOf :: Index -> Term -> Text -> [Text]
lexicalsOf index node p = [literalLexical l | Lit l <- objectsOf index node (cardano p)]

-- | The output block of the only reference input at an output reference.
blockAt :: Index -> (Text, Integer) -> IO Term
blockAt index key =
    case Map.lookup key (inputsVia "hasReferenceInput" index) of
        Nothing -> fail ("no reference input at " <> show key)
        Just input -> case resolvedOf index input of
            [block] -> pure block
            blocks -> fail (show (length blocks) <> " resolved blocks at " <> show key)

spec :: Spec
spec = describe "reference-input-resolved" $ do
    (tx, utxo) <- runIO loadSwap
    triples <- runIO (emittedOver utxo tx)
    let index = indexOf triples
        referenced = inputsVia "hasReferenceInput" index
        producerOutput key = utxo Map.! key
        refKeys = toList (tx ^. bodyTxL . referenceInputsTxBodyL)
        keyOf (TxIn (TxId h) (TxIx ix)) =
            (hexOfBytes (hashToBytes (extractHash h)), toInteger ix)

    it "the transaction reads four reference inputs, all of them supplied" $ do
        length refKeys `shouldBe` 4
        Map.size referenced `shouldBe` 4
        all (`Map.member` utxo) refKeys `shouldBe` True

    describe "every reference input whose output is supplied carries resolvedTo" $ do
        it "to exactly one output block, typed cardano:Output" $
            forM_ (Map.toList referenced) $ \(key, input) -> do
                case resolvedOf index input of
                    [block] -> objectsOf index block rdfType `shouldBe` [cardano "Output"]
                    blocks -> expectationFailure (show key <> ": " <> show (length blocks) <> " resolvedTo edges")

        it "whose address node carries the bech32 and the hex of the whole ledger address of the producer's output" $
            forM_ refKeys $ \key -> do
                block <- blockAt index (keyOf key)
                let addr = producerOutput key ^. addrTxOutL
                address <- case objectsOf index block (cardano "atAddress") of
                    [a] -> pure a
                    as -> fail (show (length as) <> " atAddress edges")
                lexicalsOf index address "addressBytesHex"
                    `shouldBe` [hexOfBytes (serialiseAddr addr)]
                case lexicalsOf index address "bech32" of
                    [bech] -> decodeBech32Address bech `shouldBe` Right addr
                    other -> expectationFailure ("bech32 literals: " <> show other)

        it "whose lovelace and assets are those of the producer's output" $
            forM_ refKeys $ \key -> do
                block <- blockAt index (keyOf key)
                let MaryValue (Coin lovelace) (MultiAsset assets) = producerOutput key ^. valueTxOutL
                    quantities = sort [q | perPolicy <- Map.elems assets, q <- Map.elems perPolicy]
                lexicalsOf index block "lovelace" `shouldBe` [Text.pack (show lovelace)]
                sort
                    [ q
                    | entry <- objectsOf index block (cardano "hasAsset")
                    , q <- lexicalsOf index entry "quantity"
                    ]
                    `shouldBe` sort (map (Text.pack . show) quantities)

        it "whose inline datum is the producer's, as a tree of its data, with its opaque bytes" $ do
            let inline =
                    [ (key, bd)
                    | key <- refKeys
                    , Datum bd <- [producerOutput key ^. datumTxOutL]
                    ]
            length inline `shouldBe` 2
            forM_ inline $ \(key, bd) -> do
                block <- blockAt index (keyOf key)
                treeBelow index block
                    `shouldBe` Right (treeOf (getPlutusData (binaryDataToData bd)))

        it "an output with no datum and a reference script gets neither edge: address, value and nothing else" $ do
            let holders = [key | key <- refKeys, noInline (producerOutput key)]
            length holders `shouldBe` 2
            forM_ holders $ \key -> do
                block <- blockAt index (keyOf key)
                predicatesOfNode index block `shouldBe` sort ["atAddress", "lovelace", "type"]

    describe "same-shape" $ do
        it "the block of a reference input is the block of a spent input for the same output, for each output of the real transaction (the outputs differ, and so do their shapes)" $ do
            shapes <- forM refKeys $ \key -> do
                let out = producerOutput key
                    stub = txInOf (replicate 64 'a') 3
                spentTriples <-
                    emittedOver (Map.singleton stub out) (transactionReading [stub] [] [])
                referencedTriples <-
                    emittedOver (Map.singleton stub out) (transactionReading [] [stub] [])
                let spentIx = indexOf spentTriples
                    refIx = indexOf referencedTriples
                spentBlock <- case Map.elems (inputsVia "hasInput" spentIx) of
                    [input] -> case resolvedOf spentIx input of
                        [b] -> pure b
                        _ -> fail "the spent input has no resolved block"
                    _ -> fail "no spent input"
                refBlock <- blockAt refIx (Text.replicate 64 "a", 3)
                shapeOf refIx refBlock `shouldBe` shapeOf spentIx spentBlock
                pure (shapeOf refIx refBlock)
            -- the comparison can tell outputs apart: it is not an empty shape on both sides
            Set.size (Set.fromList shapes) `shouldSatisfy` (>= 3)
            shapes `shouldSatisfy` notElem (Shape [])
        it "and for an output whose datum is a hash with its bytes in the witness set, and one with no witness bytes" $ do
            let held = PLC.Constr 2 [PLC.B "configuration", PLC.I 7]
                a = txInOf (replicate 64 'b') 0
                b = txInOf (replicate 64 'c') 1
                resolved = Map.fromList [(a, keyOutputNamingDatum 1 held), (b, keyOutputNamingDatum 2 (PLC.I 9))]
                witnessed = withDatumWitness held
            spentTriples <- emittedOver resolved (witnessed (transactionReading [a, b] [] []))
            refTriples <- emittedOver resolved (witnessed (transactionReading [] [a, b] []))
            let spentIx = indexOf spentTriples
                refIx = indexOf refTriples
            forM_ [(Text.replicate 64 "b", 0), (Text.replicate 64 "c", 1)] $ \key -> do
                spentBlock <- case Map.lookup key (inputsVia "hasInput" spentIx) of
                    Just input -> case resolvedOf spentIx input of
                        [blk] -> pure blk
                        _ -> fail "the spent input has no resolved block"
                    Nothing -> fail "no spent input"
                refBlock <- blockAt refIx key
                shapeOf refIx refBlock `shouldBe` shapeOf spentIx spentBlock
            -- the data of the witness set is in the block of the reference input
            refBlock <- blockAt refIx (Text.replicate 64 "b", 0)
            treeBelow refIx refBlock `shouldBe` Right (treeOf held)

    describe "unresolved-unchanged" $ do
        it "a reference input whose output is not supplied is a typed input with its output reference and nothing more" $ do
            bare <- emittedOver Map.empty tx
            let bareIx = indexOf bare
            Map.size (inputsVia "hasReferenceInput" bareIx) `shouldBe` 4
            forM_ (Map.elems (inputsVia "hasReferenceInput" bareIx)) $ \input ->
                predicatesOfNode bareIx input `shouldBe` sort ["fromTxOutRef", "txOutRef", "type"]
        it "with some outputs supplied, the others stay as they are while the supplied ones resolve" $ do
            bare <- emittedOver Map.empty tx
            let supplied = Set.fromList (take 2 refKeys)
                partial = Map.filterWithKey (\k _ -> k `Set.notMember` Set.fromList refKeys || k `Set.member` supplied) utxo
                bareIx = indexOf bare
                bareInputs = inputsVia "hasReferenceInput" bareIx
            partialTriples <- emittedOver partial tx
            let partialIx = indexOf partialTriples
                byKey = inputsVia "hasReferenceInput" partialIx
            forM_ refKeys $ \key -> do
                let input = byKey Map.! keyOf key
                if key `Set.member` supplied
                    then length (resolvedOf partialIx input) `shouldBe` 1
                    else do
                        resolvedOf partialIx input `shouldBe` []
                        -- all the triples of the input and of its output reference, type included,
                        -- are those of the emission with nothing supplied
                        objectsOf partialIx input rdfType `shouldBe` [cardano "Input"]
                        aboutInput partialIx input `shouldBe` aboutInput bareIx (bareInputs Map.! keyOf key)
                        Set.size (aboutInput partialIx input) `shouldBe` 6

    describe "spent-and-referenced" $ do
        it "an output both spent and referenced in one transaction emits two output blocks, each whole" $ do
            let held = PLC.Constr 0 [PLC.I 1500000]
                x = txInOf (replicate 64 'd') 0
                out = keyOutput 1 held
                both = transactionReading [x] [x] []
            both' <- emittedOver (Map.singleton x out) both
            let ix = indexOf both'
                spentBlocks = concatMap (resolvedOf ix) (Map.elems (inputsVia "hasInput" ix))
                refBlocks = concatMap (resolvedOf ix) (Map.elems (inputsVia "hasReferenceInput" ix))
            length spentBlocks `shouldBe` 1
            length refBlocks `shouldBe` 1
            -- two different nodes, none shared with the other
            spentBlocks `shouldSatisfy` (/= refBlocks)
            -- each block is whole and they have one shape
            map (shapeOf ix) spentBlocks `shouldBe` map (shapeOf ix) refBlocks
            map (treeBelow ix) refBlocks `shouldBe` [Right (treeOf held)]
            -- two datum nodes, not one merged: the datum's hash is the one identifier they share
            length [() | Triple _ p o <- both', p == rdfType, o == cardano "Datum"] `shouldBe` 2
        it "the same, among the reference inputs of the real transaction" $ do
            -- the real transaction also spends one of the reference inputs that hold a datum
            registry <- case [k | k <- refKeys, not (noInline (producerOutput k))] of
                k : _ -> pure k
                [] -> fail "no reference input holds an inline datum"
            let spending = transactionReading [registry] refKeys []
            bothTriples <- emittedOver utxo spending
            let ix = indexOf bothTriples
            length (concatMap (resolvedOf ix) (Map.elems (inputsVia "hasReferenceInput" ix))) `shouldBe` 4
            -- the output spent and referenced has two blocks of one shape
            let blockOf position = case Map.lookup (keyOf registry) (inputsVia position ix) of
                    Just input | [block] <- resolvedOf ix input -> pure block
                    _ -> fail ("no block of " <> show position)
            spentBlock <- blockOf "hasInput"
            referencedBlock <- blockOf "hasReferenceInput"
            spentBlock `shouldSatisfy` (/= referencedBlock)
            shapeOf ix referencedBlock `shouldBe` shapeOf ix spentBlock
            treeBelow ix referencedBlock `shouldBe` treeBelow ix spentBlock
            length (concatMap (resolvedOf ix) (Map.elems (inputsVia "hasInput" ix))) `shouldBe` 1

    describe "a reference input whose output is paid to a Byron address" $ do
        it "stays unresolved, as it was: emission finishes and the graph reads, with no exception" $ do
            let byronIn = TxIn (txIdTx byronProducer) (TxIx 0)
            byronOut <- case toList (byronProducer ^. bodyTxL . outputsTxBodyL) of
                [out] -> pure out
                outs -> fail (show (length outs) <> " outputs on the Byron producer")
            byronTriples <- emittedOver (Map.singleton byronIn byronOut) byronReferencer
            let byronIx = indexOf byronTriples
                inputs = Map.elems (inputsVia "hasReferenceInput" byronIx)
            length inputs `shouldBe` 1
            forM_ inputs $ \input -> do
                resolvedOf byronIx input `shouldBe` []
                predicatesOfNode byronIx input `shouldBe` sort ["fromTxOutRef", "txOutRef", "type"]
            -- the same graph as when the producer is not supplied
            emittedOver Map.empty byronReferencer >>= (`shouldBe` byronTriples)

    describe "rest-unchanged" $ do
        let withoutReferenced = Map.filterWithKey (\k _ -> k `notElem` refKeys) utxo
        it "what resolving the reference inputs adds is their output blocks and what hangs off them, and nothing else is lost or added" $ do
            without <- emittedOver withoutReferenced tx
            let new = Set.fromList triples `Set.difference` Set.fromList without
                lost = Set.fromList without `Set.difference` Set.fromList triples
                referenceInputs = Map.elems referenced
                isEdgeOfReferenceInput (Triple s p _) = p == cardano "resolvedTo" && s `elem` referenceInputs
                roots = [o | t@(Triple _ _ o) <- Set.toList new, isEdgeOfReferenceInput t]
                inside = reach index roots
            Set.toList lost `shouldBe` []
            length roots `shouldBe` 4
            -- no other subject gains a resolvedTo, and nothing else is new outside the blocks
            [t | t@(Triple _ p _) <- Set.toList new, p == cardano "resolvedTo", not (isEdgeOfReferenceInput t)]
                `shouldBe` []
            [t | t@(Triple s _ _) <- Set.toList new, s `Set.notMember` inside, not (isEdgeOfReferenceInput t)]
                `shouldBe` []
        it "a transaction that references nothing resolved has no resolvedTo under a reference input" $ do
            bare <- emittedOver Map.empty tx
            [() | Triple s p _ <- bare, p == cardano "resolvedTo", s `elem` Map.elems referenced] `shouldBe` []

    describe "the names of the new blocks" $ do
        it "no node is shared between a reference input's output block and any spent input's, or any output's" $ do
            let refRoots = concatMap (resolvedOf index) (Map.elems referenced)
                spentRoots = concatMap (resolvedOf index) (Map.elems (inputsVia "hasInput" index))
                outputRoots = [o | Triple _ p o <- triples, p == cardano "hasOutput"]
                -- the nodes below a block, but not the address nodes: the same address is one node
                below blocks = Set.filter isBlank (reachAvoiding (isAddress index) index blocks)
                isBlank n = case n of Blank _ -> True; _ -> False
            length (Set.fromList refRoots) `shouldBe` 4
            length outputRoots `shouldBe` length (tx ^. bodyTxL . outputsTxBodyL)
            Set.fromList refRoots `Set.intersection` Set.fromList (spentRoots <> outputRoots) `shouldBe` Set.empty
            -- and none of what hangs off them (datum nodes, value cells, data trees) is shared
            below refRoots `Set.intersection` below (spentRoots <> outputRoots) `shouldBe` Set.empty
            Set.size (below refRoots) `shouldSatisfy` (> 10)
  where
    noInline out = case out ^. datumTxOutL of
        Datum _ -> False
        _ -> True

{- | Every triple of an input and of the output reference it points at, the
type of each included.
-}
aboutInput :: Index -> Term -> Set.Set Triple
aboutInput index input =
    Set.fromList
        [ Triple s p o
        | s <- input : objectsOf index input (cardano "fromTxOutRef")
        , (p, o) <- Map.findWithDefault [] s index
        ]

{- | The nodes reachable from the given ones along any edge, without going
into a node the predicate holds of.
-}
reachAvoiding :: (Term -> Bool) -> Index -> [Term] -> Set.Set Term
reachAvoiding stop index = go Set.empty
  where
    go seen [] = seen
    go seen (n : rest)
        | n `Set.member` seen || stop n = go seen rest
        | otherwise =
            go
                (Set.insert n seen)
                ([o | (_, o) <- Map.findWithDefault [] n index] <> rest)

-- | Whether a node is an address node.
isAddress :: Index -> Term -> Bool
isAddress index n = objectsOf index n rdfType == [cardano "Address"]
