{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.Tx.RuleSetAdvanceSpec
Description : A rule reads the redeemer of an advance of the checkpoint register (issue 123).
License     : Apache-2.0

The @register-advance@ fixture package holds a rule in the subset the
wallet runs: an advance of the @checkpoint_register@ validator that keeps
the bond must pay its premium to the output its redeemer names, which is
not the successor. The rule reaches the redeemer from the spent register
input by @cardano:redeemerFor@, reads @payee_output_index@ and
@successor_index@ by name from the typed fields, reads the bond from the
plutus data structure, and joins the index to the transaction's outputs.

The controls name another index, a missing index and an output that pays
too little; the specification also mutates the rule three ways and
requires the examples to notice.
-}
module Cardano.Tx.RuleSetAdvanceSpec (spec) where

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
rule = "rules/advance-pays-premium.shacl.ttl"

-- | The outcomes of the package with its rule text changed.
outcomesWith :: (Text -> Text) -> IO [ExampleOutcome]
outcomesWith change =
    withPackageCopy "register-advance" $ \root -> do
        original <- TextEncoding.decodeUtf8 <$> BS.readFile (root <> "/" <> rule)
        let changed = change original
        -- a mutation that changes nothing would test nothing
        changed `shouldNotBe` original
        BS.writeFile (root <> "/" <> rule) (TextEncoding.encodeUtf8 changed)
        loadRuleSetPackage Nothing root >>= \case
            Left refusal -> fail (Text.unpack (renderPackageRefusal refusal))
            Right package -> pure (checkPackageExamples package)

spec :: Spec
spec = describe "register-advance-rule" $ do
    it "the honest advances pass and the controls are reported" $
        withPackageCopy "register-advance" $
            loadRuleSetPackage Nothing >=> \case
                Left refusal -> fail (Text.unpack (renderPackageRefusal refusal))
                Right package -> do
                    let outcomes = checkPackageExamples package
                    length outcomes `shouldBe` 6
                    forM_ outcomes $ \outcome ->
                        ( outcomeExample outcome
                        , outcomeObserved outcome
                        )
                            `shouldBe` ( outcomeExample outcome
                                       , case outcomeExpected outcome of
                                            ExpectFires -> ObservedFires
                                            ExpectSilent -> ObservedSilent
                                       )
                    [o | o <- outcomes, outcomeExpected o == ExpectSilent]
                        `shouldSatisfy` ((> 1) . length)

    describe "a rule that does not read the redeemer is noticed by the examples" $ do
        it "one that does not tell the payee from the successor" $ do
            outcomes <-
                outcomesWith $
                    Text.replace "FILTER(?payee != ?successor)" "FILTER(?payee = ?payee)"
            outcomes `shouldSatisfy` (not . examplesHold)
        it "one that does not ask what the payee is paid" $ do
            outcomes <-
                outcomesWith $
                    Text.replace "FILTER(?paid >= 1000000)" "FILTER(?paid >= 0)"
            outcomes `shouldSatisfy` (not . examplesHold)
        it "one that does not read the bond" $ do
            outcomes <-
                outcomesWith $
                    Text.replace "?bond cardano:constrIndex 0 ." "?bond cardano:constrIndex ?kind ."
            outcomes `shouldSatisfy` (not . examplesHold)
