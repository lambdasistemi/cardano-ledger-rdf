{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.Tx.Graph.Emit.AssetClassDocsSpec
Description : The documentation of the asset class parts says what the emitter writes (issue 124).
License     : Apache-2.0

The page @docs\/vocab\/cardano\/asset-classes.md@ shows, on one example,
the two edges of an asset class node, the empty asset name included, as
Turtle the emitter writes byte for byte.
-}
module Cardano.Tx.Graph.Emit.AssetClassDocsSpec (spec) where

import Control.Exception (IOException, try)
import Control.Monad (forM_, void)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BS8
import Data.List (sort)
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Test.Hspec (Spec, describe, it, runIO, shouldBe, shouldSatisfy)

import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Api.Tx.Out (mkBasicTxOut)
import Cardano.Ledger.BaseTypes (Network (Testnet))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Credential (
    Credential (ScriptHashObj),
    StakeReference (StakeRefNull),
 )
import Cardano.Ledger.Mary.Value (
    AssetName (..),
    MaryValue (..),
    MultiAsset (..),
    PolicyID (..),
 )
import Cardano.Tx.Build (output)
import Cardano.Tx.Decode (ConwayTx)
import Cardano.Tx.Graph.Emit (EmitFormat (Turtle), emit, renderEmitError, serialize)
import Cardano.Tx.Graph.Rules.Load (RulesLoadResult (..), loadRulesFile)
import Cardano.Tx.Shacl (
    Literal (..),
    Term (..),
    Triple (..),
    defaultLimits,
    graphTriples,
    readTurtleGraph,
 )

import Cardano.Tx.Graph.Emit.PlutusDataFixtures (cardano, indexOf)
import Cardano.Tx.Graph.Emit.RedeemerDocsSpec (turtleBlocks)
import Cardano.Tx.Graph.Emit.RedeemerFixtures (emittedWith, scriptHashOf)
import Fixtures.TxGraph.Helpers (TxBuilder (..), mkTx)

page :: FilePath
page = "docs/vocab/cardano/asset-classes.md"

readOrEmpty :: FilePath -> IO Text
readOrEmpty path = do
    result <- try (BS.readFile path) :: IO (Either IOException BS.ByteString)
    pure (either (const "") TextEncoding.decodeUtf8 result)

{- | The example of the page: one output holding two asset classes of one
policy, the empty asset name and a named one.
-}
example :: ConwayTx
example =
    mkTx . TxBuilder $
        void $
            output
                ( mkBasicTxOut
                    (Addr Testnet (ScriptHashObj (scriptHashOf 9)) StakeRefNull)
                    ( MaryValue
                        (Coin 2_000_000)
                        ( MultiAsset
                            ( Map.singleton
                                (PolicyID (scriptHashOf 17))
                                (Map.fromList [(AssetName "", 1), (AssetName "alpha", 2)])
                            )
                        )
                    )
                )

localName :: Term -> Text
localName = \case
    Iri iri | prefix `Text.isPrefixOf` iri -> Text.drop (Text.length prefix) iri
    _ -> ""
  where
    prefix = "https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#"

-- | The triples of a Turtle text.
triplesOf :: BS.ByteString -> IO [Triple]
triplesOf bytes =
    either (fail . show) (pure . graphTriples) (readTurtleGraph defaultLimits "graph.ttl" bytes)

