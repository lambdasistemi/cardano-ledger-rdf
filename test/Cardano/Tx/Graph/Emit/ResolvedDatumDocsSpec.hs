{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.Tx.Graph.Emit.ResolvedDatumDocsSpec
Description : The documentation shows the datum of a resolved output (issue 151).
License     : Apache-2.0

The page @docs\/vocab\/cardano\/resolved-datum.md@ names the edges that lead
from a spent input to the datum of its resolved output and quotes, as its
example, Turtle that the emitter writes for a transaction spending an output
with an inline datum, byte for byte. The quoted blocks, read as Turtle, are
exactly the triples of the resolved output (its @cardano:hasDatum@ edge
included), of the datum node and of its structure: a block cut short, or
one that holds no triple, differs from them. The changelog of @tx-rdf-core@ names the edge.
-}
module Cardano.Tx.Graph.Emit.ResolvedDatumDocsSpec (spec) where

import Control.Exception (IOException, try)
import Data.ByteString.Char8 qualified as BS8
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import PlutusCore.Data qualified as PLC
import Test.Hspec (Spec, describe, it, runIO, shouldBe, shouldSatisfy)

import Cardano.Tx.Graph.Emit (
    EmitFormat (Turtle),
    emit,
    renderEmitError,
    serialize,
 )
import Cardano.Tx.Shacl (
    Triple (..),
    defaultLimits,
    graphTriples,
    readTurtleGraph,
 )

import Cardano.Tx.Graph.Emit.PlutusDataFixtures

page :: FilePath
page = "docs/vocab/cardano/resolved-datum.md"

readOrEmpty :: FilePath -> IO Text
readOrEmpty path = do
    result <- try (BS8.readFile path) :: IO (Either IOException BS8.ByteString)
    pure (either (const "") TextEncoding.decodeUtf8 result)

-- | A transaction spending an output whose inline datum names an input.
example :: IO (BS8.ByteString, [Triple])
example = do
    let spent = txInOf (replicate 64 '7') 0
        datum = PLC.Constr 0 [PLC.B "refund", PLC.I 1]
        tx = transactionOf [spent] [keyOutput 1 (PLC.I 0)]
        resolved = Map.fromList [(spent, keyOutput 2 datum)]
    turtle <-
        either (fail . renderEmitError) (pure . serialize Turtle "tx") $
            emit tx resolved [] []
    triples <-
        either (fail . show) (pure . graphTriples) $
            readTurtleGraph defaultLimits "transaction.ttl" turtle
    pure (turtle, triples)

{- | What the page quotes: the triples of each resolved output, the
@cardano:hasDatum@ edge among them, and the datum node and what lies below
it (its hash node, its data tree).
-}
datumTriples :: [Triple] -> Set.Set Triple
datumTriples triples =
    Set.fromList
        [ t
        | t@(Triple s _ _) <- triples
        , s `elem` resolved || s `Set.member` inside
        ]
  where
    index = indexOf triples
    resolved = [o | Triple _ p o <- triples, p == cardano "resolvedTo"]
    roots =
        [ o
        | Triple s p o <- triples
        , p == cardano "hasDatum"
        , s `elem` resolved
        ]
    inside = go Set.empty roots
    go seen [] = seen
    go seen (n : rest)
        | n `Set.member` seen = go seen rest
        | otherwise =
            go (Set.insert n seen) ([o | (_, o) <- Map.findWithDefault [] n index] <> rest)

-- | The text of every fenced turtle block of a page.
turtleBlocks :: Text -> [Text]
turtleBlocks markdown =
    map
        (Text.strip . fst . Text.breakOn "```")
        (drop 1 (Text.splitOn "```turtle\n" markdown))

spec :: Spec
spec = describe "resolved-datum docs" $ do
    markdown <- runIO (readOrEmpty page)
    changelog <- runIO (readOrEmpty "tx-rdf-core/CHANGELOG.md")
    (turtle, triples) <- runIO example

    it "the page names the edges from a spent input to the datum of its resolved output" $
        markdown
            `shouldSatisfy` \text ->
                all (`Text.isInfixOf` text) ["resolvedTo", "hasDatum", "hasHash", "hasPlutusData"]

    it "its examples are Turtle the emitter writes, byte for byte" $ do
        let blocks = turtleBlocks markdown
        blocks `shouldSatisfy` (not . null)
        blocks `shouldSatisfy` (not . any Text.null)
        map TextEncoding.encodeUtf8 blocks `shouldSatisfy` all (`BS8.isInfixOf` turtle)

    it "its examples hold the datum edge of the resolved output, the datum node and its structure, all of them" $ do
        let prefixes =
                BS8.unlines [l | l <- BS8.lines turtle, "@prefix" `BS8.isPrefixOf` l]
            quoted =
                prefixes <> TextEncoding.encodeUtf8 (Text.unlines (turtleBlocks markdown))
            expected = datumTriples triples
        Set.size expected `shouldSatisfy` (>= 10)
        let parsed =
                fmap
                    (Set.fromList . graphTriples)
                    (readTurtleGraph defaultLimits "docs.ttl" quoted)
        parsed `shouldBe` Right expected
        -- the edge of the resolved output is quoted, not only named in prose
        parsed
            `shouldSatisfy` either
                (const False)
                (any (\(Triple _ p _) -> p == cardano "hasDatum"))

    it "the changelog of tx-rdf-core names the datum of a resolved output" $ do
        let unreleased = fst (Text.breakOn "\n## 0." changelog)
        unreleased `shouldSatisfy` \text ->
            all (`Text.isInfixOf` text) ["resolved", "cardano:hasDatum"]
