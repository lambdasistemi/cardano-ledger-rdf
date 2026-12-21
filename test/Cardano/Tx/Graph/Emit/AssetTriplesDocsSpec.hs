{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.Tx.Graph.Emit.AssetTriplesDocsSpec
Description : The documentation of an output's assets says what the emitter writes (issue 125).
License     : Apache-2.0

The page @docs\/vocab\/cardano\/output-assets.md@ shows one output holding
two assets, with the list behind @cardano:hasAssetValue@ and the
@cardano:hasAsset@ edges, as Turtle the emitter writes byte for byte, and
the entries the edges lead to are the entries the list holds.
-}
module Cardano.Tx.Graph.Emit.AssetTriplesDocsSpec (spec, mentionsTerm) where

import Control.Exception (IOException, try)
import Control.Monad (forM_, void)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BS8
import Data.Char (isAlphaNum)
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
import Cardano.Tx.Shacl (
    Term (..),
    Triple (..),
    defaultLimits,
    graphTriples,
    readTurtleGraph,
 )

import Cardano.Tx.Graph.Emit.PlutusDataFixtures (cardano, indexOf, objectsOf)
import Cardano.Tx.Graph.Emit.RedeemerDocsSpec (turtleBlocks)
import Cardano.Tx.Graph.Emit.RedeemerFixtures (emittedWith, scriptHashOf)
import Fixtures.TxGraph.Helpers (TxBuilder (..), mkTx)

page :: FilePath
page = "docs/vocab/cardano/output-assets.md"

readOrEmpty :: FilePath -> IO Text
readOrEmpty path = do
    result <- try (BS.readFile path) :: IO (Either IOException BS.ByteString)
    pure (either (const "") TextEncoding.decodeUtf8 result)

{- | The example of the page: one output holding two assets, of two
policies.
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
                            ( Map.fromList
                                [ (PolicyID (scriptHashOf 17), Map.singleton (AssetName "alpha") 3)
                                , (PolicyID (scriptHashOf 18), Map.singleton (AssetName "") 5)
                                ]
                            )
                        )
                    )
                )

spec :: Spec
spec = describe "asset triples docs" $ do
    markdown <- runIO (readOrEmpty page)
    classes <- runIO (readOrEmpty "docs/vocab/cardano/asset-classes.md")
    index' <- runIO (readOrEmpty "docs/vocab/cardano/index.md")
    changelog <- runIO (readOrEmpty "tx-rdf-core/CHANGELOG.md")
    mkdocs <- runIO (readOrEmpty "mkdocs.yml")
    triples <- runIO (emittedWith [] Map.empty example)
    turtle <-
        runIO $
            either (fail . renderEmitError) (pure . serialize Turtle "tx") $
                emit example Map.empty [] []
    let blocks = turtleBlocks markdown
        graph = indexOf triples
        rdfFirst = Iri "http://www.w3.org/1999/02/22-rdf-syntax-ns#first"
        outputs = [s | Triple s p _ <- triples, p == cardano "hasAssetValue"]

    it "the page is in the navigation of the site and the namespace page" $ do
        mkdocs `shouldSatisfy` Text.isInfixOf "vocab/cardano/output-assets.md"
        index' `shouldSatisfy` Text.isInfixOf "output-assets.md"

    it "its examples are Turtle the emitter writes, byte for byte" $ do
        blocks `shouldSatisfy` (not . null)
        blocks `shouldSatisfy` (not . any Text.null)
        map TextEncoding.encodeUtf8 blocks
            `shouldSatisfy` all (`BS8.isInfixOf` turtle)

    it "the output of the example holds two assets, and the page shows its list and its edges, all of them and nothing else" $ do
        outputNode <- case outputs of
            [o] -> pure o
            other -> fail ("outputs holding assets: " <> show (length other))
        let entries = objectsOf graph outputNode (cardano "hasAsset")
            cells = [s | Triple s p _ <- triples, p == rdfFirst]
            shown =
                Set.fromList
                    [ t
                    | t@(Triple s _ _) <- triples
                    , s `elem` (outputNode : cells <> entries)
                    ]
            prefixes =
                BS8.unlines [l | l <- BS8.lines turtle, "@prefix" `BS8.isPrefixOf` l]
            quoted = prefixes <> TextEncoding.encodeUtf8 (Text.unlines blocks)
        length entries `shouldBe` 2
        -- the list stays: its entries are the ones the edges lead to
        Set.fromList [o | Triple _ p o <- triples, p == rdfFirst] `shouldBe` Set.fromList entries
        -- the output block of the page holds both
        fmap (Set.fromList . graphTriples) (readTurtleGraph defaultLimits "docs.ttl" quoted)
            `shouldSatisfy` either (const False) (shown `Set.isSubsetOf`)
        [() | Triple s p _ <- Set.toList shown, s == outputNode, p == cardano "hasAssetValue"]
            `shouldBe` [()]

    it "the page says what the edges are for, and that the list stays"
        $ forM_
            [ "cardano:hasAsset"
            , "cardano:hasAssetValue"
            , "property path"
            , "one triple"
            , "lovelace"
            ]
        $ \phrase -> (phrase, Text.isInfixOf phrase markdown) `shouldBe` (phrase, True)

    it "the asset class page shows a rule that reads every asset of an output by hasAsset" $ do
        classes `shouldSatisfy` mentionsTerm "cardano:hasAsset"
        classes `shouldSatisfy` (not . Text.isInfixOf "reads one asset of the value's list")

    describe "a term is matched as a whole token" $
        it "a text with only the terms that begin with it does not mention it, one that has it does" $ do
            let neighbours = "cardano:hasAssetName and cardano:hasAssetValue and cardano:hasAsset_x"
            mentionsTerm "cardano:hasAsset" neighbours `shouldBe` False
            mentionsTerm "cardano:hasAssetName" neighbours `shouldBe` True
            mentionsTerm "cardano:hasAsset" (neighbours <> " and cardano:hasAsset.") `shouldBe` True
            mentionsTerm "cardano:hasAsset" "an edge, cardano:hasAsset, then" `shouldBe` True

    it "the changelog of tx-rdf-core names the edge" $ do
        let unreleased = fst (Text.breakOn "\n## 0." changelog)
        unreleased `shouldSatisfy` mentionsTerm "cardano:hasAsset"

{- | Whether a term occurs as a whole token: not followed by a character
a name goes on with, so @cardano:hasAssetName@ is not @cardano:hasAsset@.
-}
mentionsTerm :: Text -> Text -> Bool
mentionsTerm term text =
    any (endsHere . Text.drop (Text.length term) . snd) (Text.breakOnAll term text)
  where
    endsHere rest = maybe True (not . nameChar . fst) (Text.uncons rest)
    nameChar c = isAlphaNum c || c `elem` ("_-" :: String)
