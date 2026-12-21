{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.Tx.RuleSetAssetsSpec
Description : A rule finds a token among the several assets of an output with one triple pattern (issue 125).
License     : Apache-2.0

The @attestation-among-assets@ fixture package holds a rule in the subset
the wallet runs: a transaction of the attestation flow pays some output a
token of the attestation policy of the preprod registry of cardano-keri,
among the other assets of a registry creation. The rule goes from the
output to the asset entry with @cardano:hasAsset@; the subset has no
property path to walk the list behind @cardano:hasAssetValue@.

The controls are a transaction whose outputs hold no such token and one
whose token is of the same name under another policy. The specification
also mutates the rule two ways and requires the examples to notice: a rule
that does not ask which policy, and a rule that reads only the first entry
of the output's list, which is the rule the list allows and which does not
find a token that is not first. Provenance:
@test\/fixtures\/rule-set-packages\/ASSETS-PROVENANCE.md@.
-}
module Cardano.Tx.RuleSetAssetsSpec (spec) where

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

package :: String
package = "attestation-among-assets"

rule :: FilePath
rule = "rules/holds-an-attestation-token.shacl.ttl"

policyLine :: Text
policyLine =
    "?policy cardano:bytesHex \"ed40fe60b4437667784f3b56dd0681eb47595418c13b6dd9b659d3e6\" ."

-- | The outcomes of the package with its rule text changed.
outcomesWith :: (Text -> Text) -> IO [ExampleOutcome]
outcomesWith change =
    withPackageCopy package $ \root -> do
        original <- TextEncoding.decodeUtf8 <$> BS.readFile (root <> "/" <> rule)
        let changed = change original
        -- a mutation that changes nothing would test nothing
        changed `shouldNotBe` original
        BS.writeFile (root <> "/" <> rule) (TextEncoding.encodeUtf8 changed)
        loadRuleSetPackage Nothing root >>= \case
            Left refusal -> fail (Text.unpack (renderPackageRefusal refusal))
            Right loaded -> pure (checkPackageExamples loaded)

-- | The outcomes of the package as it is committed.
intactOutcomes :: IO [ExampleOutcome]
intactOutcomes =
    withPackageCopy package $
        loadRuleSetPackage Nothing >=> \case
            Left refusal -> fail (Text.unpack (renderPackageRefusal refusal))
            Right loaded -> pure (checkPackageExamples loaded)

spec :: Spec
spec = describe "attestation-among-assets-rule" $ do
    it "the token is found among several assets, and the controls are reported" $ do
        outcomes <- intactOutcomes
        length outcomes `shouldBe` 4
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
            `shouldSatisfy` ((== 2) . length)

    describe "a rule that does not find the token among the assets is noticed by the examples" $ do
        it "one that does not ask which policy" $ do
            -- the control: the rule as committed holds its examples
            intactOutcomes >>= (`shouldSatisfy` examplesHold)
            outcomes <- outcomesWith (Text.replace policyLine "")
            outcomes `shouldSatisfy` (not . examplesHold)
        it "one that reads only the first entry of the output's list" $ do
            -- the control: the rule as committed holds its examples
            intactOutcomes >>= (`shouldSatisfy` examplesHold)
            outcomes <-
                outcomesWith $
                    Text.replace
                        "?output cardano:hasAsset ?entry ."
                        ( "?output cardano:hasAssetValue ?assets ."
                            <> "\n                    ?assets <http://www.w3.org/1999/02/22-rdf-syntax-ns#first> ?entry ."
                        )
            outcomes `shouldSatisfy` (not . examplesHold)
