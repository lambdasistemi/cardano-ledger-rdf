{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.Tx.Graph.Emit.PlutusDataDocsSpec
Description : The documentation of the plutus data structure says what the emitter writes (issue 122).
License     : Apache-2.0

The page @docs\/vocab\/cardano\/plutus-data.md@ names every class and
property the emitter writes for a datum of each shape (constructor,
field, integer, bytes, list, map) and quotes, as its example, Turtle that
the emitter writes for a repayment datum, byte for byte. The quoted
blocks, read as Turtle, are exactly the triples of the datum node and of
its structure: a block cut short, or one that holds no triple, differs
from them. The changelog of @tx-rdf-core@ names the edge from a datum to
its structure.
-}
module Cardano.Tx.Graph.Emit.PlutusDataDocsSpec (spec) where

import Control.Exception (IOException, try)
import Control.Monad (forM_)
import Data.ByteString.Base16 qualified as Base16
import Data.ByteString.Char8 qualified as BS8
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import PlutusCore.Data qualified as PLC
import Test.Hspec (Spec, describe, it, runIO, shouldBe, shouldSatisfy)

import Cardano.Tx.Blueprint (parseBlueprintJSON)
import Cardano.Tx.Shacl (
    Term (..),
    Triple (..),
    defaultLimits,
    graphTriples,
    readTurtleGraph,
 )

import Cardano.Tx.Graph.Emit.PlutusDataFixtures
import Fixtures.TxGraph.S12BlueprintTyped (swapScriptHash)

page :: FilePath
page = "docs/vocab/cardano/plutus-data.md"

readOrEmpty :: FilePath -> IO Text
readOrEmpty path = do
    result <- try (BS8.readFile path) :: IO (Either IOException BS8.ByteString)
    pure (either (const "") TextEncoding.decodeUtf8 result)

-- | The repayment datum of the story, on a transaction that spends the input it names.
example :: IO (BS8.ByteString, [Triple])
example = do
    let spent = "753971c5730a87cf1845c35cf8df764bc16766ffa38bfafc85edcffde5a77c6c"
        datum =
            PLC.Constr
                3
                [PLC.Constr 0 [PLC.B (either error id (Base16.decode spent)), PLC.I 0]]
        tx = transactionOf [txInOf (BS8.unpack spent) 0] [keyOutput 1 datum]
    (,) <$> emittedTurtle tx <*> emittedTriples tx

{- | A datum with a node of every shape: constructor, field, integer,
bytes, list and map with its entries.
-}
everyShape :: IO [Triple]
everyShape =
    emittedTriples . transactionOf [txInOf (replicate 64 '7') 0] $
        [ keyOutput
            1
            ( PLC.Constr
                1
                [ PLC.I 1
                , PLC.B "ab"
                , PLC.List [PLC.I 2]
                , PLC.Map [(PLC.I 3, PLC.I 4)]
                ]
            )
        ]

-- | The datum nodes and the value nodes below them.
datumAndStructure :: [Triple] -> Set.Set Term
datumAndStructure triples =
    Set.fromList [s | Triple s p _ <- triples, p == cardano "hasPlutusData"]
        <> reach Set.empty [o | Triple _ p o <- triples, p == cardano "hasPlutusData"]
  where
    index = indexOf triples
    reach seen [] = seen
    reach seen (n : rest)
        | n `Set.member` seen = reach seen rest
        | otherwise =
            reach (Set.insert n seen) ([o | (_, o) <- Map.findWithDefault [] n index] <> rest)

-- | The local names of the cardano: terms of the datum nodes and their structure.
structureTerms :: [Triple] -> [Text]
structureTerms triples =
    Set.toList . Set.fromList $
        [ local t
        | Triple s p o <- triples
        , s `Set.member` nodes
        , t <- [p] <> [o | p == rdfType]
        , t /= rdfType
        , local t /= ""
        ]
            <> ["hasPlutusData"]
  where
    nodes = datumAndStructure triples
    local = \case
        Iri iri
            | cardanoPrefix `Text.isPrefixOf` iri -> Text.drop (Text.length cardanoPrefix) iri
        _ -> ""
    cardanoPrefix = "https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#"

