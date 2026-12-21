{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.Tx.RuleSetStakeReferenceSpec
Description : A rule tells an output with a pointer stake reference from one with none (issue 126).
License     : Apache-2.0

The @stake-reference@ fixture package holds the rule a payment rule of
cardano-keri needs: an output at the state script of the preprod registry
has no stake reference. The rule names the script by its payment credential,
not by the whole address, and reports an output whose address has a stake
credential or a stake pointer. The examples pay that script with no stake
reference (the rule is silent), with a pointer, with two pointers, with each
kind of stake credential (it reports) and pay a pointer address of another
script (silent).

The control is the same rule written today, which asks only for the absence
of @cardano:hasStakeCredential@. The specification runs it over the same
examples and requires it to be wrong exactly on the pointer ones. Provenance:
@test\/fixtures\/rule-set-packages\/STAKE-REFERENCE-PROVENANCE.md@.
-}
module Cardano.Tx.RuleSetStakeReferenceSpec (spec) where

import Control.Monad (forM_, (>=>))
import Data.ByteString qualified as BS
import Data.List (sort)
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
package = "stake-reference"

rule :: FilePath
rule = "rules/no-stake-reference.shacl.ttl"

{- | The rule over some of the edges of a stake reference, one constraint for
each edge, the shape of the committed rule.
-}
ruleOver :: [Text] -> Text
ruleOver edges =
    Text.unlines
        [ "@prefix sh:  <http://www.w3.org/ns/shacl#> ."
        , "@prefix ref: <https://example.test/rules/stake-reference#> ."
        , ""
        , "ref:none"
        , "    a sh:NodeShape ;"
        , "    sh:targetSubjectsOf <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#hasOutput> ;"
        , "    sh:severity sh:Violation ;"
        , Text.intercalate " ;\n" (map constraint edges) <> " ."
        ]
  where
    constraint edge =
        Text.unlines
            [ "    sh:sparql ["
            , "        sh:message \"Output {?output} of {$this} has a stake reference.\" ;"
            , "        sh:select \"\"\""
            , "            PREFIX cardano: <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#>"
            , "            SELECT $this ?output WHERE {"
            , "                $this cardano:hasOutput ?output ."
            , "                ?output cardano:atAddress ?address ."
            , "                ?address cardano:hasPaymentCredential ?credential ."
            , "                ?credential cardano:hasIdentifier ?identifier ."
            , "                " <> scriptLine
            , "                " <> kindLine
            , "                ?address cardano:" <> edge <> " ?reference ."
            , "            }"
            , "        \"\"\" ;"
            , "    ]"
            ]

{- | The payment credential is a script: a key with the same 28 bytes is another
credential, and the graph tells them apart by the leaf type of the identifier.
-}
kindLine :: Text
kindLine = "?identifier cardano:leafType \"PaymentScript\" ."

scriptLine :: Text
scriptLine =
    "?identifier cardano:bytesHex \"f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a\" ."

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

-- | The example files the rule is wrong about.
wrongOn :: [ExampleOutcome] -> [FilePath]
wrongOn outcomes = sort [outcomeExample o | o <- outcomes, not (examplesHold [o])]

pointerExamples :: [FilePath]
pointerExamples =
    sort
        [ "examples/pointer-stake-reference.hex"
        , "examples/another-pointer.hex"
        , "examples/pointer-among-outputs.hex"
        ]

spec :: Spec
spec = describe "stake-reference-rule" $ do
    it "an output at the script with a pointer or a stake credential is reported, one with none is not, and neither is a pointer at another script" $ do
        outcomes <- intactOutcomes
        length outcomes `shouldBe` 9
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
            `shouldSatisfy` ((== 4) . length)
        -- the pointer is among what is reported, more than once
        [outcomeExample o | o <- outcomes, outcomeExpected o == ExpectFires]
            `shouldSatisfy` (\fires -> all (`elem` fires) pointerExamples)

    describe "the same rule written today" $ do
        it "the rule written by the specification for both edges is the committed rule: it holds the examples" $ do
            outcomes <- outcomesWith (const (ruleOver ["hasStakeCredential", "hasStakePointer"]))
            outcomes `shouldSatisfy` examplesHold
        it "asks only for the absence of hasStakeCredential, and passes the outputs with a pointer: it is wrong on exactly those examples" $ do
            -- the control: the rule as committed holds its examples
            intactOutcomes >>= (`shouldSatisfy` examplesHold)
            outcomes <- outcomesWith (const (ruleOver ["hasStakeCredential"]))
            wrongOn outcomes `shouldBe` pointerExamples
            -- it is silent where it should report
            [ outcomeObserved o
                | o <- outcomes
                , outcomeExample o `elem` pointerExamples
                ]
                `shouldBe` replicate (length pointerExamples) ObservedSilent

    describe "a rule that does not tell the references apart is noticed by the examples" $ do
        it "one that looks at the pointer only" $ do
            intactOutcomes >>= (`shouldSatisfy` examplesHold)
            outcomes <-
                outcomesWith (const (ruleOver ["hasStakePointer"]))
            wrongOn outcomes
                `shouldBe` sort
                    [ "examples/key-stake-credential.hex"
                    , "examples/script-stake-credential.hex"
                    ]
        it "one that does not ask which script" $ do
            intactOutcomes >>= (`shouldSatisfy` examplesHold)
            outcomes <- outcomesWith (Text.replace scriptLine "")
            wrongOn outcomes `shouldBe` ["examples/pointer-at-another-script.hex"]
        it "one that does not ask for a script credential: a key with the bytes of the script and a stake reference is reported" $ do
            intactOutcomes >>= (`shouldSatisfy` examplesHold)
            outcomes <- outcomesWith (Text.replace kindLine "")
            wrongOn outcomes
                `shouldBe` sort
                    [ "examples/key-with-the-script-bytes-and-a-stake-credential.hex"
                    , "examples/key-with-the-script-bytes-and-a-pointer.hex"
                    ]
