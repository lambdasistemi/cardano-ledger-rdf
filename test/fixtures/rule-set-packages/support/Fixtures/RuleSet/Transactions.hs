{-# LANGUAGE NumericUnderscores #-}

{- |
Module      : Fixtures.RuleSet.Transactions
Description : The example transactions of the rule set fixture packages.
License     : Apache-2.0

Every transaction file under @test\/fixtures\/rule-set-packages\/packages@
is built here and written with 'writeExampleFiles'. 'exampleFiles' lists
them with the package they belong to, so a spec can show that the
committed bytes are exactly what these builders produce.

The three encodings the loader accepts are all used: raw CBOR, CBOR hex
and a text envelope.
-}
module Fixtures.RuleSet.Transactions (
    ExampleFile (..),
    Encoding (..),
    exampleFiles,
    caseStudyFiles,
    caseStudyRoot,
    caseStudyPackage,
    encodeExample,
    orderScriptHashHex,
    byronProducer,
    unresolvedCollateral,
    byronPayer,
    byronSpender,
    byronCollateralSpender,
    byronReferencer,
    twoRulesViolated,
    networkComplianceHashHex,
    sundaeOrderScriptHashHex,
    refundAddress,
    refundAddressWithAnotherStake,
    refundAddressOnAnotherNetwork,
    refundOrder,
    cancelPaying,
    configurationAmount,
    configurationOutput,
    configuredAmountFiles,
) where

import Data.Aeson ((.=))
import Data.Aeson qualified as Aeson
import Data.Bits (complement, shiftR, xor, (.&.))
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Base16 qualified as Base16
import Data.ByteString.Char8 qualified as BS8
import Data.ByteString.Lazy qualified as LBS
import Data.ByteString.Short (toShort)
import Data.Function ((&))
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Word (Word16, Word32)
import Lens.Micro ((.~))

import Cardano.Crypto.Hash (hashFromStringAsHex)
import Cardano.Ledger.Address (Addr (..), decodeAddrEither, serialiseAddr)
import Cardano.Ledger.Api.Tx (txIdTx)
import Cardano.Ledger.Api.Tx.Out (TxOut, datumTxOutL, mkBasicTxOut)
import Cardano.Ledger.BaseTypes (Network (Mainnet, Testnet), TxIx (..))
import Cardano.Ledger.Binary (natVersion, serialize')
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Credential (
    Credential (KeyHashObj, ScriptHashObj),
    StakeReference (StakeRefBase, StakeRefNull),
 )
import Cardano.Ledger.Hashes (ScriptHash (..), unsafeMakeSafeHash)
import Cardano.Ledger.Keys (KeyHash (..), KeyRole (Payment))
import Cardano.Ledger.Mary.Value (
    AssetName (..),
    MaryValue (..),
    MultiAsset (..),
    PolicyID (..),
 )
import Cardano.Ledger.Plutus.Data (mkInlineDatum)
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import PlutusCore.Data qualified as PLC

import PlutusTx.Builtins.Internal (BuiltinData (..))
import PlutusTx.IsData.Class (ToData (..))

import Cardano.Tx.Build (collateral, mint, output, reference, spend, spendScript)
import Cardano.Tx.Decode (ConwayTx)

import Cardano.Tx.Graph.Emit.AddressBytesFixtures (Shape (..), addressOf)
import Cardano.Tx.Graph.Emit.StakePointerFixtures (
    addressAt,
    checkpointScript,
    keyAddressWithStateBytes,
    keyStake,
    outputAt,
    pointerA,
    pointerB,
    pointerC,
    scriptStake,
    stateScript,
 )
import Fixtures.RuleSet.Support (packagesRoot)
import Fixtures.TxGraph.Helpers (TxBuilder (..), mkTx, stubTxIn)

-- | How a transaction file is written.
data Encoding = RawCbor | CborHex | Envelope
    deriving stock (Eq, Show)

-- | One transaction file of a fixture package.
data ExampleFile = ExampleFile
    { exampleFilePackage :: FilePath
    -- ^ the package directory under the root
    , exampleFilePath :: FilePath
    -- ^ the path inside the package
    , exampleFileRoot :: FilePath
    -- ^ the directory holding the package directory: the fixture packages,
    -- or the case study folder
    , exampleFileEncoding :: Encoding
    , exampleFileTx :: ConwayTx
    }

-- | The bytes of a transaction file.
encodeExample :: Encoding -> ConwayTx -> ByteString
encodeExample encoding tx = case encoding of
    RawCbor -> cbor
    CborHex -> hex <> "\n"
    Envelope ->
        (<> "\n") . LBS.toStrict . Aeson.encode $
            Aeson.object
                [ "type" .= ("Tx ConwayEra" :: String)
                , "description" .= ("" :: String)
                , "cborHex" .= BS8.unpack hex
                ]
  where
    cbor = serialize' (natVersion @11) tx
    hex = Base16.encode cbor

-- | The script hash of the order script, in hex.
orderScriptHashHex :: String
orderScriptHashHex = concat (replicate 28 "07")

orderScript :: ScriptHash
orderScript =
    ScriptHash (fromJust (hashFromStringAsHex (concat (replicate 28 "07"))))

keyAddr :: Int -> Addr
keyAddr n =
    Addr Testnet (KeyHashObj keyHash) StakeRefNull
  where
    keyHash :: KeyHash Payment
    keyHash =
        KeyHash
            ( fromJust
                ( hashFromStringAsHex
                    (replicate 54 '0' ++ twoHex n)
                )
            )
    twoHex k = [digit (k `div` 16), digit (k `mod` 16)]
    digit k = "0123456789abcdef" !! k

scriptAddr :: Addr
scriptAddr = Addr Testnet (ScriptHashObj orderScript) StakeRefNull

pay :: Int -> Integer -> TxOut ConwayEra
pay n lovelace =
    mkBasicTxOut (keyAddr n) (MaryValue (Coin lovelace) (MultiAsset mempty))

payOrder :: Integer -> Integer -> TxOut ConwayEra
payOrder lovelace amount =
    mkBasicTxOut
        scriptAddr
        (MaryValue (Coin lovelace) (MultiAsset mempty))
        & datumTxOutL .~ mkInlineDatum (PLC.Constr 0 [PLC.I amount])

payScript :: Integer -> TxOut ConwayEra
payScript lovelace =
    mkBasicTxOut
        scriptAddr
        (MaryValue (Coin lovelace) (MultiAsset mempty))

-- | A transaction spending the given inputs and paying the outputs.
transaction :: [TxIn] -> [TxOut ConwayEra] -> ConwayTx
transaction inputs outputs = mkTx . TxBuilder $ do
    mapM_ spend inputs
    mapM_ output outputs

-- | The first output of a producer, as an input.
firstOutputOf :: ConwayTx -> TxIn
firstOutputOf producer = TxIn (txIdTx producer) (TxIx 0)

-- | A producer whose first output holds the given lovelace.
producerOf :: Int -> Integer -> ConwayTx
producerOf tag lovelace =
    transaction [stubTxIn tag] [pay 9 lovelace]

-- | An output of a producer, as an input.
outputOf :: ConwayTx -> Word16 -> TxIn
outputOf producer = TxIn (txIdTx producer) . TxIx

{- | A producer of that many large outputs at an ordinary key, for the inputs
of examples whose rule does not read what they spend.
-}
fundingOf :: Int -> Int -> ConwayTx
fundingOf tag outputs =
    transaction [stubTxIn tag] (replicate outputs (pay 9 1_000_000_000))

-- | Every transaction file of every fixture package.
exampleFiles :: [ExampleFile]
exampleFiles =
    minimalFiles
        <> paymentsFiles
        <> walletFiles
        <> repaymentFiles
        <> advanceFiles
        <> attestationFiles
        <> attestationAmongAssetsFiles
        <> stakeReferenceFiles
        <> refundAddressFiles
        <> configuredAmountFiles
        <> formatFiles

minimalFiles :: [ExampleFile]
minimalFiles =
    [ file "minimal" "examples/small-payment.hex" CborHex $
        transaction [stubTxIn 1] [pay 1 5_000_000]
    , file "minimal" "examples/large-payment.hex" CborHex $
        transaction [stubTxIn 2] [pay 1 50_000_000]
    ]

{- | The examples of the packages that state what format 1 accepts. They
carry the transactions of the @minimal@ and @payments@ examples.
-}
formatFiles :: [ExampleFile]
formatFiles =
    concatMap
        smallAndLarge
        [ "unreferenced-identifier"
        , "typed-datums-without-blueprint"
        , "nesting-at-limit"
        , "summed-outputs"
        , "format-with-a-decimal-point"
        , "declared-prefixes"
        , "blueprint-with-null-members"
        , "shared-this-under-not-exists"
        ]
        <> concatMap joinsOverlay ["overlay-entity", "overlay-leaf-types"]
  where
    joinsOverlay package =
        [ file package "examples/to-order.hex" CborHex $
            transaction
                [stubTxIn 5]
                [payScript 30_000_000, pay 1 30_000_000]
        , file package "examples/to-key.hex" CborHex $
            transaction
                [stubTxIn 6]
                [pay 1 30_000_000, pay 2 30_000_000]
        ]
    smallAndLarge package =
        [ file package "examples/small-payment.hex" CborHex $
            transaction [stubTxIn 1] [pay 1 5_000_000]
        , file package "examples/large-payment.hex" CborHex $
            transaction [stubTxIn 2] [pay 1 50_000_000]
        ]

paymentsFiles :: [ExampleFile]
paymentsFiles =
    [ -- the producers of the inputs the other rules' examples spend
      file "payments" "examples/payment-minimum/funding.hex" CborHex paymentFunding
    , file "payments" "examples/frozen-destination/funding.hex" CborHex destinationFunding
    , file "payments" "examples/order-amount/funding.hex" CborHex orderFunding
    , -- payment-minimum: violating
      file "payments" "examples/payment-minimum/one-small.hex" CborHex $
        transaction [outputOf paymentFunding 0] [pay 1 5_000_000, pay 2 50_000_000]
    , file "payments" "examples/payment-minimum/two-small.cbor" RawCbor $
        transaction [outputOf paymentFunding 1] [pay 1 1_000_000, pay 2 2_000_000]
    , -- payment-minimum: satisfying
      file "payments" "examples/payment-minimum/two-large.json" Envelope $
        transaction [outputOf paymentFunding 2] [pay 1 20_000_000, pay 2 30_000_000]
    , file "payments" "examples/payment-minimum/one-large.hex" CborHex $
        transaction [outputOf paymentFunding 3] [pay 1 100_000_000]
    , -- frozen-destination: violating
      file "payments" "examples/frozen-destination/to-order.hex" CborHex $
        transaction [outputOf destinationFunding 0] [payScript 30_000_000, pay 1 30_000_000]
    , -- frozen-destination: satisfying
      file "payments" "examples/frozen-destination/to-key.hex" CborHex $
        transaction [outputOf destinationFunding 1] [pay 1 30_000_000, pay 2 30_000_000]
    , -- spent-input-minimum: producers
      file "payments" "examples/spent-input-minimum/producer-small.hex" CborHex smallProducer
    , file "payments" "examples/spent-input-minimum/producer-large.hex" CborHex largeProducer
    , -- spent-input-minimum: violating
      file "payments" "examples/spent-input-minimum/spends-small.hex" CborHex $
        transaction [firstOutputOf smallProducer] [pay 1 1_000_000]
    , file "payments" "examples/spent-input-minimum/spends-both.hex" CborHex $
        transaction
            [firstOutputOf smallProducer, firstOutputOf largeProducer]
            [pay 1 1_000_000]
    , -- spent-input-minimum: satisfying
      file "payments" "examples/spent-input-minimum/spends-large.hex" CborHex $
        transaction [firstOutputOf largeProducer] [pay 1 1_000_000]
    , -- order-amount: violating
      file "payments" "examples/order-amount/small-order.hex" CborHex $
        transaction [outputOf orderFunding 0] [payOrder 5_000_000 10]
    , -- order-amount: satisfying
      file "payments" "examples/order-amount/large-order.hex" CborHex $
        transaction [outputOf orderFunding 1] [payOrder 5_000_000 500]
    ]
  where
    paymentFunding = fundingOf 13 4
    destinationFunding = fundingOf 14 2
    orderFunding = fundingOf 15 2
    smallProducer = producerOf 11 2_000_000
    largeProducer = producerOf 12 50_000_000

walletFiles :: [ExampleFile]
walletFiles =
    [ file "wallet" "examples/payment-minimum/small.hex" CborHex $
        transaction [stubTxIn 1] [pay 1 5_000_000]
    , file "wallet" "examples/payment-minimum/large.hex" CborHex $
        transaction [stubTxIn 2] [pay 1 50_000_000]
    ]

file :: FilePath -> FilePath -> Encoding -> ConwayTx -> ExampleFile
file package path = ExampleFile package path packagesRoot

{- | An address of the Byron era, built from its CBOR: the tagged payload
(root, no attributes, type zero) and the CRC-32 of that payload.
-}
byronAddr :: Addr
byronAddr = either error id (decodeAddrEither bytes)
  where
    payload =
        BS.pack [0x83, 0x58, 0x1c]
            <> BS.replicate 28 0x42
            <> BS.pack [0xa0, 0x00]
    checksum = crc32 payload
    bytes =
        BS.pack [0x82, 0xd8, 0x18, 0x58, fromIntegral (BS.length payload)]
            <> payload
            <> BS.pack
                ( 0x1a
                    : [fromIntegral (checksum `shiftR` s) | s <- [24, 16, 8, 0]]
                )

-- | CRC-32 (IEEE) of a byte string.
crc32 :: ByteString -> Word32
crc32 = complement . BS.foldl' byte 0xffff_ffff
  where
    byte acc b = iterate bit (acc `xor` fromIntegral b) !! 8
    bit c
        | c .&. 1 == 1 = (c `shiftR` 1) `xor` 0xedb8_8320
        | otherwise = c `shiftR` 1

-- | A producer whose only output pays a Byron address.
byronProducer :: ConwayTx
byronProducer =
    transaction
        [stubTxIn 21]
        [ mkBasicTxOut
            byronAddr
            (MaryValue (Coin 2_000_000) (MultiAsset mempty))
        ]

-- | A transaction spending the output of 'byronProducer'.
byronSpender :: ConwayTx
byronSpender = transaction [firstOutputOf byronProducer] [pay 1 1_500_000]

-- | A transaction reading the output of 'byronProducer' as a reference input.
byronReferencer :: ConwayTx
byronReferencer =
    mkTx . TxBuilder $ do
        mapM_ spend [stubTxIn 23]
        mapM_ reference [firstOutputOf byronProducer]
        mapM_ output [pay 1 1_500_000]

-- | A transaction using the output of 'byronProducer' as collateral.
byronCollateralSpender :: ConwayTx
byronCollateralSpender =
    mkTx . TxBuilder $ do
        mapM_ spend [stubTxIn 22]
        mapM_ collateral [firstOutputOf byronProducer]
        mapM_ output [pay 1 1_500_000]

{- | A transaction paying a Byron address itself, spending an input that no
producer resolves.
-}
byronPayer :: ConwayTx
byronPayer =
    transaction
        [stubTxIn 24]
        [ mkBasicTxOut
            byronAddr
            (MaryValue (Coin 2_000_000) (MultiAsset mempty))
        ]

{- | A transaction spending an output of the @payments@ producer of the large
input, with a collateral input that no producer of the package resolves.
-}
unresolvedCollateral :: ConwayTx
unresolvedCollateral =
    mkTx . TxBuilder $ do
        mapM_ spend [firstOutputOf (producerOf 12 50_000_000)]
        mapM_ collateral [stubTxIn 30]
        mapM_ output [pay 1 1_500_000]

{- | A transaction on which two rules of the @payments@ package fire at
once: the order script is paid less than ten ada.
-}
twoRulesViolated :: ConwayTx
twoRulesViolated =
    transaction [stubTxIn 41] [payScript 5_000_000, pay 2 50_000_000]

-- ----------------------------------------------------------------
-- The Amaru treasury case study
-- ----------------------------------------------------------------

-- | The folder of the case study, and the package inside it.
caseStudyRoot, caseStudyPackage :: FilePath
caseStudyRoot = "docs/case-studies/2026-05-amaru-treasury"
caseStudyPackage = "rule-set"

-- | The script hash of the treasury's network_compliance scope.
networkComplianceHashHex :: String
networkComplianceHashHex =
    "32201dc1e82708364c6c42a53f89f675314bb9ad5da2734aa10baa0d"

-- | The script hash of the Sundae order contract.
sundaeOrderScriptHashHex :: String
sundaeOrderScriptHashHex =
    "fa6a58bbe2d0ff05534431c8e2f0ef2cbdc1602a8456e4b13c8f3077"

scriptHashFromHex :: String -> ScriptHash
scriptHashFromHex = ScriptHash . fromJust . hashFromStringAsHex

scriptAddress :: String -> Addr
scriptAddress hex =
    Addr Testnet (ScriptHashObj (scriptHashFromHex hex)) StakeRefNull

-- | A payment to an address with no datum.
payAt :: Addr -> Integer -> TxOut ConwayEra
payAt addr lovelace =
    mkBasicTxOut addr (MaryValue (Coin lovelace) (MultiAsset mempty))

{- | A Sundae order that sends its result to the given credential: the
datum of the contract's blueprint, with a fixed destination.
-}
sundaeOrder :: PLC.Data -> TxOut ConwayEra
sundaeOrder destination =
    payAt (scriptAddress sundaeOrderScriptHashHex) 20_000_000
        & datumTxOutL .~ mkInlineDatum datum
  where
    bytes = PLC.B . either error id . Base16.decode . BS8.pack
    datum =
        PLC.Constr
            0
            [ PLC.Constr 1 []
            , PLC.Constr 0 [bytes (replicate 56 '1')]
            , PLC.I 2_500_000
            , PLC.Constr 0 [PLC.Constr 0 [destination, PLC.Constr 1 []], PLC.Constr 0 []]
            , PLC.Constr
                1
                [ PLC.List [PLC.B BS.empty, PLC.B BS.empty, PLC.I 10_000_000]
                , PLC.List [PLC.B (BS.replicate 28 0x33), PLC.B (BS8.pack "TOKEN"), PLC.I 1]
                ]
            , PLC.Constr 0 []
            ]

-- | A script credential, as the blueprint's @Address@ holds it.
scriptCredential :: String -> PLC.Data
scriptCredential hex =
    PLC.Constr 1 [PLC.B (either error id (Base16.decode (BS8.pack hex)))]

-- | A verification key credential, as the blueprint's @Address@ holds it.
keyCredential :: String -> PLC.Data
keyCredential hex =
    PLC.Constr 0 [PLC.B (either error id (Base16.decode (BS8.pack hex)))]

-- | A transaction that spends the first output of a producer and pays an order.
orderFrom :: ConwayTx -> PLC.Data -> ConwayTx
orderFrom producer destination =
    transaction [firstOutputOf producer] [sundaeOrder destination, pay 1 3_000_000]

-- | A producer paying 50 ada to the treasury's network_compliance script.
treasuryProducer :: ConwayTx
treasuryProducer =
    transaction
        [stubTxIn 31]
        [payAt (scriptAddress networkComplianceHashHex) 50_000_000]

-- | A producer paying 50 ada to an ordinary key.
walletProducer :: ConwayTx
walletProducer = transaction [stubTxIn 32] [pay 3 50_000_000]

-- | Every transaction file of the case study package.
caseStudyFiles :: [ExampleFile]
caseStudyFiles =
    [ study "examples/self-swap/producer-treasury.hex" treasuryProducer
    , study "examples/self-swap/producer-wallet.hex" walletProducer
    , -- violating: the treasury spends, the order pays somewhere else
      study "examples/self-swap/treasury-order-to-key.hex" $
        orderFrom treasuryProducer (keyCredential (replicate 56 '5'))
    , study "examples/self-swap/treasury-order-to-other-script.hex" $
        orderFrom treasuryProducer (scriptCredential (replicate 56 'd'))
    , -- satisfying: back to the treasury, or not the treasury's order
      study "examples/self-swap/treasury-order-to-treasury.hex" $
        orderFrom treasuryProducer (scriptCredential networkComplianceHashHex)
    , study "examples/self-swap/third-party-order-to-key.hex" $
        orderFrom walletProducer (keyCredential (replicate 56 '5'))
    ]
  where
    study path = ExampleFile caseStudyPackage path caseStudyRoot CborHex

-- ----------------------------------------------------------------
-- The repayment rule
-- ----------------------------------------------------------------

-- | The input at a transaction id, in hex, and an output index.
inputAt :: String -> Integer -> TxIn
inputAt hex ix =
    TxIn
        (TxId (unsafeMakeSafeHash (fromJust (hashFromStringAsHex hex))))
        (TxIx (fromInteger ix))

{- | The inputs the convict transaction of cardano-keri spends. Its CBOR is
not in cardano-keri; these are the ids its Turtle fixture names.
-}
convictInputs :: [TxIn]
convictInputs =
    [ inputAt convictSpent 0
    , inputAt convictSpent 1
    , inputAt "bd29c133169d5146aceac8fdfe72e744ad9be0c8bcfcf2b9494e2a9b7e08b780" 0
    ]

convictSpent :: String
convictSpent =
    "753971c5730a87cf1845c35cf8df764bc16766ffa38bfafc85edcffde5a77c6c"

{- | A payment to a key address whose inline datum names the input it
repays: @Constr 3 [Constr 0 [transaction id, output index]]@.
-}
repaying :: String -> Integer -> TxOut ConwayEra
repaying hex ix =
    pay 1 2_000_000
        & datumTxOutL
            .~ mkInlineDatum
                ( PLC.Constr
                    3
                    [PLC.Constr 0 [PLC.B (either error id (Base16.decode (BS8.pack hex))), PLC.I ix]]
                )

repaymentFiles :: [ExampleFile]
repaymentFiles =
    [ file "repayment" "examples/repays-a-spent-input.hex" CborHex $
        transaction convictInputs [repaying convictSpent 1]
    , file "repayment" "examples/repays-the-last-input.hex" CborHex $
        transaction
            convictInputs
            [ repaying
                "bd29c133169d5146aceac8fdfe72e744ad9be0c8bcfcf2b9494e2a9b7e08b780"
                0
            ]
    , file "repayment" "examples/repays-an-input-it-does-not-spend.hex" CborHex $
        transaction
            convictInputs
            [ repaying
                "a543776ba5c37451da0fc347455dee2c94c6900b73bdafa32bf4a30694d90907"
                7
            ]
    , file "repayment" "examples/repays-another-index-of-a-spent-id.hex" CborHex $
        transaction convictInputs [repaying convictSpent 2]
    , file "repayment" "examples/repays-an-index-of-another-spent-id.hex" CborHex $
        transaction
            convictInputs
            [repaying "bd29c133169d5146aceac8fdfe72e744ad9be0c8bcfcf2b9494e2a9b7e08b780" 1]
    , file "repayment" "examples/repays-a-spent-index-of-an-unspent-id.hex" CborHex $
        transaction
            convictInputs
            [repaying "a543776ba5c37451da0fc347455dee2c94c6900b73bdafa32bf4a30694d90907" 0]
    , file "repayment" "examples/repays-nothing.hex" CborHex $
        transaction convictInputs [pay 1 2_000_000]
    ]

-- | Plutus data as the redeemer of the transaction DSL, unchanged.
newtype RawData = RawData PLC.Data

instance ToData RawData where
    toBuiltinData (RawData d) = BuiltinData d

{- | The script hash of the @checkpoint_register@ validator of the preprod
registry of cardano-keri (@deploy/preprod/m1-manifest.json@, field
@checkpoint.policyId@).
-}
registerScript :: ScriptHash
registerScript =
    ScriptHash
        ( fromJust
            ( hashFromStringAsHex
                "0c16c12ce8ca60872cadd545d1282f07dc93b5d22a134e4425355734"
            )
        )

-- | An output at the register script address.
registerOutput :: Integer -> TxOut ConwayEra
registerOutput lovelace =
    mkBasicTxOut
        (Addr Testnet (ScriptHashObj registerScript) StakeRefNull)
        (MaryValue (Coin lovelace) (MultiAsset mempty))

{- | The transaction that holds the checkpoint an advance spends: its
first output is at the register script address.
-}
registerProducer :: ConwayTx
registerProducer = transaction [stubTxIn 41] [registerOutput 25_000_000]

-- | The producer of the wallet input of every advance.
advanceWalletProducer :: ConwayTx
advanceWalletProducer = fundingOf 44 1

{- | An advance of the register: it spends the checkpoint with the given
spend redeemer, a wallet input, and pays the given outputs.
-}
advanceWith :: PLC.Data -> [TxOut ConwayEra] -> ConwayTx
advanceWith redeemer outputs = mkTx . TxBuilder $ do
    _ <- spendScript (firstOutputOf registerProducer) (RawData redeemer)
    _ <- spend (firstOutputOf advanceWalletProducer)
    mapM_ output outputs

{- | The @Advance { payee_output_index, bond, successor_index }@ spend
redeemer of the register.
-}
advanceRedeemer :: Integer -> PLC.Data -> Integer -> PLC.Data
advanceRedeemer payee bond successor =
    PLC.Constr 0 [PLC.I payee, bond, PLC.I successor]

-- | The bond options of an advance: @Keep@ and @Deposit { signatures }@.
keepBond, depositBond :: PLC.Data
keepBond = PLC.Constr 0 []
depositBond = PLC.Constr 1 [PLC.List []]

{- | The register package: an advance pays its premium to the output its
redeemer names, which is not the successor checkpoint.
-}
advanceFiles :: [ExampleFile]
advanceFiles =
    [ file "register-advance" "producers/register-output.hex" CborHex registerProducer
    , file "register-advance" "producers/wallet-output.hex" CborHex advanceWalletProducer
    , -- satisfying
      file "register-advance" "examples/keep-pays-the-payee.hex" CborHex $
        advanceWith (advanceRedeemer 1 keepBond 0) layout
    , file "register-advance" "examples/deposit-needs-no-payee.hex" CborHex $
        advanceWith (advanceRedeemer 9 depositBond 0) layout
    , file "register-advance" "examples/convict-is-not-an-advance.hex" CborHex $
        advanceWith (PLC.Constr 1 [PLC.B "convictor", PLC.I 9]) layout
    , -- violating
      file "register-advance" "examples/keep-names-the-successor.hex" CborHex $
        advanceWith (advanceRedeemer 0 keepBond 0) layout
    , file "register-advance" "examples/keep-names-a-missing-index.hex" CborHex $
        advanceWith (advanceRedeemer 9 keepBond 0) layout
    , file "register-advance" "examples/keep-pays-less-than-the-premium.hex" CborHex $
        advanceWith
            (advanceRedeemer 1 keepBond 0)
            [registerOutput 25_000_000, pay 1 500_000, pay 2 300_000_000]
    ]
  where
    -- the successor checkpoint, the payee, and the change
    layout = [registerOutput 25_000_000, pay 1 2_000_000, pay 2 300_000_000]

-- ----------------------------------------------------------------
-- The attestation token rule
-- ----------------------------------------------------------------

{- | The policy of the freshness attestation of the preprod registry of
cardano-keri: the id @ckeri attestation publish@ printed
(@docs/architecture/attestation-preprod-record.md@ of cardano-keri).
-}
attestationPolicyHex :: String
attestationPolicyHex =
    "ed40fe60b4437667784f3b56dd0681eb47595418c13b6dd9b659d3e6"

{- | The name of the attestation token the record shows: a 32-byte digest,
the hash of the datum of its output.
-}
attestationTokenName :: BS.ByteString
attestationTokenName =
    either error id $
        Base16.decode
            "6cf0d34ae84fa344ee83226ce020009a39573eeb1b5f052f2055e410f1b523b7"

-- | An output at an ordinary key holding one unit of the given asset.
holdingOne :: String -> BS.ByteString -> TxOut ConwayEra
holdingOne policyHex name =
    mkBasicTxOut
        (keyAddr 7)
        ( MaryValue
            (Coin 2_000_000)
            ( MultiAsset
                ( Map.singleton
                    (PolicyID (scriptHashFromHex policyHex))
                    (Map.singleton (AssetName (toShort name)) 1)
                )
            )
        )

{- | A mint of one unit under the given policy, paid to the first output.
The redeemer is the unit constructor: the rule does not read it.
-}
mintingOne :: String -> BS.ByteString -> ConwayTx
mintingOne policyHex name = mkTx . TxBuilder $ do
    _ <- spend (stubTxIn 51)
    _ <- output (holdingOne policyHex name)
    _ <- output (pay 1 3_000_000)
    mint
        (PolicyID (scriptHashFromHex policyHex))
        (Map.singleton (AssetName (toShort name)) 1)
        (RawData (PLC.Constr 0 []))

{- | The attestation token rule: a transaction pays a token of the
attestation policy, whatever its asset name.
-}
attestationFiles :: [ExampleFile]
attestationFiles =
    [ -- satisfying
      file "attestation-token" "examples/token-named-by-a-digest.hex" CborHex $
        mintingOne attestationPolicyHex attestationTokenName
    , file "attestation-token" "examples/token-with-a-short-name.hex" CborHex $
        mintingOne attestationPolicyHex "attested"
    , file "attestation-token" "examples/token-with-the-empty-name.hex" CborHex $
        mintingOne attestationPolicyHex BS.empty
    , -- violating
      file "attestation-token" "examples/same-name-under-another-policy.hex" CborHex $
        mintingOne anotherPolicyHex attestationTokenName
    , file "attestation-token" "examples/no-token.hex" CborHex $
        transaction [stubTxIn 52] [pay 1 3_000_000]
    ]
  where
    -- the checkpoint register of the same registry
    anotherPolicyHex = "0c16c12ce8ca60872cadd545d1282f07dc93b5d22a134e4425355734"

-- ----------------------------------------------------------------
-- The attestation token among several assets
-- ----------------------------------------------------------------

{- | The policies of the preprod registry of cardano-keri that the
transaction creating it holds assets under: the state script, the fact
policy and the change policy (@registry-identities.md@ of cardano-keri).
-}
statePolicyHex, factPolicyHex, changePolicyHex :: String
statePolicyHex = "f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a"
factPolicyHex = "af4e57a8c1e04310655ecb3129aab7e1b4dd099da5a2793bd312f248"
changePolicyHex = "d68e7877bcd55715258be8f2eb65fc9ca1e6f2ceb98d530e928055a8"

{- | The name of the state token of the registry, the second half of the
state token the record gives (@attestation-preprod-record.md@).
-}
stateTokenName :: BS.ByteString
stateTokenName =
    either error id $
        Base16.decode
            "ebec1270f96a9fc7295c6c57f6f44456c7db1427f0f677b7fb84ac4b0a201a53"

-- | An asset: the hex of its policy and its name.
type Asset = (String, BS.ByteString)

-- | One unit of each of the given assets, in an output at the registry's state script.
registryOutput :: [Asset] -> TxOut ConwayEra
registryOutput assets =
    mkBasicTxOut
        (scriptAddress statePolicyHex)
        ( MaryValue
            (Coin 5_000_000)
            ( MultiAsset
                ( Map.fromListWith
                    Map.union
                    [ (PolicyID (scriptHashFromHex policyHex), Map.singleton (AssetName (toShort name)) 1)
                    | (policyHex, name) <- assets
                    ]
                )
            )
        )

{- | A transaction that mints one unit of each asset it pays, each policy
once, into the given outputs, with a change output after them. The
redeemers are the unit constructor: the rule does not read them.
-}
mintingInto :: Int -> [[Asset]] -> ConwayTx
mintingInto seed outputs = mkTx . TxBuilder $ do
    _ <- spend (stubTxIn seed)
    mapM_ (output . registryOutput) outputs
    _ <- output (pay 1 3_000_000)
    mapM_
        ( \(policyHex, name) ->
            mint
                (PolicyID (scriptHashFromHex policyHex))
                (Map.singleton (AssetName (toShort name)) 1)
                (RawData (PLC.Constr 0 []))
        )
        (concat outputs)

{- | The state token, the fact token and the change token a registry
creation holds in one output: their policies are recorded, the names of
the last two are not.
-}
registryAssets :: [Asset]
registryAssets =
    [ (statePolicyHex, stateTokenName)
    , (factPolicyHex, "fact")
    , (changePolicyHex, "change")
    ]

{- | The rule that an output holds a token of the attestation policy among
several assets: the token is the third of four by policy, so the first
entry of the output's list is not it.
-}
attestationAmongAssetsFiles :: [ExampleFile]
attestationAmongAssetsFiles =
    [ -- satisfying
      file package "examples/token-among-three-other-assets.hex" CborHex $
        mintingInto 61 [registryAssets <> [token]]
    , file package "examples/token-in-the-second-output.hex" CborHex $
        mintingInto 62 [registryAssets, [token, (otherPolicyHex, "checkpoint")]]
    , -- violating
      file package "examples/token-missing-from-the-output.hex" CborHex $
        mintingInto 63 [registryAssets]
    , file package "examples/same-name-under-another-policy.hex" CborHex $
        mintingInto 64 [registryAssets <> [(otherPolicyHex, attestationTokenName)]]
    ]
  where
    package = "attestation-among-assets"
    token = (attestationPolicyHex, attestationTokenName)
    -- the checkpoint register of the same registry
    otherPolicyHex = "0c16c12ce8ca60872cadd545d1282f07dc93b5d22a134e4425355734"

-- ----------------------------------------------------------------
-- No stake reference at the state script
-- ----------------------------------------------------------------

{- | The rule that an output at the state script of the preprod registry
has no stake reference: the examples pay that script with none, with each
kind of stake credential and with pointers, and pay a pointer address of
another script.
-}
stakeReferenceFiles :: [ExampleFile]
stakeReferenceFiles =
    [ -- satisfying
      example "examples/no-stake-reference.hex" 71 [atState StakeRefNull, pay 1 3_000_000]
    , example
        "examples/pointer-at-another-script.hex"
        72
        [atState StakeRefNull, outputAt (addressAt checkpointScript pointerA)]
    , example
        "examples/key-with-the-script-bytes-and-a-stake-credential.hex"
        78
        [outputAt (keyAddressWithStateBytes keyStake)]
    , example
        "examples/key-with-the-script-bytes-and-a-pointer.hex"
        79
        [outputAt (keyAddressWithStateBytes pointerA)]
    , -- violating
      example "examples/pointer-stake-reference.hex" 73 [atState pointerA, pay 1 3_000_000]
    , example "examples/another-pointer.hex" 74 [atState pointerC]
    , example
        "examples/pointer-among-outputs.hex"
        75
        [atState StakeRefNull, atState pointerB]
    , example "examples/key-stake-credential.hex" 76 [atState keyStake]
    , example "examples/script-stake-credential.hex" 77 [atState scriptStake]
    ]
  where
    atState = outputAt . addressAt stateScript
    example path tag outputs =
        file "stake-reference" path CborHex (transaction [stubTxIn tag] outputs)

-- ----------------------------------------------------------------
-- An output pays the refund address the datum of a spent order names
-- ----------------------------------------------------------------

{- | The refund address of the order: a base address of a key and a key on the
test network. The datum of the order holds it as the bytes the ledger
serialises, a byte string.
-}
refundAddress :: Addr
refundAddress = addressOf Testnet BaseKeyKey

{- | The refund address with another stake key and nothing else changed: the
network, the kind of the credentials and the payment key are the refund
address's, so only the 28 bytes of the stake part differ.
-}
refundAddressWithAnotherStake :: Addr
refundAddressWithAnotherStake = case refundAddress of
    Addr network payment _ ->
        Addr
            network
            payment
            ( StakeRefBase
                (KeyHashObj (KeyHash (fromJust (hashFromStringAsHex (replicate 56 '5')))))
            )
    AddrBootstrap _ -> error "the refund address is a Shelley address"

{- | The refund address on the main network and nothing else changed: the same
payment key and the same stake key, the other network in the header.
-}
refundAddressOnAnotherNetwork :: Addr
refundAddressOnAnotherNetwork = addressOf Mainnet BaseKeyKey

{- | The output of an order at the order script: its inline datum is a
constructor whose field 0 is the refund address, as bytes, and whose field 1
is the amount ordered.
-}
orderOutput :: TxOut ConwayEra
orderOutput =
    payOrder 5_000_000 10
        & datumTxOutL
            .~ mkInlineDatum
                (PLC.Constr 0 [PLC.B (serialiseAddr refundAddress), PLC.I 10])

-- | The transaction that holds the order the cancellations spend.
orderProducer :: ConwayTx
orderProducer = transaction [stubTxIn 81] [orderOutput]

{- | The cancellation of the order paying the given outputs: it spends the
order and nothing else, so the outputs are the only difference between the
examples.
-}
cancelPaying :: [TxOut ConwayEra] -> ConwayTx
cancelPaying = transaction [firstOutputOf orderProducer]

{- | The rule that a cancellation pays the refund address of the order it
spends: the datum names it as bytes and the rule compares them with the
bytes of the address of an output.
-}
refundAddressFiles :: [ExampleFile]
refundAddressFiles =
    [ file package "producers/order.hex" CborHex orderProducer
    , -- satisfying
      file package "examples/cancel-pays-the-refund-address.hex" CborHex $
        cancelPaying [outputAt refundAddress]
    , file package "examples/cancel-pays-the-refund-address-among-outputs.hex" CborHex $
        cancelPaying [pay 1 3_000_000, outputAt refundAddress, pay 2 4_000_000]
    , -- violating: each differs from the first example in one part of the address
      file package "examples/cancel-pays-another-stake-key.hex" CborHex $
        cancelPaying [outputAt refundAddressWithAnotherStake]
    , file package "examples/cancel-pays-the-other-network.hex" CborHex $
        cancelPaying [outputAt refundAddressOnAnotherNetwork]
    ]
  where
    package = "refund-address"

-- | The spent output of the cancellations, with the input that spends it.
refundOrder :: (TxIn, TxOut ConwayEra)
refundOrder = (firstOutputOf orderProducer, orderOutput)

-- ----------------------------------------------------------------
-- An output pays the amount a reference input's datum configures
-- ----------------------------------------------------------------

{- | The amount the configuration fixes, in lovelace: field 0 of the inline
datum of the configuration output.
-}
configurationAmount :: Integer
configurationAmount = 2_500_000

{- | The configuration: an output at the order script whose inline datum is a
constructor with the amount as its field 0. A transaction reads it as a
reference input and does not spend it.
-}
configurationOutput :: TxOut ConwayEra
configurationOutput = payOrder 3_000_000 configurationAmount

-- | The transaction that holds the configuration the examples read.
configurationProducer :: ConwayTx
configurationProducer = transaction [stubTxIn 91] [configurationOutput]

{- | A transaction that spends one stub input, reads the given outputs of
producers as reference inputs and spends the given others, and creates the
outputs.
-}
readingConfiguration :: [TxIn] -> [TxIn] -> [TxOut ConwayEra] -> ConwayTx
readingConfiguration referenced spent outputs = mkTx . TxBuilder $ do
    mapM_ spend [stubTxIn 92]
    mapM_ spend spent
    mapM_ reference referenced
    mapM_ output outputs

{- | The rule that a transaction pays the amount its configuration fixes: the
configuration output is a reference input with an inline datum, and the rule
reads the amount in the datum and compares it, by equality, with the lovelace
of an output of the transaction. The controls pay one lovelace more or less,
or spend the configuration instead of reading it.
-}
configuredAmountFiles :: [ExampleFile]
configuredAmountFiles =
    [ file package "producers/configuration.hex" CborHex configurationProducer
    , -- satisfying
      file package "examples/pays-the-configured-amount.hex" CborHex $
        readingConfiguration [configuration] [] [pay 1 configurationAmount]
    , file package "examples/pays-the-configured-amount-among-outputs.hex" CborHex $
        readingConfiguration
            [configuration]
            []
            [pay 1 3_000_000, pay 2 configurationAmount, pay 3 4_000_000]
    , -- violating: each differs from the first example in one part
      file package "examples/pays-one-lovelace-more.hex" CborHex $
        readingConfiguration [configuration] [] [pay 1 (configurationAmount + 1)]
    , file package "examples/pays-one-lovelace-less.hex" CborHex $
        readingConfiguration [configuration] [] [pay 1 (configurationAmount - 1)]
    , file package "examples/spends-the-configuration.hex" CborHex $
        readingConfiguration [] [configuration] [pay 1 configurationAmount]
    ]
  where
    package = "configured-amount"
    configuration = firstOutputOf configurationProducer