-- | The local name of a term of the cardano: vocabulary, empty for any other.
localName :: Term -> Text
localName = \case
    Iri iri
        | prefix `Text.isPrefixOf` iri -> Text.drop (Text.length prefix) iri
    _ -> ""
  where
    prefix = "https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#"

-- | The text of every fenced turtle block of a page.
turtleBlocks :: Text -> [Text]
turtleBlocks markdown =
    map
        (Text.strip . fst . Text.breakOn "```")
        (drop 1 (Text.splitOn "```turtle\n" markdown))

spec :: Spec
spec = describe "plutus-data docs" $ do
    markdown <- runIO (readOrEmpty page)
    changelog <- runIO (readOrEmpty "tx-rdf-core/CHANGELOG.md")
    (turtle, triples) <- runIO example
    shapes <- runIO everyShape

    it "the page names every class and property the emitter writes, for a datum of every shape" $ do
        let terms = structureTerms shapes
        -- one class per shape, and the edges and indices between them
        terms
            `shouldSatisfy` \found ->
                all
                    (`elem` found)
                    [ "PlutusConstr"
                    , "PlutusInteger"
                    , "PlutusBytes"
                    , "PlutusList"
                    , "PlutusMap"
                    , "hasField"
                    , "hasEntry"
                    ]
        length terms `shouldSatisfy` (>= 16)
        terms `shouldSatisfy` all (`Text.isInfixOf` markdown)

    it "its examples are Turtle the emitter writes, byte for byte" $ do
        let blocks = turtleBlocks markdown
        blocks `shouldSatisfy` (not . null)
        blocks `shouldSatisfy` (not . any Text.null)
        map TextEncoding.encodeUtf8 blocks `shouldSatisfy` all (`BS8.isInfixOf` turtle)

    it "its examples hold the triples of the datum node and of its structure, all of them" $ do
        let prefixes =
                BS8.unlines [l | l <- BS8.lines turtle, "@prefix" `BS8.isPrefixOf` l]
            quoted =
                prefixes <> TextEncoding.encodeUtf8 (Text.unlines (turtleBlocks markdown))
            nodes = datumAndStructure triples
            expected = Set.fromList [t | t@(Triple s _ _) <- triples, s `Set.member` nodes]
        Set.size expected `shouldSatisfy` (>= 15)
        fmap (Set.fromList . graphTriples) (readTurtleGraph defaultLimits "docs.ttl" quoted)
            `shouldBe` Right expected

    it "what a datum node carries beside the tree is what the page says, in each of the three cases" $ do
        let datum = PLC.Constr 0 [PLC.B "a", PLC.B "b"]
            tx = transactionOf [txInOf (replicate 64 '7') 0] [scriptOutputAt swapScriptHash datum]
            with title second =
                case parseBlueprintJSON (twoFieldBlueprint title second) of
                    Right b -> [(swapScriptHash, b, "two-fields")]
                    Left err -> error err
            predicatesOf ts = Set.fromList [localName p | Triple _ p _ <- ts, localName p `elem` ["hasRawBytes", "decodeError"]]
            wholeDatum = Set.fromList ["hasRawBytes"]
        none <- emittedTriplesWith [] tx
        decoded <- emittedTriplesWith (with "first" "second") tx
        failing <- emittedTriplesWith (with "first" "second") (transactionOf [txInOf (replicate 64 '7') 0] [scriptOutputAt swapScriptHash (PLC.I 5)])
        (predicatesOf none, predicatesOf decoded) `shouldBe` (wholeDatum, Set.empty)
        predicatesOf failing `shouldBe` Set.fromList ["hasRawBytes", "decodeError"]
        forM_ [none, decoded, failing] $ \ts ->
            [() | Triple _ p _ <- ts, p == cardano "hasPlutusData"] `shouldSatisfy` ((== 1) . length)
        markdown `shouldSatisfy` \text -> all (`Text.isInfixOf` text) ["hasRawBytes", "decode error"]

    it "the changelog of tx-rdf-core names the edge from a datum to its structure" $ do
        let unreleased = fst (Text.breakOn "\n## 0." changelog)
            edge =
                [ Text.takeWhileEnd (/= '#') iri
                | Triple _ (Iri iri) _ <- triples
                , Iri iri == cardano "hasPlutusData"
                ]
        edge `shouldSatisfy` (not . null)
        edge `shouldSatisfy` all (`Text.isInfixOf` unreleased)