spec :: Spec
spec = describe "asset class docs" $ do
    markdown <- runIO (readOrEmpty page)
    changelog <- runIO (readOrEmpty "tx-rdf-core/CHANGELOG.md")
    mkdocs <- runIO (readOrEmpty "mkdocs.yml")
    triples <- runIO (emittedWith [] Map.empty example)
    turtle <-
        runIO $
            either (fail . renderEmitError) (pure . serialize Turtle "tx") $
                emit example Map.empty [] []
    fixtureTurtle <- runIO (BS.readFile "test/fixtures/tx-graph/03-multi-asset-transfer/expected.ttl")
    fixtureTriples <- runIO (triplesOf fixtureTurtle)
    overlayTriples <-
        runIO $
            loadRulesFile "test/fixtures/tx-graph/03-multi-asset-transfer/rules.yaml"
                >>= \case
                    Right result -> triplesOf (rulesOverlayTurtle result)
                    Left err -> fail (show err)
    let exampleBlocks =
            [b | b <- turtleBlocks markdown, TextEncoding.encodeUtf8 b `BS8.isInfixOf` turtle]
        fixtureBlocks =
            [b | b <- turtleBlocks markdown, not (TextEncoding.encodeUtf8 b `BS8.isInfixOf` turtle)]

    it "the page is in the navigation of the site" $
        mkdocs `shouldSatisfy` Text.isInfixOf "vocab/cardano/asset-classes.md"

    it "its examples are Turtle the emitter writes, byte for byte" $ do
        let blocks = turtleBlocks markdown
        blocks `shouldSatisfy` (not . null)
        blocks `shouldSatisfy` (not . any Text.null)
        map TextEncoding.encodeUtf8 blocks
            `shouldSatisfy` all (\b -> b `BS8.isInfixOf` turtle || b `BS8.isInfixOf` fixtureTurtle)
        -- every block comes from one of the two
        length exampleBlocks + length fixtureBlocks `shouldBe` length blocks
        length fixtureBlocks `shouldBe` 2

    it "its examples hold the triples of every asset class node of the example and the nodes its two edges reach, all of them" $ do
        let prefixes =
                BS8.unlines [l | l <- BS8.lines turtle, "@prefix" `BS8.isPrefixOf` l]
            quoted =
                prefixes <> TextEncoding.encodeUtf8 (Text.unlines exampleBlocks)
            index = indexOf triples
            assetClasses =
                [ s
                | Triple s p (Lit l) <- triples
                , p == cardano "leafType"
                , literalLexical l == "AssetClass"
                ]
            parts =
                [ o
                | c <- assetClasses
                , edge <- ["hasPolicy", "hasAssetName"]
                , (p, o) <- Map.findWithDefault [] c index
                , p == cardano edge
                ]
            nodes = Set.fromList (assetClasses <> parts)
            expected = Set.fromList [t | t@(Triple s _ _) <- triples, s `Set.member` nodes]
        length assetClasses `shouldBe` 2
        fmap (Set.fromList . graphTriples) (readTurtleGraph defaultLimits "docs.ttl" quoted)
            `shouldBe` Right expected
        [localName p | Triple _ p _ <- Set.toList expected]
            `shouldSatisfy` \names -> all (`elem` names) ["hasPolicy", "hasAssetName", "bytesHex"]
        -- the empty asset name is shown: a node whose bytesHex is the empty string
        Text.unlines exampleBlocks `shouldSatisfy` Text.isInfixOf "cardano:bytesHex \"\""

    it "an overlay entity reaches the edges through the transaction: the overlay's block has none, the transaction's block has both" $ do
        let prefixes =
                BS8.unlines [l | l <- BS8.lines fixtureTurtle, "@prefix" `BS8.isPrefixOf` l]
            parsed block =
                fmap graphTriples . readTurtleGraph defaultLimits "docs.ttl" $
                    prefixes <> TextEncoding.encodeUtf8 block
            edgesIn ts = [localName p | Triple _ p _ <- ts, localName p `elem` ["hasPolicy", "hasAssetName"]]
        (overlayBlock, bodyBlock) <- case fixtureBlocks of
            [o, b] -> pure (o, b)
            other -> fail ("blocks of the fixture: " <> show (length other))
        fmap edgesIn (parsed overlayBlock) `shouldBe` Right []
        fmap (sort . edgesIn) (parsed bodyBlock) `shouldBe` Right ["hasAssetName", "hasPolicy"]
        -- the overlay of the rules writes no edge at all, the joint graph does
        edgesIn overlayTriples `shouldBe` []
        edgesIn fixtureTriples `shouldSatisfy` (not . null)
        -- the entity block of the page is the overlay's
        overlayBlock `shouldSatisfy` Text.isInfixOf "cardano:Entity"

    it "the page says what the edges are for" $
        forM_ ["cardano:hasPolicy", "cardano:hasAssetName", "empty asset name", "lowercase"] $ \phrase ->
            (phrase, Text.isInfixOf phrase markdown) `shouldBe` (phrase, True)

    it "the changelog of tx-rdf-core names the two edges" $ do
        let unreleased = fst (Text.breakOn "\n## 0." changelog)
        forM_ ["hasPolicy", "hasAssetName"] $ \term ->
            (term, Text.isInfixOf term unreleased) `shouldBe` (term, True)
