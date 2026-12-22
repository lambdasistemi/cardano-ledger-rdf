{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.Tx.RuleSetConfiguredAmountSpec
Description : A rule reads a value in the datum of a reference input (issue 159).
License     : Apache-2.0

The @configured-amount@ fixture package holds a rule that a transaction pays
the amount its configuration fixes. The configuration is an output the
transaction reads as a reference input: its inline datum is a constructor whose
field 0 is the amount in lovelace. The rule reads that field and compares it,
by equality, with the lovelace of an output of the transaction.

The examples are five transactions over one configuration. The honest ones pay
the configured amount, alone and among other outputs. The controls differ from
the honest one by one fault each, and the specification shows it on the files
themselves: the amount of the output is one lovelace more, or one lovelace
less, or the transaction spends the configuration instead of reading it.

The rule is judged through the path a rule set package takes: loaded, and its
examples checked on the graph the emitter writes for each transaction with the
producer's output resolved for the reference input. Provenance:
@test\/fixtures\/rule-set-packages\/CONFIGURED-AMOUNT-PROVENANCE.md@.
-}
module Cardano.Tx.RuleSetConfiguredAmountSpec (spec) where

import Control.Monad (forM_, (>=>))
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Base16 qualified as Base16
import Data.ByteString.Char8 qualified as BS8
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
package = "configured-amount"

rule :: FilePath
rule = "rules/amount-configured.shacl.ttl"

honest, honestAmongOutputs, oneMore, oneLess, spendsIt :: FilePath
honest = "examples/pays-the-configured-amount.hex"
honestAmongOutputs = "examples/pays-the-configured-amount-among-outputs.hex"
oneMore = "examples/pays-one-lovelace-more.hex"
oneLess = "examples/pays-one-lovelace-less.hex"
spendsIt = "examples/spends-the-configuration.hex"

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

-- | The bytes of the transaction a file holds in hex.
readExample :: FilePath -> IO ByteString
readExample path =
    withPackageCopy package $ \root ->
        BS.readFile (root <> "/" <> path)
            >>= either fail pure . Base16.decode . BS8.strip

-- | The positions at which two equally long strings differ.
differences :: ByteString -> ByteString -> [Int]
differences a b = [i | (i, (x, y)) <- zip [0 ..] (BS.zip a b), x /= y]

spec :: Spec
spec = describe "configured-amount-rule" $ do
    it "a transaction that pays the configured amount passes, and each control is reported" $ do
        outcomes <- intactOutcomes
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
        sort [outcomeExample o | o <- outcomes, outcomeExpected o == ExpectFires]
            `shouldBe` sort [oneMore, oneLess, spendsIt]
        sort [outcomeExample o | o <- outcomes, outcomeExpected o == ExpectSilent]
            `shouldBe` sort [honest, honestAmongOutputs]

    describe "each control has one fault" $ do
        it "one lovelace more, or one lovelace less: one byte of the transaction, in the amount" $ do
            honestFile <- readExample honest
            more <- readExample oneMore
            less <- readExample oneLess
            BS.length more `shouldBe` BS.length honestFile
            BS.length less `shouldBe` BS.length honestFile
            length (differences honestFile more) `shouldBe` 1
            length (differences honestFile less) `shouldBe` 1
            differences honestFile more `shouldBe` differences honestFile less
        it "spending the configuration instead of reading it leaves the output as it was" $ do
            honestFile <- readExample honest
            spends <- readExample spendsIt
            spends `shouldNotBe` honestFile

    describe "a rule that does not read the configuration is noticed by the examples" $ do
        it "the committed rule holds its examples (the control of the rows below)" $
            intactOutcomes >>= (`shouldSatisfy` examplesHold)
        it "one that does not compare the amount with an output: silent on both amount controls" $ do
            outcomes <-
                outcomesWith (Text.replace "                    ?output cardano:lovelace ?amount .\n" "")
            wrongOn outcomes `shouldBe` sort [oneLess, oneMore]
        it "one that reads a spent input instead of a reference input: reports the honest ones, silent on the one that spends the configuration" $ do
            outcomes <-
                outcomesWith (Text.replace "cardano:hasReferenceInput" "cardano:hasInput")
            wrongOn outcomes `shouldBe` sort [honest, honestAmongOutputs, spendsIt]
        it "one that reads another field of the datum than the amount: reports every transaction" $ do
            outcomes <-
                outcomesWith (Text.replace "cardano:fieldIndex 0" "cardano:fieldIndex 1")
            wrongOn outcomes `shouldBe` sort [honest, honestAmongOutputs]
