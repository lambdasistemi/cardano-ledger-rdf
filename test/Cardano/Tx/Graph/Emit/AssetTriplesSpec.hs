{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.Tx.Graph.Emit.AssetTriplesSpec
Description : A value-bearing subject has one edge to each of its asset entries (issue 125).
License     : Apache-2.0

The transaction below holds a multi-asset value in every place the ledger
keeps one: a resolved input, a resolved collateral input, three outputs
(one of them lovelace only) and the collateral return. The sizes of the
values differ (four, two, two, two and one entries), so a count that is
right for one value and wrong for another is noticed.

What a subject must hold is not typed into the specification. The entries
are read from the ledger values of the transaction and of the resolved
outputs, and the graph is read back from the Turtle the emitter writes,
along the list behind @cardano:hasAssetValue@ and along the edges under
test.
-}
module Cardano.Tx.Graph.Emit.AssetTriplesSpec (spec) where

import Control.Monad (forM_)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.List (sort)
import Data.Map.Strict qualified as Map
import Data.Maybe (maybeToList)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Lens.Micro ((^.))
import PlutusCore.Data qualified as PLC
import Test.Hspec (Spec, describe, expectationFailure, it, shouldBe, shouldSatisfy)

import Cardano.Crypto.Hash (hashToBytes)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (
    collateralReturnTxBodyL,
    outputsTxBodyL,
 )
import Cardano.Ledger.Api.Tx.Out (valueTxOutL)
import Cardano.Ledger.BaseTypes (strictMaybeToMaybe)
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Mary.Value (
    AssetName (..),
    MaryValue (..),
    MultiAsset (..),
    PolicyID (..),
 )

import Cardano.Tx.Build (collateral, mint, output, spend)
import Cardano.Tx.Decode (ConwayTx)
import Cardano.Tx.Graph.Emit (ResolvedUTxO)
import Cardano.Tx.Shacl (
    Literal (..),
    Term (..),
    Triple (..),
    defaultLimits,
    graphTriples,
    readTurtleGraph,
    renderRefusal,
 )

import Cardano.Tx.Graph.Emit.AssetClassPartsSpec (
    alpha,
    beta,
    digest,
    emptyName,
    hexOf,
    holding,
    nameOf,
    policyOf,
 )
import Cardano.Tx.Graph.Emit.AssetTriplesDocsSpec (mentionsTerm)
import Cardano.Tx.Graph.Emit.PlutusDataFixtures (
    Index,
    cardano,
    indexOf,
    objectsOf,
    rdfType,
    withCollateralReturn,
 )
import Cardano.Tx.Graph.Emit.PlutusDataStructureSpec (declaredIn, vocabularyTriples)
import Cardano.Tx.Graph.Emit.RedeemerFixtures (
    Raw (..),
    emittedWith,
    scriptInput,
 )
import Fixtures.TxGraph.Helpers (TxBuilder (..), mkTx)

----------------------------------------------------------------------
-- The transaction, and what the ledger says it holds
----------------------------------------------------------------------

spentInput, collateralInput :: Int
spentInput = 1
collateralInput = 2

-- | What the resolved outputs of the transaction hold.
utxo :: ResolvedUTxO
utxo =
    Map.fromList
        [ (scriptInput spentInput 0, holding [(17, emptyName, 4), (18, alpha, 9)])
        , (scriptInput collateralInput 0, holding [(18, digest, 1)])
        ]

{- | A resolved input, a resolved collateral input, three outputs (the
second of them holds lovelace only) and the collateral return. Several
asset classes are held in more than one place.
-}
assetTx :: ConwayTx
assetTx =
    withCollateralReturn (holding [(18, beta, 2), (17, alpha, 1)]) . mkTx . TxBuilder $ do
        _ <- spend (scriptInput spentInput 0)
        collateral (scriptInput collateralInput 0)
        _ <-
            output
                ( holding
                    [ (17, emptyName, 4)
                    , (17, alpha, 6)
                    , (17, digest, 1)
                    , (18, alpha, 9)
                    ]
                )
        _ <- output (holding [])
        _ <- output (holding [(17, emptyName, 1), (18, beta, 3)])
        mint (policyOf 17) (Map.fromList [(nameOf alpha, 5)]) (Raw (PLC.I 0))

-- | An entry as the ledger holds it: the asset class IRI and the quantity.
type Entry = (Text, Integer)

