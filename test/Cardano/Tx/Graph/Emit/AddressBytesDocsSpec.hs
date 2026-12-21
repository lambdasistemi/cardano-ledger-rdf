{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.Tx.Graph.Emit.AddressBytesDocsSpec
Description : The documentation of the bytes of an address says what the emitter writes (issue 155).
License     : Apache-2.0

The page @docs\/vocab\/cardano\/address-bytes.md@ shows the address nodes of
one cancellation of an order as Turtle the emitter writes byte for byte, each
with its @cardano:addressBytesHex@, and a rule that compares that literal
with a field of a datum by equality. The specification runs the rule of the
page over the graphs of the emitter: it matches the cancellation that pays
the refund address of the datum, and neither of two cancellations that pay an
address differing in one part.
-}
module Cardano.Tx.Graph.Emit.AddressBytesDocsSpec (spec) where

import Control.Exception (IOException, try)
import Control.Monad (forM_)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BS8
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Lens.Micro ((&), (.~))
import Test.Hspec (Spec, describe, it, runIO, shouldBe, shouldNotBe, shouldReturn, shouldSatisfy)

import Cardano.Ledger.Address (Addr, serialiseAddr)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (collateralInputsTxBodyL, collateralReturnTxBodyL)
import Cardano.Ledger.BaseTypes (StrictMaybe (SJust))
import Cardano.Tx.Build (output, spend)
import Cardano.Tx.Decode (ConwayTx)
import Cardano.Tx.Graph.Emit (EmitFormat (Turtle), ResolvedUTxO, emit, renderEmitError, serialize)
import Cardano.Tx.Shacl (
    Triple (..),
    defaultLimits,
    graphTriples,
    loadShapes,
    readTurtleGraph,
    renderRefusal,
    reportConforms,
    validate,
 )

import Cardano.Tx.Graph.Emit.AssetClassPartsSpec (hexOf)
import Cardano.Tx.Graph.Emit.AssetTriplesDocsSpec (mentionsTerm)
import Cardano.Tx.Graph.Emit.PlutusDataFixtures (cardano, indexOf, rdfType)
import Cardano.Tx.Graph.Emit.RedeemerDocsSpec (fencedBlocks, turtleBlocks)
import Cardano.Tx.Graph.Emit.StakePointerFixtures (outputAt)
import Fixtures.RuleSet.Transactions (
    cancelPaying,
    refundAddress,
    refundAddressOnAnotherNetwork,
    refundAddressWithAnotherStake,
    refundOrder,
 )
import Fixtures.TxGraph.Helpers (TxBuilder (..), mkTx, stubTxIn)

page :: FilePath
page = "docs/vocab/cardano/address-bytes.md"

readOrEmpty :: FilePath -> IO Text
readOrEmpty path = do
    result <- try (BS.readFile path) :: IO (Either IOException BS.ByteString)
    pure (either (const "") TextEncoding.decodeUtf8 result)

-- | The Turtle the emitter writes for a transaction, with the given spent outputs.
turtleWith :: ResolvedUTxO -> ConwayTx -> IO BS.ByteString
turtleWith utxo tx =
    either (fail . renderEmitError) (pure . serialize Turtle "tx") $
        emit tx utxo [] []

-- | The Turtle the emitter writes for a cancellation of the order.
turtleOf :: ConwayTx -> IO BS.ByteString
turtleOf = turtleWith (uncurry Map.singleton refundOrder)

{- | Whether the block, as printed on the page and with nothing added to it, is
a pattern that a transaction of the graph matches. The block is the whole body
of the query: it binds $this itself, as the page shows.
-}
matchesAsPrinted :: BS.ByteString -> Text -> Either String Bool
matchesAsPrinted turtle block = do
    shapes <-
        either (Left . Text.unpack . renderRefusal) Right $
            loadShapes defaultLimits [("docs.shacl.ttl", TextEncoding.encodeUtf8 shape)]
    graph <-
        either (Left . Text.unpack . renderRefusal) Right $
            readTurtleGraph defaultLimits "example.ttl" turtle
    report <- either (Left . Text.unpack . renderRefusal) Right (validate defaultLimits shapes graph)
    pure (not (reportConforms report))
  where
    shape =
        Text.unlines
            [ "@prefix sh: <http://www.w3.org/ns/shacl#> ."
            , "<urn:docs:shape> a sh:NodeShape ;"
            , "  sh:targetClass <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#Transaction> ;"
            , "  sh:severity sh:Violation ;"
            , "  sh:sparql [ sh:message \"matched\" ; sh:select \"\"\""
            , "PREFIX cardano: <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#>"
            , "SELECT $this WHERE {"
            , block
            , "}"
            , "\"\"\" ] ."
            ]

-- | A cancellation of the order paying one output at an address.
cancellationAt :: Addr -> ConwayTx
cancellationAt address = cancelPaying [outputAt address]

