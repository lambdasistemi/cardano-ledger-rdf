{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.Tx.Graph.Emit.ReferenceInputDocsSpec
Description : The documentation shows the output a reference input resolves to (issue 159).
License     : Apache-2.0

The page @docs\/vocab\/cardano\/reference-input-resolved.md@ says that a
reference input carries its resolved output, as a spent input does, and quotes,
as its example, Turtle that the emitter writes for a transaction reading an
output with an inline datum, byte for byte. The quoted blocks, read as Turtle,
are exactly the triples of the reference input, of its resolved output, and of
the datum node of that output with its structure: a block cut short, or one
that holds no triple, differs from them. The changelog of @tx-rdf-core@ names
the edge.
-}
module Cardano.Tx.Graph.Emit.ReferenceInputDocsSpec (spec) where

import Control.Exception (IOException, try)
import Data.ByteString.Char8 qualified as BS8
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import PlutusCore.Data qualified as PLC
import Test.Hspec (Spec, describe, it, runIO, shouldBe, shouldSatisfy)

import Cardano.Ledger.Api.Tx.Out (TxOut)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Tx.Build (output, reference)
import Cardano.Tx.Decode (ConwayTx)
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
import Fixtures.TxGraph.Helpers (TxBuilder (..), mkTx)

page :: FilePath
page = "docs/vocab/cardano/reference-input-resolved.md"

readOrEmpty :: FilePath -> IO Text
readOrEmpty path = do
    result <- try (BS8.readFile path) :: IO (Either IOException BS8.ByteString)
    pure (either (const "") TextEncoding.decodeUtf8 result)

-- | A transaction reading an output whose inline datum holds a value.
example :: IO (BS8.ByteString, [Triple])
example = do
    let configuration = txInOf (replicate 64 '7') 0
        datum = PLC.Constr 0 [PLC.I 1500000]
        tx :: ConwayTx
        tx = mkTx . TxBuilder $ do
            reference configuration
            mapM_ output [keyOutput 1 (PLC.I 0) :: TxOut ConwayEra]
        resolved = Map.fromList [(configuration, keyOutput 2 datum)]
    turtle <-
        either (fail . renderEmitError) (pure . serialize Turtle "tx") $
            emit tx resolved [] []
    triples <-
        either (fail . show) (pure . graphTriples) $
            readTurtleGraph defaultLimits "transaction.ttl" turtle
    pure (turtle, triples)

{- | What the page quotes: the triples of each reference input, of the output
it resolves to, and of the datum node of that output and what lies below it
(its hash node, its data tree).
-}
quotedTriples :: [Triple] -> Set.Set Triple
quotedTriples triples =
    Set.fromList
        [ t
        | t@(Triple s _ _) <- triples
        , s `elem` referenced || s `elem` resolved || s `Set.member` inside
        ]
  where
    index = indexOf triples
    referenced = [o | Triple _ p o <- triples, p == cardano "hasReferenceInput"]
    resolved =
        [ o
        | Triple s p o <- triples
        , p == cardano "resolvedTo"
        , s `elem` referenced
        ]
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
spec = describe "reference-input-resolved docs" $ do
    markdown <- runIO (readOrEmpty page)
    changelog <- runIO (readOrEmpty "tx-rdf-core/CHANGELOG.md")
    (turtle, triples) <- runIO example

    it "the page says that a reference input carries its resolved output, with the edges that lead to its datum" $
        markdown
            `shouldSatisfy` \text ->
                all
                    (`Text.isInfixOf` text)
                    ["hasReferenceInput", "resolvedTo", "hasDatum", "hasPlutusData"]

    it "the page says what the root of an inline datum can be, and that an output paid to a Byron address stays unresolved" $ do
        markdown
            `shouldSatisfy` \text ->
                all
                    (`Text.isInfixOf` text)
                    ["constructor, integer, bytes, list or map", "Byron address", "stays unresolved"]

    it "its examples are Turtle the emitter writes, byte for byte" $ do
        let blocks = turtleBlocks markdown
        blocks `shouldSatisfy` (not . null)
        blocks `shouldSatisfy` (not . any Text.null)
        map TextEncoding.encodeUtf8 blocks `shouldSatisfy` all (`BS8.isInfixOf` turtle)

    it "its examples hold the reference input, its resolved output with the datum edge, the datum node and its structure, all of them" $ do
        let prefixes =
                BS8.unlines [l | l <- BS8.lines turtle, "@prefix" `BS8.isPrefixOf` l]
            quoted =
                prefixes <> TextEncoding.encodeUtf8 (Text.unlines (turtleBlocks markdown))
            expected = quotedTriples triples
        Set.size expected `shouldSatisfy` (>= 10)
        let parsed =
                fmap
                    (Set.fromList . graphTriples)
                    (readTurtleGraph defaultLimits "docs.ttl" quoted)
        parsed `shouldBe` Right expected
        -- the edge of the reference input is quoted, not only named in prose
        parsed
            `shouldSatisfy` either
                (const False)
                (any (\(Triple _ p _) -> p == cardano "resolvedTo"))

    it "the changelog of tx-rdf-core names the resolved output of a reference input" $ do
        let unreleased = fst (Text.breakOn "\n## 0." changelog)
        unreleased `shouldSatisfy` \text ->
            all (`Text.isInfixOf` text) ["reference input", "cardano:resolvedTo"]
        unreleased `shouldSatisfy` \text ->
            all (`Text.isInfixOf` text) ["Byron address", "stays unresolved"]
