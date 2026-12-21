{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.Tx.RuleSetAttestationSpec
Description : A rule joins an output's token to a policy without a string function (issue 124).
License     : Apache-2.0

The @attestation-token@ fixture package holds a rule in the subset the
wallet runs: a transaction of the attestation flow pays an output a token of
the attestation policy of the preprod registry of cardano-keri, whatever
the token's asset name. The rule reaches the policy from the output's asset
class by @cardano:hasPolicy@ and names it by its bytes; the subset has no
function that takes a policy out of an asset class's IRI.

The controls are a token of the same name under another policy and a
transaction with no token; the specification also mutates the rule three
ways and requires the examples to notice. Provenance:
@test\/fixtures\/rule-set-packages\/ATTESTATION-PROVENANCE.md@.
-}
module Cardano.Tx.RuleSetAttestationSpec (spec) where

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
rule = "rules/pays-an-attestation-token.shacl.ttl"

policyLine :: Text
policyLine =
    "?policy cardano:bytesHex \"ed40fe60b4437667784f3b56dd0681eb47595418c13b6dd9b659d3e6\" ."

-- | The outcomes of the package with its rule text changed.
outcomesWith :: (Text -> Text) -> IO [ExampleOutcome]
outcomesWith change =
    withPackageCopy "attestation-token" $ \root -> do
        original <- TextEncoding.decodeUtf8 <$> BS.readFile (root <> "/" <> rule)
        let changed = change original
        -- a mutation that changes nothing would test nothing
        changed `shouldNotBe` original
        BS.writeFile (root <> "/" <> rule) (TextEncoding.encodeUtf8 changed)
        loadRuleSetPackage Nothing root >>= \case
            Left refusal -> fail (Text.unpack (renderPackageRefusal refusal))
            Right package -> pure (checkPackageExamples package)

-- | The outcomes of the package as it is committed.
intactOutcomes :: IO [ExampleOutcome]
intactOutcomes =
    withPackageCopy "attestation-token" $
        loadRuleSetPackage Nothing >=> \case
            Left refusal -> fail (Text.unpack (renderPackageRefusal refusal))
            Right package -> pure (checkPackageExamples package)

spec :: Spec
spec = describe "attestation-token-rule" $ do
    it "the token is found whatever its name, and the controls are reported" $
        withPackageCopy "attestation-token" $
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
                    [o | o <- outcomes, outcomeExpected o == ExpectSilent]
                        `shouldSatisfy` ((== 3) . length)

    describe "a rule that does not read the policy of the asset class is noticed by the examples" $ do
        it "one that does not ask which policy" $ do
            -- the control: the rule as committed holds its examples
            intactOutcomes >>= (`shouldSatisfy` examplesHold)
            outcomes <- outcomesWith (Text.replace policyLine "")
            outcomes `shouldSatisfy` (not . examplesHold)
        it "one that names another policy" $ do
            -- the control: the rule as committed holds its examples
            intactOutcomes >>= (`shouldSatisfy` examplesHold)
            outcomes <-
                outcomesWith $
                    Text.replace
                        "ed40fe60b4437667784f3b56dd0681eb47595418c13b6dd9b659d3e6"
                        "0c16c12ce8ca60872cadd545d1282f07dc93b5d22a134e4425355734"
            outcomes `shouldSatisfy` (not . examplesHold)
        it "one that asks for a name as well" $ do
            -- the control: the rule as committed holds its examples
            intactOutcomes >>= (`shouldSatisfy` examplesHold)
            outcomes <-
                outcomesWith $
                    Text.replace
                        policyLine
                        ( policyLine
                            <> "\n                    ?class cardano:hasAssetName ?name ."
                            <> "\n                    ?name cardano:bytesHex \"\" ."
                        )
            outcomes `shouldSatisfy` (not . examplesHold)
