{- |
Module      : Cardano.Tx.Graph.Emit.CatMergeCompositionSpec
Description : Cat-merge composability property for transaction Turtle.
License     : Apache-2.0

Issue #56 promotes content-addressed blank nodes to IRIs so two
independently emitted transaction responses can be concatenated and queried
without relying on parser-specific blank-node label behavior.
-}
module Cardano.Tx.Graph.Emit.CatMergeCompositionSpec (spec) where

import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BS8
import Data.Map.Strict qualified as Map

import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Hashes (hashAnnotated)
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Lens.Micro ((^.))

import Cardano.Tx.Build (output, spend)
import Cardano.Tx.Decode (ConwayTx)
import Cardano.Tx.Graph.Emit (
    EmitFormat (..),
    emit,
    serialize,
 )
import Cardano.Tx.Shacl (
    Literal (..),
    Refusal,
    Report (..),
    Result (..),
    Term (Lit),
    defaultLimits,
    loadShapes,
    readTurtleGraph,
    validate,
 )
import Fixtures.TxGraph.Helpers (
    TxBuilder (..),
    mkTx,
    stubTxOut,
 )
import Fixtures.TxGraph.S02_AliceBobAda qualified as S02

import Test.Hspec (
    Spec,
    describe,
    it,
    shouldBe,
 )

spec :: Spec
spec =
    describe "Cardano.Tx.Graph.Emit cat-merge composition (#56)" $
        it "joins a spending input to the producing output across concatenated Turtle" $ do
            let merged = renderTx "cat-a" txA <> renderTx "cat-b" txB
            fmap (map spoken . reportResults) (spentOutputs merged)
                `shouldBe` Right [Just "10000000"]
  where
    spoken result = case resultValue result of
        Just (Lit literal) -> Just (literalLexical literal)
        _ -> Nothing

-- | The lovelace of every output an input of the graph spends.
spentOutputs :: BS.ByteString -> Either Refusal Report
spentOutputs ttl = do
    shapes <- loadShapes defaultLimits [("spent.shacl.ttl", spentOutputRule)]
    graph <- readTurtleGraph defaultLimits "merged.ttl" ttl
    validate defaultLimits shapes graph

txA :: ConwayTx
txA = S02.tx

txB :: ConwayTx
txB =
    mkTx . TxBuilder $ do
        _ <- spend (TxIn (txIdOf txA) (TxIx 0))
        _ <- output (stubTxOut 9_825_000)
        pure ()

renderTx :: FilePath -> ConwayTx -> BS.ByteString
renderTx slug tx =
    case emit tx Map.empty [] [] of
        Left err -> error ("CatMergeCompositionSpec emit failed: " <> show err)
        Right g -> serialize Turtle slug g

txIdOf :: ConwayTx -> TxId
txIdOf tx = TxId (hashAnnotated (tx ^. bodyTxL))

spentOutputRule :: BS.ByteString
spentOutputRule =
    BS8.pack . unlines $
        [ "@prefix sh: <http://www.w3.org/ns/shacl#> ."
        , "@prefix cardano: <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#> ."
        , "<https://example.test/spent-output> a sh:NodeShape ;"
        , "  sh:targetSubjectsOf cardano:fromTxOutRef ;"
        , "  sh:sparql [ sh:message \"spent\" ; sh:select \"\"\""
        , "    PREFIX cardano: <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#>"
        , "    SELECT $this ?value WHERE {"
        , "      $this cardano:fromTxOutRef ?ref ."
        , "      ?ref cardano:hasTxId ?aTxId ; cardano:hasIndex ?i ."
        , "      ?aTxSubj cardano:hasTxId ?aTxId ; cardano:hasOutput ?aOutput ."
        , "      ?aOutput cardano:hasIndex ?i ; cardano:lovelace ?value ."
        , "    }"
        , "  \"\"\" ] ."
        ]
