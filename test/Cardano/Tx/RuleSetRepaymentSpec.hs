{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.Tx.RuleSetRepaymentSpec
Description : A rule joins a repayment datum to a spent input (issue 122).
License     : Apache-2.0

The @repayment@ fixture package holds a rule in the subset the wallet
runs: a transaction must pay an output whose inline datum is
@Constr 3 [Constr 0 [transaction id, output index]]@ naming an input it
spends. The join is plain equality of the shared @cardano:bytesHex@
value and of the index, and each example is judged on the graph the
emitter writes for its transaction.

The controls pair each component of the datum with the other inputs of
the transaction, so a rule that joins on the index alone, or on the
transaction id alone, reports an honest example or passes a control: the
specification mutates the rule both ways and requires the examples to
notice.
-}
module Cardano.Tx.RuleSetRepaymentSpec (spec) where

import Control.Monad (forM_, (>=>))
import Data.ByteString qualified as BS
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Test.Hspec (Spec, describe, it, shouldBe, shouldNotBe, shouldSatisfy)

import Cardano.Tx.RuleSet (
    ExampleOutcome (..),
    Expectation (..),
    Observation (..),
    checkPackageExamples,
    examplesHold,
    loadRuleSetPackage,
    renderPackageRefusal,
 )

import Fixtures.RuleSet.Support (withPackageCopy)

rule :: FilePath
rule = "rules/repayment-join.shacl.ttl"

-- | The outcomes of the package with its rule text changed.
outcomesWith :: (Text -> Text) -> IO [ExampleOutcome]
outcomesWith change =
    withPackageCopy "repayment" $ \root -> do
        original <- TextEncoding.decodeUtf8 <$> BS.readFile (root <> "/" <> rule)
        let changed = change original
        -- a mutation that changes nothing would test nothing
        changed `shouldNotBe` original
        BS.writeFile (root <> "/" <> rule) (TextEncoding.encodeUtf8 changed)
        loadRuleSetPackage Nothing root >>= \case
            Left refusal -> fail (Text.unpack (renderPackageRefusal refusal))
            Right package -> pure (checkPackageExamples package)

spec :: Spec
spec = describe "repayment-join-rule" $ do
    it "the honest transactions pass and the controls are reported" $
        withPackageCopy "repayment" $
            loadRuleSetPackage Nothing >=> \case
                Left refusal -> fail (Text.unpack (renderPackageRefusal refusal))
                Right package -> do
                    let outcomes = checkPackageExamples package
                    length outcomes `shouldBe` 7
                    forM_ outcomes $ \outcome ->
                        ( outcomeExample outcome
                        , outcomeObserved outcome
                        )
                            `shouldBe` ( outcomeExample outcome
                                       , case outcomeExpected outcome of
                                            ExpectFires -> ObservedFires
                                            ExpectSilent -> ObservedSilent
                                       )
                    [outcomeExpected o | o <- outcomes, outcomeExpected o == ExpectSilent]
                        `shouldSatisfy` ((> 1) . length)

    describe "a rule that joins on one component only is noticed by the examples" $ do
        it "the index alone" $ do
            outcomes <-
                outcomesWith $
                    Text.replace
                        "?ref cardano:hasTxId ?spentId ;\n                        cardano:hasIndex ?index .\n                    ?spentId cardano:bytesHex ?hex ."
                        "?ref cardano:hasIndex ?index ."
            outcomes `shouldSatisfy` (not . examplesHold)
        it "the transaction id alone" $ do
            outcomes <-
                outcomesWith $
                    Text.replace
                        "?ref cardano:hasTxId ?spentId ;\n                        cardano:hasIndex ?index ."
                        "?ref cardano:hasTxId ?spentId ."
            outcomes `shouldSatisfy` (not . examplesHold)