{- | The entries of every non-empty multi-asset value of the transaction:
its outputs, its collateral return and its resolved outputs. One list
per value.
-}
ledgerValues :: ConwayTx -> ResolvedUTxO -> [[Entry]]
ledgerValues tx resolved =
    filter
        (not . null)
        [ entriesOf ma
        | out <-
            toList (body ^. outputsTxBodyL)
                <> maybeToList (strictMaybeToMaybe (body ^. collateralReturnTxBodyL))
                <> Map.elems resolved
        , let MaryValue _ ma = out ^. valueTxOutL
        ]
  where
    body = tx ^. bodyTxL
    entriesOf (MultiAsset byPolicy) =
        [ ( "urn:cardano:id:AssetClass:" <> hexOf (policyBytes p <> SBS.fromShort name)
          , q
          )
        | (p, names) <- Map.toList byPolicy
        , (AssetName name, q) <- Map.toList names
        ]
    policyBytes (PolicyID (ScriptHash h)) = hashToBytes h

----------------------------------------------------------------------
-- Reading the graph
----------------------------------------------------------------------

orFail :: Either String a -> IO a
orFail = either (\e -> expectationFailure e >> fail e) pure

-- | The subjects that have an object along a predicate.
subjectsWith :: Index -> Text -> [Term]
subjectsWith index edge =
    [s | (s, props) <- Map.toList index, any ((== cardano edge) . fst) props]

{- | The entries of the list behind @cardano:hasAssetValue@, in list order:
the objects of @rdf:first@ along @rdf:rest@ up to @rdf:nil@.
-}
listEntries :: Index -> Term -> Either String [Term]
listEntries index = go (Set.empty :: Set.Set Term)
  where
    first = Iri "http://www.w3.org/1999/02/22-rdf-syntax-ns#first"
    rest = Iri "http://www.w3.org/1999/02/22-rdf-syntax-ns#rest"
    nil = Iri "http://www.w3.org/1999/02/22-rdf-syntax-ns#nil"
    go seen cell
        | cell == nil = Right []
        | cell `Set.member` seen = Left ("the list loops at " <> show cell)
        | otherwise = case (objectsOf index cell first, objectsOf index cell rest) of
            ([entry], [next]) -> (entry :) <$> go (Set.insert cell seen) next
            other -> Left ("the list cell " <> show cell <> " has " <> show other)

-- | The entries a subject lists behind @cardano:hasAssetValue@.
listedBy :: Index -> Term -> Either String [Term]
listedBy index subject = case objectsOf index subject (cardano "hasAssetValue") of
    [headCell] -> listEntries index headCell
    other -> Left (show subject <> " has " <> show (length other) <> " lists")

-- | An asset entry as the graph says it: its asset class and its quantity.
entryOf :: Index -> Term -> Either String Entry
entryOf index entry =
    case ( objectsOf index entry rdfType
         , objectsOf index entry (cardano "hasIdentifier")
         , objectsOf index entry (cardano "quantity")
         ) of
        ([typ], [Iri classIri], [Lit q])
            | typ == cardano "Asset" -> Right (classIri, read (Text.unpack (literalLexical q)))
        other -> Left (show entry <> " is not a typed asset entry with a class and a quantity: " <> show other)

----------------------------------------------------------------------
-- The specification
----------------------------------------------------------------------

