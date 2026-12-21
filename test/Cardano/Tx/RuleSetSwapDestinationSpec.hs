{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.Tx.RuleSetSwapDestinationSpec
Description : A rule reads the datum of a spent output (issue 151).
License     : Apache-2.0

The @swap-destination@ fixture package holds a rule that reads a field of the
datum of an output the transaction spends: the order a swap cancellation
spends names, in its datum, the script that must be paid, and the rule
requires an output of the transaction to pay that script. The three examples are
the cancellation of a real mainnet order with its producer transaction (see
@SWAP-DESTINATION-PROVENANCE.md@): the honest one as it was built, the control
and two controls, each with exactly one fault: the payment credential of the output that pays the
destination changes its bytes, or is a key with the bytes of the script.

The rule is judged through the path a rule set package takes: loaded, and its
examples checked on the graph the emitter writes for each transaction with
the producers' outputs as resolved inputs. The graph of the transaction
alone, with no resolved datum, cannot satisfy it: the honest cancellation is
reported as long as the datum of the spent order is not in the graph.
-}
module Cardano.Tx.RuleSetSwapDestinationSpec (spec) where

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
rule = "rules/destination-paid.shacl.ttl"

-- | The outcomes of the package with its rule text changed.
outcomesWith :: (Text -> Text) -> IO [ExampleOutcome]
outcomesWith change =
    withPackageCopy "swap-destination" $ \root -> do
        original <- TextEncoding.decodeUtf8 <$> BS.readFile (root <> "/" <> rule)
        let changed = change original
        -- a mutation that changes nothing would test nothing
        changed `shouldNotBe` original
        BS.writeFile (root <> "/" <> rule) (TextEncoding.encodeUtf8 changed)
        loadRuleSetPackage Nothing root >>= \case
            Left refusal -> fail (Text.unpack (renderPackageRefusal refusal))
            Right package -> pure (checkPackageExamples package)

spec :: Spec
spec = describe "swap-destination-rule" $ do
    it "the honest cancellation passes and each control is reported" $
        withPackageCopy "swap-destination" $
            loadRuleSetPackage Nothing >=> \case
                Left refusal -> fail (Text.unpack (renderPackageRefusal refusal))
                Right package -> do
                    let outcomes = checkPackageExamples package
                    length outcomes `shouldBe` 3
                    forM_ outcomes $ \outcome ->
                        ( outcomeExample outcome
                        , outcomeObserved outcome
                        )
                            `shouldBe` ( outcomeExample outcome
                                       , case outcomeExpected outcome of
                                            ExpectFires -> ObservedFires
                                            ExpectSilent -> ObservedSilent
                                       )
                    [outcomeExpected o | o <- outcomes]
                        `shouldBe` [ExpectFires, ExpectFires, ExpectSilent]

    describe "a rule that reads the wrong part of the datum is noticed by the examples" $ do
        it "the stake credential of an output instead of its payment credential" $ do
            outcomes <-
                outcomesWith (Text.replace "cardano:hasPaymentCredential" "cardano:hasStakeCredential")
            outcomes `shouldSatisfy` (not . examplesHold)
        it "a payment credential of any leaf type, a key with the script's bytes included" $ do
            outcomes <-
                outcomesWith (Text.replace "                    ?paidId cardano:leafType \"PaymentScript\" .\n" "")
            outcomes `shouldSatisfy` (not . examplesHold)
        it "a field of the datum that is not the destination" $ do
            outcomes <-
                outcomesWith
                    ( Text.replace
                        "cardano:fieldIndex 3 ;\n                        cardano:fieldValue ?destination ."
                        "cardano:fieldIndex 2 ;\n                        cardano:fieldValue ?destination ."
                    )
            outcomes `shouldSatisfy` (not . examplesHold)
