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
    encodeExample,
    orderScriptHashHex,
    byronProducer,
    byronSpender,
    byronCollateralSpender,
) where

import Data.Aeson ((.=))
import Data.Aeson qualified as Aeson
import Data.Bits (complement, shiftR, xor, (.&.))
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Base16 qualified as Base16
import Data.ByteString.Char8 qualified as BS8
import Data.ByteString.Lazy qualified as LBS
import Data.Function ((&))
import Data.Maybe (fromJust)
import Data.Word (Word32)
import Lens.Micro ((.~))

import Cardano.Crypto.Hash (hashFromStringAsHex)
import Cardano.Ledger.Address (Addr (..), decodeAddrEither)
import Cardano.Ledger.Api.Tx (txIdTx)
import Cardano.Ledger.Api.Tx.Out (TxOut, datumTxOutL, mkBasicTxOut)
import Cardano.Ledger.BaseTypes (Network (Testnet), TxIx (..))
import Cardano.Ledger.Binary (natVersion, serialize')
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Credential (
    Credential (KeyHashObj, ScriptHashObj),
    StakeReference (StakeRefNull),
 )
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Keys (KeyHash (..), KeyRole (Payment))
import Cardano.Ledger.Mary.Value (MaryValue (..), MultiAsset (..))
import Cardano.Ledger.Plutus.Data (mkInlineDatum)
import Cardano.Ledger.TxIn (TxIn (..))
import PlutusCore.Data qualified as PLC

import Cardano.Tx.Build (collateral, output, spend)
import Cardano.Tx.Decode (ConwayTx)

import Fixtures.TxGraph.Helpers (TxBuilder (..), mkTx, stubTxIn)

-- | How a transaction file is written.
data Encoding = RawCbor | CborHex | Envelope
    deriving stock (Eq, Show)

-- | One transaction file of a fixture package.
data ExampleFile = ExampleFile
    { exampleFilePackage :: FilePath
    -- ^ the package directory under @packages@
    , exampleFilePath :: FilePath
    -- ^ the path inside the package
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

-- | Every transaction file of every fixture package.
exampleFiles :: [ExampleFile]
exampleFiles =
    minimalFiles <> paymentsFiles <> walletFiles

minimalFiles :: [ExampleFile]
minimalFiles =
    [ file "minimal" "examples/small-payment.hex" CborHex $
        transaction [stubTxIn 1] [pay 1 5_000_000]
    , file "minimal" "examples/large-payment.hex" CborHex $
        transaction [stubTxIn 2] [pay 1 50_000_000]
    ]

paymentsFiles :: [ExampleFile]
paymentsFiles =
    [ -- payment-minimum: violating
      file "payments" "examples/payment-minimum/one-small.hex" CborHex $
        transaction [stubTxIn 1] [pay 1 5_000_000, pay 2 50_000_000]
    , file "payments" "examples/payment-minimum/two-small.cbor" RawCbor $
        transaction [stubTxIn 2] [pay 1 1_000_000, pay 2 2_000_000]
    , -- payment-minimum: satisfying
      file "payments" "examples/payment-minimum/two-large.json" Envelope $
        transaction [stubTxIn 3] [pay 1 20_000_000, pay 2 30_000_000]
    , file "payments" "examples/payment-minimum/one-large.hex" CborHex $
        transaction [stubTxIn 4] [pay 1 100_000_000]
    , -- frozen-destination: violating
      file "payments" "examples/frozen-destination/to-order.hex" CborHex $
        transaction [stubTxIn 5] [payScript 30_000_000, pay 1 30_000_000]
    , -- frozen-destination: satisfying
      file "payments" "examples/frozen-destination/to-key.hex" CborHex $
        transaction [stubTxIn 6] [pay 1 30_000_000, pay 2 30_000_000]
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
        transaction [stubTxIn 7] [payOrder 5_000_000 10]
    , -- order-amount: satisfying
      file "payments" "examples/order-amount/large-order.hex" CborHex $
        transaction [stubTxIn 8] [payOrder 5_000_000 500]
    ]
  where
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
file = ExampleFile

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

-- | A transaction using the output of 'byronProducer' as collateral.
byronCollateralSpender :: ConwayTx
byronCollateralSpender =
    mkTx . TxBuilder $ do
        mapM_ spend [stubTxIn 22]
        mapM_ collateral [firstOutputOf byronProducer]
        mapM_ output [pay 1 1_500_000]