spec :: Spec
spec = describe "asset triples (issue 125)" $ do
    let ledger = ledgerValues assetTx utxo
    describe "the transaction" $
        it "holds values of different sizes, and an output with no asset" $ do
            sort (map length ledger) `shouldBe` [1, 2, 2, 2, 4]
            -- the lovelace-only output is a third output with no entry
            length (toList (assetTx ^. bodyTxL . outputsTxBodyL)) `shouldBe` 3

    describe "asset-per-triple" $ do
        it "every subject with a hasAssetValue list has one hasAsset edge to each entry of the list, the same node" $ do
            triples <- emittedWith [] utxo assetTx
            let index = indexOf triples
                subjects = subjectsWith index "hasAssetValue"
            length subjects `shouldBe` length ledger
            forM_ subjects $ \subject -> do
                listed <- orFail (listedBy index subject)
                let edges = objectsOf index subject (cardano "hasAsset")
                -- no entry is missed and none is doubled
                length edges `shouldBe` length listed
                Set.fromList edges `shouldBe` Set.fromList listed
                length (Set.fromList edges) `shouldBe` length edges

        it "each edge leads to an entry with the asset class and the quantity of the ledger value" $ do
            triples <- emittedWith [] utxo assetTx
            let index = indexOf triples
            perSubject <-
                mapM
                    ( \subject ->
                        orFail $
                            mapM (entryOf index) (objectsOf index subject (cardano "hasAsset"))
                    )
                    (subjectsWith index "hasAssetValue")
            sort (map sort perSubject) `shouldBe` sort (map sort ledger)

        it "no entry is shared: the edges of the graph number the entries of the ledger" $ do
            triples <- emittedWith [] utxo assetTx
            let edges = [o | Triple _ p o <- triples, p == cardano "hasAsset"]
            length edges `shouldBe` sum (map length ledger)
            Set.size (Set.fromList edges) `shouldBe` length edges

        it "a subject has an edge only when it has a multi-asset value, and lovelace is not an entry" $ do
            triples <- emittedWith [] utxo assetTx
            let index = indexOf triples
                outputs =
                    [s | (s, props) <- Map.toList index, (rdfType, cardano "Output") `elem` props]
            -- three outputs of the transaction and the resolved ones the graph also writes
            length outputs `shouldSatisfy` (>= 3)
            subjectsWith index "hasAsset" `shouldBe` subjectsWith index "hasAssetValue"
            let lovelaceOnly =
                    [ s
                    | s <- outputs
                    , null (objectsOf index s (cardano "hasAssetValue"))
                    ]
            lovelaceOnly `shouldSatisfy` (not . null)
            forM_ lovelaceOnly $ \s ->
                objectsOf index s (cardano "hasAsset") `shouldBe` []
            -- the class of every entry is an asset class, never lovelace
            forM_ (subjectsWith index "hasAsset") $ \s ->
                forM_ (objectsOf index s (cardano "hasAsset")) $ \entry -> do
                    (classIri, _) <- orFail (entryOf index entry)
                    classIri `shouldSatisfy` ("urn:cardano:id:AssetClass:" `Text.isPrefixOf`)

    describe "vocabulary-declared" $ do
        it "cardano:hasAsset is declared with a label and a comment on parsed triples" $ do
            vocabulary <- TextEncoding.decodeUtf8 <$> BS.readFile "vocab/cardano/transactions.ttl"
            declaredIn (vocabularyTriples vocabulary) "hasAsset" `shouldBe` True

        it "its comment says what the edge is: an entry of the hasAssetValue list, with the list kept" $ do
            vocabulary <- TextEncoding.decodeUtf8 <$> BS.readFile "vocab/cardano/transactions.ttl"
            let comments =
                    [ literalLexical l
                    | Triple s p (Lit l) <- vocabularyTriples vocabulary
                    , s == cardano "hasAsset"
                    , p == Iri "http://www.w3.org/2000/01/rdf-schema#comment"
                    ]
            case comments of
                [comment] -> do
                    comment `shouldSatisfy` mentionsTerm "cardano:hasAssetValue"
                    comment `shouldSatisfy` Text.isInfixOf "same"
                    -- the edge is not written for a mint: the old sentence is gone
                    Text.toLower comment `shouldSatisfy` (not . Text.isInfixOf "mint")
                other -> expectationFailure ("comments of hasAsset: " <> show other)

    describe "nothing-removed" $
        forM_ goldens $ \(golden, carries) ->
            it ("the golden " <> golden <> " holds every triple it held before, and gained one hasAsset edge for each entry of each list") $ do
                before <- readGoldenTriples (baselineOf golden)
                now <- readGoldenTriples (goldenOf golden)
                Set.toList (Set.fromList before `Set.difference` Set.fromList now) `shouldBe` []
                -- the edges the lists of the baseline call for, read along the lists
                let index = indexOf before
                    wanted =
                        Set.fromList
                            [ Triple s (cardano "hasAsset") entry
                            | s <- subjectsWith index "hasAssetValue"
                            , entry <- either error id (listedBy index s)
                            ]
                -- the goldens of an overlay alone hold no value
                Set.null wanted `shouldBe` not carries
                -- the golden gained these edges, the hex of each address (issue 155),
                -- and nothing else
                let addressBytes =
                        Set.fromList [t | t@(Triple _ p _) <- now, p == cardano "addressBytesHex"]
                Set.fromList now
                    `Set.difference` Set.fromList before
                    `Set.difference` addressBytes
                    `shouldBe` wanted
  where
    -- with whether a transaction of the golden holds a multi-asset value
    goldens =
        [ ("01-amaru-treasury-swap/expected.ttl", False)
        , ("01-amaru-treasury-swap/expected.entities.ttl", False)
        , ("03-multi-asset-transfer/expected.ttl", True)
        , ("04-mint-spend-script-overlap/expected.ttl", True)
        , ("11-amaru-treasury-swap-real/expected.ttl", True)
        , ("15-amaru-disburse-network-compliance/expected.ttl", True)
        , ("16-lattice-merged/expected.lattice.ttl", True)
        ]

-- | The triples of a Turtle file.
readGoldenTriples :: FilePath -> IO [Triple]
readGoldenTriples path = do
    bytes <- BS.readFile path :: IO ByteString
    either (fail . Text.unpack . renderRefusal) (pure . graphTriples) $
        readTurtleGraph defaultLimits path bytes

-- | A golden graph of the emitter, by its path under the fixtures.
goldenOf :: FilePath -> FilePath
goldenOf = ("test/fixtures/tx-graph/" <>)

-- | The same golden before issue 125.
baselineOf :: FilePath -> FilePath
baselineOf = ("test/fixtures/asset-triples/baseline/" <>)
