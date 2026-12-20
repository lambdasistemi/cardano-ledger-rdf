{-# LANGUAGE LambdaCase #-}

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
-}
module Cardano.Tx.RuleSetRepaymentSpec (spec) where

import Control.Monad (forM_, (>=>))
import Data.Text qualified as Text
import Test.Hspec (Spec, describe, it, shouldBe, shouldSatisfy)

import Cardano.Tx.RuleSet (
    ExampleOutcome (..),
    Expectation (..),
    Observation (..),
    checkPackageExamples,
    loadRuleSetPackage,
    renderPackageRefusal,
 )

import Fixtures.RuleSet.Support (withPackageCopy)

spec :: Spec
spec = describe "repayment-join-rule" $ do
    it "the honest transactions pass and the controls are reported" $
        withPackageCopy "repayment" $
            loadRuleSetPackage Nothing >=> \case
                Left refusal -> fail (Text.unpack (renderPackageRefusal refusal))
                Right package -> do
                    let outcomes = checkPackageExamples package
                    length outcomes `shouldBe` 5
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
