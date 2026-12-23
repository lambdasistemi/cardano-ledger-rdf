{- |
Module      : Cardano.Tx.Graph.Emit.RequiredSignersSpec
Description : Required-signers emission invariant (T116 / S15).
License     : Apache-2.0

Asserts the T116 / S15 invariant: every key hash declared in the
body's @reqSignerHashes@ set surfaces as a
@_:tx cardano:hasRequiredSigner "\<hex\>"@ triple on the
transaction subject block, in ascending-sorted order. An empty
required-signers set elides the predicate.

The required-signers field is what Plutus scripts consult via the
script context to gate spending. Pre-T116 the emit walker
fail-loudly-aborted on a non-empty required-signers set
('PUnsupportedLeafType: ConwayRequiredSignersValue'), which
surfaced on the operator's 2026-05-21 morning tx. This spec
closes that regression at the unit-test layer; the
@BlockfrostSampleSmokeSpec@ terminal gate (T127) closes it at the
real-chain layer.

It also pins what the leaf type of a signer means: the ledger names
a key hash and no role, the identifier does not join with the same
hash under another kind, and the ontology and the vocabulary page
say so.
-}
module Cardano.Tx.Graph.Emit.RequiredSignersSpec (spec) where

import Control.Monad (forM_)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Base16 qualified as Base16
import Data.ByteString.Char8 qualified as BS8
import Data.List (nub)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding

import Lens.Micro ((%~), (&), (.~))

import Cardano.Crypto.DSIGN (
    DSIGNAlgorithm (..),
    Ed25519DSIGN,
    signedDSIGN,
 )