spec :: Spec
spec = describe "address bytes docs" $ do
    markdown <- runIO (readOrEmpty page)
    index' <- runIO (readOrEmpty "docs/vocab/cardano/index.md")
    changelog <- runIO (readOrEmpty "tx-rdf-core/CHANGELOG.md")
    mkdocs <- runIO (readOrEmpty "mkdocs.yml")
    turtle <- runIO (turtleOf (cancellationAt refundAddress))
    let blocks = turtleBlocks markdown
        graph = either (const Map.empty) (indexOf . graphTriples) (readTurtleGraph defaultLimits "tx.ttl" turtle)
        addresses =
            [s | (s, props) <- Map.toList graph, (rdfType, cardano "Address") `elem` props]

    it "the page is in the navigation of the site and the namespace page" $ do
        mkdocs `shouldSatisfy` Text.isInfixOf "vocab/cardano/address-bytes.md"
        index' `shouldSatisfy` Text.isInfixOf "address-bytes.md"
        index' `shouldSatisfy` Text.isInfixOf "cardano:addressBytesHex"

    it "its examples are Turtle the emitter writes, byte for byte" $ do
        blocks `shouldSatisfy` (not . null)
        blocks `shouldSatisfy` (not . any Text.null)
        map TextEncoding.encodeUtf8 blocks `shouldSatisfy` all (`BS8.isInfixOf` turtle)

    it "the page shows each address node of the cancellation with its literal, all of its triples and nothing else" $ do
        length addresses `shouldBe` 2
        let shownNodes = Set.fromList addresses
            shown =
                Set.fromList
                    [ t
                    | t@(Triple s _ _) <- graphTriplesOf graph
                    , s `Set.member` shownNodes
                    ]
            prefixes =
                BS8.unlines [l | l <- BS8.lines turtle, "@prefix" `BS8.isPrefixOf` l]
            quoted = prefixes <> TextEncoding.encodeUtf8 (Text.unlines blocks)
        fmap (Set.fromList . graphTriples) (readTurtleGraph defaultLimits "docs.ttl" quoted)
            `shouldSatisfy` either (const False) (shown `Set.isSubsetOf`)
        -- the literal of the refund address is the ledger's serialisation
        Text.isInfixOf
            ("cardano:addressBytesHex \"" <> hexOf (serialiseAddr refundAddress) <> "\"")
            (Text.unlines blocks)
            `shouldBe` True

    it "the page says what the literal is and how a rule uses it"
        $ forM_
            [ "cardano:addressBytesHex"
            , "cardano:bytesHex"
            , "lowercase hex"
            , "header"
            , "bech32"
            , "equality"
            ]
        $ \phrase -> (phrase, Text.isInfixOf phrase markdown) `shouldBe` (phrase, True)

    describe "the rule of the page" $ do
        let ruleBlocks = case fencedBlocks markdown of
                Right found -> [b | ("sparql", b) <- found]
                Left problem -> error problem
            reports block address = do
                graph' <- turtleOf (cancellationAt address)
                pure (matchesAsPrinted graph' block)
            -- a cancellation that spends a second output at the refund address
            -- (or returns collateral to it) and pays it nothing
            spendsWithoutPaying block = do
                spent <- turtleWith spentUtxo spendingTx
                returned <- turtleWith (uncurry Map.singleton refundOrder) returningTx
                pure (matchesAsPrinted spent block, matchesAsPrinted returned block)
        it "matches the cancellation that pays the refund address of the datum, and neither cancellation that pays an address differing in one part" $ do
            length ruleBlocks `shouldBe` 1
            let block = onlyBlock ruleBlocks
            honest <- reports block refundAddress
            stake <- reports block refundAddressWithAnotherStake
            network <- reports block refundAddressOnAnotherNetwork
            (honest, stake, network) `shouldBe` (Right True, Right False, Right False)
        it "compares by equality: without the line that reads the literal of the address it matches the controls too" $ do
            let block = onlyBlock ruleBlocks
                without =
                    Text.unlines
                        [l | l <- Text.lines block, not ("cardano:addressBytesHex" `Text.isInfixOf` l)]
            without `shouldNotBe` block
            stake <- reports without refundAddressWithAnotherStake
            network <- reports without refundAddressOnAnotherNetwork
            (stake, network) `shouldBe` (Right True, Right True)
        it "binds the output to the transaction: a second spent output at the refund address, or a collateral return to it, with no payment, is not matched" $ do
            let block = onlyBlock ruleBlocks
            "$this cardano:hasOutput ?output" `Text.isInfixOf` block `shouldBe` True
            spendsWithoutPaying block `shouldReturn` (Right False, Right False)
            -- the control of the control: the block without that binding matches both
            let unbound = Text.unlines [l | l <- Text.lines block, not ("cardano:hasOutput" `Text.isInfixOf` l)]
            unbound `shouldNotBe` block
            spendsWithoutPaying unbound `shouldReturn` (Right True, Right True)

    it "the changelog of tx-rdf-core names the literal" $ do
        let unreleased = fst (Text.breakOn "\n## 0." changelog)
        unreleased `shouldSatisfy` mentionsTerm "cardano:addressBytesHex"
  where
    extraIn = stubTxIn 90
    spentUtxo = Map.fromList [refundOrder, (extraIn, outputAt refundAddress)]
    -- the order and a second output at the refund address are spent; the only
    -- output goes to another stake key
    spendingTx =
        mkTx . TxBuilder $ do
            _ <- spend (fst refundOrder)
            _ <- spend extraIn
            _ <- output (outputAt refundAddressWithAnotherStake)
            pure ()
    -- the order is spent, the only output goes to another stake key and the
    -- collateral returns to the refund address
    returningTx =
        mkTx
            ( TxBuilder $ do
                _ <- spend (fst refundOrder)
                _ <- output (outputAt refundAddressWithAnotherStake)
                pure ()
            )
            & bodyTxL . collateralInputsTxBodyL .~ Set.singleton (stubTxIn 91)
            & bodyTxL . collateralReturnTxBodyL .~ SJust (outputAt refundAddress)
    onlyBlock = \case
        [b] -> b
        other -> error ("sparql blocks of the page: " <> show (length other))
    graphTriplesOf idx = [Triple s p o | (s, ps) <- Map.toList idx, (p, o) <- ps]
