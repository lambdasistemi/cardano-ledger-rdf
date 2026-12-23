{- |
Module      : Cardano.Tx.Definition.Approval
Description : An owner's CIP-8 signature over the bytes of an intent.
License     : Apache-2.0

An approval is what CIP-30 @signData@ returns: a COSE_Sign1 message and
the COSE key that made it, both in hex. It approves an intent when its
payload is 'approvalPayload' of the intent's bytes, its signature is
valid, and the address in its protected header belongs to the key.
-}
module Cardano.Tx.Definition.Approval (
    Approval (..),
    parseApproval,
    approvalPayload,
    approvingKey,
) where

import Cardano.Crypto.DSIGN (
    Ed25519DSIGN,
    SigDSIGN,
    VerKeyDSIGN,
    rawDeserialiseSigDSIGN,
    rawDeserialiseVerKeyDSIGN,
    verifyDSIGN,
 )
import Cardano.Crypto.Hash (
    Blake2b_224,
    Hash,
    SHA256,
    hashToBytes,
    hashWith,
 )
import Codec.CBOR.Read (deserialiseFromBytes)
import Codec.CBOR.Term (Term (..), decodeTerm, encodeTerm)
import Codec.CBOR.Write (toStrictByteString)
import Control.Monad (unless)
import Data.Aeson ((.:))
import Data.Aeson qualified as Aeson
import Data.Aeson.Types (parseEither)
import Data.Bifunctor (first)
import Data.Bits (shiftR, (.&.))
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Base16 qualified as Base16
import Data.ByteString.Lazy qualified as LBS
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding

-- | A CIP-30 data signature, decoded from hex.
data Approval = Approval
    { approvalSignature :: ByteString
    -- ^ the COSE_Sign1 message
    , approvalKey :: ByteString
    -- ^ the COSE key
    }
    deriving stock (Eq, Show)

-- | Reads @{"signature": hex, "key": hex}@.
parseApproval :: ByteString -> Either Text Approval
parseApproval bytes = first Text.pack $ do
    value <- Aeson.eitherDecodeStrict' bytes
    (signature, key) <- parseEither fields value
    Approval <$> hex signature <*> hex key
  where
    fields = Aeson.withObject "approval" $ \object ->
        (,) <$> object .: "signature" <*> object .: "key"
    hex = Base16.decode . TextEncoding.encodeUtf8

{- | The text an owner signs to approve an intent: a fixed prefix, which
keeps the signature from meaning anything else, and the SHA-256 of the
intent's bytes.
-}
approvalPayload :: ByteString -> ByteString
approvalPayload intent =
    "cardano-transaction-intent-approval:v1:sha256:"
        <> Base16.encode
            (hashToBytes (hashWith id intent :: Hash SHA256 ByteString))

{- | The hash of the payment key that approves the intent, on the network
with the given id, or why the approval does not hold.
-}
approvingKey :: Int -> ByteString -> Approval -> Either Text ByteString
approvingKey network intent Approval{approvalSignature, approvalKey} = do
    (protected, unprotected, body, signature) <-
        term approvalSignature >>= \case
            TList [TBytes p, TMap u, TBytes b, TBytes s] ->
                Right (p, u, b, s)
            _ -> malformed
    header <- term protected >>= mapOf
    key <- term approvalKey >>= mapOf
    ensure
        (one (TInt 1) header == Just (TInt (-8)))
        "the approval is not an EdDSA signature"
    ensure
        ( one (TInt 1) key == Just (TInt 1)
            && one (TInt (-1)) key == Just (TInt 6)
        )
        "the approval key is not an Ed25519 key"
    ensure
        ( [v | (TString "hashed", v) <- unprotected]
            `elem` [[], [TBool False]]
        )
        "the approval signs a hashed payload"
    ensure
        (body == approvalPayload intent)
        "the approval is for another intent"
    public <- bytesOf (one (TInt (-2)) key)
    address <- bytesOf (one (TString "address") header)
    verifying <-
        present
            ( rawDeserialiseVerKeyDSIGN public ::
                Maybe (VerKeyDSIGN Ed25519DSIGN)
            )
    sig <-
        present
            ( rawDeserialiseSigDSIGN signature ::
                Maybe (SigDSIGN Ed25519DSIGN)
            )
    let signed =
            toStrictByteString . encodeTerm $
                TList
                    [ TString "Signature1"
                    , TBytes protected
                    , TBytes ""
                    , TBytes body
                    ]
        owner =
            hashToBytes
                (hashWith id public :: Hash Blake2b_224 ByteString)
    first
        (const "the approval signature is invalid")
        (verifyDSIGN () verifying signed sig)
    case BS.uncons address of
        Nothing -> malformed
        Just (kind, credentials) -> do
            -- base, pointer and enterprise addresses of a payment key
            ensure
                (kind `shiftR` 4 `elem` [0, 2, 4, 6])
                "the approval address has no payment key"
            ensure
                (fromIntegral (kind .&. 15) == network)
                "the approval address is of another network"
            ensure
                (BS.take 28 credentials == owner)
                "the approval address does not belong to its key"
    pure owner
  where
    malformed :: Either Text a
    malformed = Left "the approval is malformed"
    ensure :: Bool -> Text -> Either Text ()
    ensure condition message = unless condition (Left message)
    present :: Maybe a -> Either Text a
    present = maybe malformed Right
    term bytes = case deserialiseFromBytes decodeTerm (LBS.fromStrict bytes) of
        Right (rest, found) | LBS.null rest -> Right found
        _ -> malformed
    mapOf = \case
        TMap entries -> Right entries
        _ -> malformed
    bytesOf = \case
        Just (TBytes bytes) -> Right bytes
        _ -> malformed
    -- a repeated entry is no entry
    one name entries = case [v | (k, v) <- entries, k == name] of
        [v] -> Just v
        _ -> Nothing
