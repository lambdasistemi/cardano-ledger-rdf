{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.Tx.RuleSetRefundAddressSpec
Description : A rule compares a datum's bytes with the bytes of an output's address (issue 155).
License     : Apache-2.0

The @refund-address@ fixture package holds a rule that a cancellation pays
the refund address its order names. The datum of the order holds that address
as a byte string, the bytes the ledger serialises, and the rule compares the
@cardano:bytesHex@ of that field with the @cardano:addressBytesHex@ of the
address of an output by equality: the rule subset has no string function to
assemble an address from its credential and its header.

The examples are four cancellations of one order. The honest ones pay the
refund address, alone and among other outputs. The two controls differ from
the honest cancellation by one fault each, and the specification shows it on
the transaction files themselves: the address of the output differs in its
stake part only, or in the network of its header only, and every other byte
of the file is the same.

The rule is judged through the path a rule set package takes: loaded, and its
examples checked on the graph the emitter writes for each transaction with
the producer's output as a resolved input. Provenance:
@test\/fixtures\/rule-set-packages\/REFUND-ADDRESS-PROVENANCE.md@.
-}
module Cardano.Tx.RuleSetRefundAddressSpec (spec) where

import Control.Monad (forM_, (>=>))
import Data.Bits (xor)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Base16 qualified as Base16
import Data.ByteString.Char8 qualified as BS8
import Data.Foldable (toList)
import Data.List (sort)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Lens.Micro ((^.))
import Test.Hspec (Spec, describe, it, shouldBe, shouldNotBe, shouldSatisfy)

import Cardano.Ledger.Address (Addr, serialiseAddr)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (addrTxOutL)
import Cardano.Tx.Decode (ConwayTx, decodeConwayTxInput)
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
package = "refund-address"

rule :: FilePath
rule = "rules/refund-paid.shacl.ttl"

honest, honestAmongOutputs, anotherStake, otherNetwork :: FilePath
honest = "examples/cancel-pays-the-refund-address.hex"
honestAmongOutputs = "examples/cancel-pays-the-refund-address-among-outputs.hex"
anotherStake = "examples/cancel-pays-another-stake-key.hex"
otherNetwork = "examples/cancel-pays-the-other-network.hex"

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

-- | The hex a transaction file holds, and the transaction the ledger reads from it.
readExample :: FilePath -> IO (ByteString, ConwayTx)
readExample path =
    withPackageCopy package $ \root -> do
        bytes <- BS.readFile (root <> "/" <> path)
        tx <- either (fail . show) pure (decodeConwayTxInput bytes)
        pure (BS8.strip bytes, tx)

-- | The address of the first output of a transaction.
paidAddress :: ConwayTx -> Addr
paidAddress tx = case toList (tx ^. bodyTxL . outputsTxBodyL) of
    out : _ -> out ^. addrTxOutL
    [] -> error "a cancellation with no output"

hexOfBytes :: ByteString -> ByteString
hexOfBytes = Base16.encode

-- | How many times a hex string occurs in a file.
occurrences :: ByteString -> ByteString -> Int
occurrences needle = go
  where
    go hay = case BS.breakSubstring needle hay of
        (_, rest) | BS.null rest -> 0
        (_, rest) -> 1 + go (BS.drop (BS.length needle) rest)

spec :: Spec
spec = describe "refund-address-rule" $ do
    it "a cancellation that pays the refund address passes, and each control is reported" $ do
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
        sort [outcomeExample o | o <- outcomes, outcomeExpected o == ExpectFires]
            `shouldBe` sort [anotherStake, otherNetwork]
        sort [outcomeExample o | o <- outcomes, outcomeExpected o == ExpectSilent]
            `shouldBe` sort [honest, honestAmongOutputs]

    describe "each control has one fault" $ do
        it "the stake control pays the refund address with another stake key: its file is the honest file with those bytes of the address changed" $ do
            (honestFile, honestTx) <- readExample honest
            (controlFile, controlTx) <- readExample anotherStake
            let honestBytes = serialiseAddr (paidAddress honestTx)
                controlBytes = serialiseAddr (paidAddress controlTx)
            BS.length controlBytes `shouldBe` BS.length honestBytes
            -- the header and the payment credential are the honest address's
            BS.take 29 controlBytes `shouldBe` BS.take 29 honestBytes
            -- the stake part is not
            BS.drop 29 controlBytes `shouldNotBe` BS.drop 29 honestBytes
            -- and the file holds the address once, and nothing else differs
            occurrences (hexOfBytes controlBytes) controlFile `shouldBe` 1
            occurrences (hexOfBytes honestBytes) honestFile `shouldBe` 1
            exchanged (hexOfBytes controlBytes) (hexOfBytes honestBytes) controlFile
                `shouldBe` honestFile
        it "the network control pays the refund address on the other network: only the network bits of the header differ" $ do
            (honestFile, honestTx) <- readExample honest
            (controlFile, controlTx) <- readExample otherNetwork
            let honestBytes = serialiseAddr (paidAddress honestTx)
                controlBytes = serialiseAddr (paidAddress controlTx)
            BS.length controlBytes `shouldBe` BS.length honestBytes
            BS.zipWith xor controlBytes honestBytes
                `shouldBe` (1 : replicate (BS.length honestBytes - 1) 0)
            occurrences (hexOfBytes controlBytes) controlFile `shouldBe` 1
            exchanged (hexOfBytes controlBytes) (hexOfBytes honestBytes) controlFile
                `shouldBe` honestFile
        it "the honest cancellation among other outputs pays the same address" $ do
            (_, honestTx) <- readExample honest
            (_, amongTx) <- readExample honestAmongOutputs
            let paid =
                    [out ^. addrTxOutL | out <- toList (amongTx ^. bodyTxL . outputsTxBodyL)]
            length paid `shouldBe` 3
            paidAddress honestTx `shouldSatisfy` (`elem` paid)
            paidAddress amongTx `shouldNotBe` paidAddress honestTx

    describe "a rule that does not compare the whole address is noticed by the examples" $ do
        it "the committed rule holds its examples (the control of the rows below)" $
            intactOutcomes >>= (`shouldSatisfy` examplesHold)
        it "one that does not ask that the address of an output has the bytes: silent on both controls" $ do
            outcomes <-
                outcomesWith
                    (Text.replace "                    ?paid cardano:addressBytesHex ?hex .\n" "")
            wrongOn outcomes `shouldBe` sort [anotherStake, otherNetwork]
        it "one that compares the bytes of the datum with the bech32 of the address: reports every cancellation" $ do
            outcomes <-
                outcomesWith (Text.replace "?paid cardano:addressBytesHex ?hex" "?paid cardano:bech32 ?hex")
            wrongOn outcomes `shouldBe` sort [honest, honestAmongOutputs]
        it "one that reads another field of the datum than the refund address: reports every cancellation" $ do
            outcomes <-
                outcomesWith (Text.replace "cardano:fieldIndex 0" "cardano:fieldIndex 1")
            wrongOn outcomes `shouldBe` sort [honest, honestAmongOutputs]
  where
    exchanged = replaceAll
    replaceAll from to bytes = case BS.breakSubstring from bytes of
        (before, rest)
            | BS.null rest -> bytes
            | otherwise -> before <> to <> replaceAll from to (BS.drop (BS.length from) rest)