import Cardano.Crypto.Hash (Hash, hashFromStringAsHex, hashToBytes)
import Cardano.Crypto.Seed (mkSeedFromBytes)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Alonzo.Scripts (AlonzoScript (NativeScript))
import Cardano.Ledger.Api.Tx (bodyTxL, mkBasicTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (
    mkBasicTxBody,
    outputsTxBodyL,
    reqSignerHashesTxBodyL,
    votingProceduresTxBodyL,
 )
import Cardano.Ledger.Api.Tx.Out (mkBasicTxOut)
import Cardano.Ledger.Api.Tx.Wits (addrTxWitsL, scriptTxWitsL)
import Cardano.Ledger.BaseTypes (Network (Testnet), StrictMaybe (SNothing))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Governance (
    GovActionId (..),
    GovActionIx (..),
    Vote (VoteYes),
    Voter (DRepVoter),
    VotingProcedure (..),
    VotingProcedures (..),
 )
import Cardano.Ledger.Core (Script, hashScript)
import Cardano.Ledger.Credential (
    Credential (KeyHashObj),
    StakeReference (StakeRefNull),
 )
import Cardano.Ledger.Hashes (HASH, KeyHash (..), unsafeMakeSafeHash)
import Cardano.Ledger.Keys (KeyRole (..), VKey (..), WitVKey (..), hashKey)
import Cardano.Ledger.Mary.Value (MaryValue (..), MultiAsset (..))
import Cardano.Ledger.Shelley.Scripts (pattern RequireSignature)
import Cardano.Ledger.TxIn (TxId (..))

import Cardano.Tx.Decode (ConwayTx)
import Cardano.Tx.Graph.Emit (
    EmitFormat (..),
    ResolvedUTxO,
    emit,
    serialize,
 )
import Cardano.Tx.Graph.Emit.PlutusDataFixtures (cardano, emittedTriples)
import Cardano.Tx.Graph.Emit.PlutusDataStructureSpec (vocabularyTriples)
import Cardano.Tx.Shacl (Literal (..), Term (..), Triple (..))

import Test.Hspec (
    Spec,
    describe,
    expectationFailure,
    it,
    shouldBe,
    shouldSatisfy,
 )

spec :: Spec
spec = describe "Cardano.Tx.Graph.Emit required signers (T116 / S15)" $ do
    signerWordsSpec
    it "elides cardano:hasRequiredSigner when reqSignerHashes is empty" $ do
        let bytes = emitBytes baseTx
        bytes `shouldSatisfy` (not . BS8.isInfixOf "cardano:hasRequiredSigner")
    it "emits cardano:hasRequiredSigner as Identifier bnode (single, T122c)" $ do
        let bytes = emitBytes (baseTx & requiredSigners [stubKeyHash 0xaa])
            hex = BS8.replicate 56 'a'
        -- T122c / #56: predicate binds to a PaymentKey
        -- Identifier IRI. The full 56-hex bytes literal is
        -- carried by the identifier's @cardano:bytesHex@ triple.
        bytes
            `shouldSatisfy` BS8.isInfixOf
                "cardano:hasRequiredSigner <urn:cardano:id:PaymentKey:"
        bytes `shouldSatisfy` BS8.isInfixOf "a cardano:Identifier"
        bytes `shouldSatisfy` BS8.isInfixOf "cardano:leafType \"PaymentKey\""
        bytes
            `shouldSatisfy` BS8.isInfixOf ("cardano:bytesHex \"" <> hex <> "\"")
    it "emits one Identifier bnode per signer, ascending sort (T122c)" $ do
        let bytes =
                emitBytes
                    ( baseTx
                        & requiredSigners
                            [stubKeyHash 0xbb, stubKeyHash 0xaa, stubKeyHash 0xcc]
                    )
            hexA = BS8.replicate 56 'a'
            hexB = BS8.replicate 56 'b'
            hexC = BS8.replicate 56 'c'
        -- All three emit as full PaymentKey IRI references.
        bytes
            `shouldSatisfy` BS8.isInfixOf
                ("cardano:hasRequiredSigner <urn:cardano:id:PaymentKey:" <> hexA)
        bytes
            `shouldSatisfy` BS8.isInfixOf
                ("cardano:hasRequiredSigner <urn:cardano:id:PaymentKey:" <> hexB)
        bytes
            `shouldSatisfy` BS8.isInfixOf
                ("cardano:hasRequiredSigner <urn:cardano:id:PaymentKey:" <> hexC)
        -- Ascending byte order: 'a' < 'b' < 'c' on the
        -- @hasRequiredSigner@ predicate position.
        let needleA = "cardano:hasRequiredSigner <urn:cardano:id:PaymentKey:" <> hexA
            needleB = "cardano:hasRequiredSigner <urn:cardano:id:PaymentKey:" <> hexB
            needleC = "cardano:hasRequiredSigner <urn:cardano:id:PaymentKey:" <> hexC
            posA = BS8.length (fst (BS8.breakSubstring needleA bytes))
            posB = BS8.length (fst (BS8.breakSubstring needleB bytes))
            posC = BS8.length (fst (BS8.breakSubstring needleC bytes))
        (posA, posB) `shouldSatisfy` uncurry (<)
        (posB, posC) `shouldSatisfy` uncurry (<)

{- | What @PaymentKey@ means on a signer: the ledger names a key hash
and no role, so the words say no more than that.
-}
signerWordsSpec :: Spec
signerWordsSpec = describe "signer leaf words" $ do
    it "a required signer does not join with the same hash of a DRep voter" $ do
        let voting =
                VotingProcedures
                    ( Map.singleton
                        (DRepVoter (KeyHashObj (stubKeyHash 0xaa)))
                        (Map.singleton stubAction (VotingProcedure VoteYes SNothing))
                    )
            bytes =
                emitBytes
                    ( baseTx
                        & requiredSigners [stubKeyHash 0xaa]
                        & bodyTxL . votingProceduresTxBodyL %~ const voting
                    )
            hex = BS8.replicate 56 'a'
        bytes
            `shouldSatisfy` BS8.isInfixOf
                ("cardano:hasRequiredSigner <urn:cardano:id:PaymentKey:" <> hex <> ">")
        bytes
            `shouldSatisfy` BS8.isInfixOf
                ("cardano:hasIdentifier <urn:cardano:id:DRepKey:" <> hex <> ">")
    it "the words about a signer's identifier promise what the graph gives" $ do
        triples <- emittedTriples everySignerPosition
        let identifiedBy predicate =
                nub [o | Triple _ p o <- triples, p == cardano predicate]
            paymentKey = identifierOf "PaymentKey"
            drepKey = identifierOf "DRepKey"
        -- the positions that name the hash as PaymentKey give one
        -- identifier, and the DRep position gives another
        forM_
            [ "hasRequiredSigner"
            , "requiresSigner"
            , "hasVerificationKey"
            ]
            $ \predicate ->
                (predicate, identifiedBy predicate)
                    `shouldBe` (predicate, [paymentKey])
        -- a payment credential is a node of its own that carries it
        nub
            [ identifier
            | Triple _ p node <- triples
            , p == cardano "hasPaymentCredential"
            , Triple s q identifier <- triples
            , s == node
            , q == cardano "hasIdentifier"
            ]
            `shouldBe` [paymentKey]
        identifiedBy "hasIdentifier" `shouldSatisfy` elem drepKey
        -- so no text may promise one identifier across kinds
        vocabulary <-
            TextEncoding.decodeUtf8 <$> BS.readFile "vocab/cardano/transactions.ttl"
        page <- TextEncoding.decodeUtf8 <$> BS.readFile "docs/vocab.md"
        let comments term =
                [ literalLexical l
                | Triple s p (Lit l) <- vocabularyTriples vocabulary
                , s == cardano term
                , p == Iri "http://www.w3.org/2000/01/rdf-schema#comment"
                ]
            prose = Text.unwords (Text.words (vocabulary <> page))
        [ phrase
            | phrase <- ["any other position", "any position naming"]
            , phrase `Text.isInfixOf` prose
            ]
            `shouldBe` []
        case comments "hasRequiredSigner" of
            [comment] ->
                comment
                    `shouldSatisfy` Text.isInfixOf
                        "the other positions that name the hash as a PaymentKey"
            other ->
                expectationFailure
                    ("comments of hasRequiredSigner: " <> show other)
    it "the ontology says PaymentKey on a signer is a key hash that signs, whatever its role" $ do
        vocabulary <-
            TextEncoding.decodeUtf8 <$> BS.readFile "vocab/cardano/transactions.ttl"
        let comments =
                [ literalLexical l
                | Triple s p (Lit l) <- vocabularyTriples vocabulary
                , s == cardano "PaymentKey"
                , p == Iri "http://www.w3.org/2000/01/rdf-schema#comment"
                ]
        case comments of
            [comment] -> saysWhatASignerIs comment
            other -> expectationFailure ("comments of PaymentKey: " <> show other)
    it "docs/vocab.md says it where rule authors read" $ do
        page <- TextEncoding.decodeUtf8 <$> BS.readFile "docs/vocab.md"
        saysWhatASignerIs (Text.unwords (Text.words page))
  where
    saysWhatASignerIs :: Text -> IO ()
    saysWhatASignerIs text =
        forM_
            [ "signer"
            , "a key hash that signs"
            , "whatever its role"
            , "does not join with the same hash under another kind"
            ]
            $ \phrase ->
                (phrase, Text.isInfixOf phrase text) `shouldBe` (phrase, True)
    stubAction =
        GovActionId
            ( TxId
                ( unsafeMakeSafeHash
                    (fromJust (hashFromStringAsHex (replicate 64 'd')))
                )
            )
            (GovActionIx 0)

----------------------------------------------------------------------
-- Synthesis helpers
----------------------------------------------------------------------

{- | A transaction naming one key hash as a required signer, a signature
leaf of a native script, a key witness, a payment credential and a DRep
voter. The key is generated here from a fixed seed.
-}
everySignerPosition :: ConwayTx
everySignerPosition =
    mkBasicTx mkBasicTxBody
        & requiredSigners [hashKey verificationKey]
        & bodyTxL . outputsTxBodyL
            .~ StrictSeq.fromList
                [ mkBasicTxOut
                    (Addr Testnet (KeyHashObj (hashKey verificationKey)) StakeRefNull)
                    (MaryValue (Coin 2_000_000) (MultiAsset mempty))
                ]
        & bodyTxL . votingProceduresTxBodyL
            .~ VotingProcedures
                ( Map.singleton
                    (DRepVoter (KeyHashObj (hashKey verificationKey)))
                    ( Map.singleton
                        ( GovActionId
                            (TxId (unsafeMakeSafeHash stubHash))
                            (GovActionIx 0)
                        )
                        (VotingProcedure VoteYes SNothing)
                    )
                )
        & witsTxL . scriptTxWitsL
            .~ Map.singleton (hashScript script) script
        & witsTxL . addrTxWitsL
            .~ Set.singleton
                ( WitVKey
                    verificationKey
                    (signedDSIGN @Ed25519DSIGN () stubHash signingKey)
                )
  where
    script :: Script ConwayEra
    script = NativeScript (RequireSignature (hashKey verificationKey))
    stubHash :: Hash HASH a
    stubHash = fromJust (hashFromStringAsHex (replicate 64 'd'))

signingKey :: SignKeyDSIGN Ed25519DSIGN
signingKey = genKeyDSIGN (mkSeedFromBytes (BS.replicate 32 7))

verificationKey :: VKey r
verificationKey = VKey (deriveVerKeyDSIGN signingKey)

-- | The identifier of the generated key under a leaf type.
identifierOf :: Text -> Term
identifierOf kind =
    Iri
        ( "urn:cardano:id:"
            <> kind
            <> ":"
            <> TextEncoding.decodeLatin1
                (Base16.encode (hashToBytes keyBytes))
        )
  where
    KeyHash keyBytes = hashKey (verificationKey @Witness)

baseTx :: ConwayTx
baseTx = mkBasicTx mkBasicTxBody

requiredSigners :: [KeyHash Guard] -> ConwayTx -> ConwayTx
requiredSigners signers =
    bodyTxL . reqSignerHashesTxBodyL .~ Set.fromList signers

{- | A 28-byte 'KeyHash' of any role, filled with the given hex-nibble
byte (0..255). Used to exercise the emission path without routing
through a real key generation or fixture.
-}
stubKeyHash :: Int -> KeyHash r
stubKeyHash n =
    KeyHash (fromJust (hashFromStringAsHex (concat (replicate 28 (hexByte n)))))
  where
    hexByte b = [d (b `div` 16), d (b `mod` 16)]
    d k = "0123456789abcdef" !! k

emitBytes :: ConwayTx -> ByteString
emitBytes tx =
    case emit tx emptyUtxo [] [] of
        Right g -> serialize Turtle "required-signers-spec" g
        Left e -> error ("RequiredSignersSpec.emit: " <> show e)

emptyUtxo :: ResolvedUTxO
emptyUtxo = Map.empty
