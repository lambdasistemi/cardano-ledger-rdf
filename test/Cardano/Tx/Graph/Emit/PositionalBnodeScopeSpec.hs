{- |
Module      : Cardano.Tx.Graph.Emit.PositionalBnodeScopeSpec
Description : Positional blank nodes are scoped by the full transaction id.
License     : Apache-2.0

Blank-node labels that name a position in a transaction body
(@input1@, @resolvedInput1@, …) are only unique inside one body, so a
merged graph must prefix them with something that is unique per
transaction. Two different transaction ids may share any prefix
shorter than the whole id, so only the full 64-hex id keeps their
positional labels disjoint.
-}
module Cardano.Tx.Graph.Emit.PositionalBnodeScopeSpec (spec) where

import Data.ByteString qualified as BS
import Data.ByteString.Base16 qualified as Base16
import Data.ByteString.Char8 qualified as BS8
import Data.ByteString.Lazy qualified as BSL
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Data.Word (Word8)
import Test.Hspec (Spec, describe, it, shouldBe, shouldSatisfy)
import Test.QuickCheck (
    Gen,
    checkCoverage,
    choose,
    counterexample,
    cover,
    elements,
    forAll,
    listOf1,
    property,
    vectorOf,
    (===),
 )

import Cardano.Crypto.Hash (hashToBytes)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Out (datumTxOutL, mkBasicTxOut)
import Cardano.Ledger.BaseTypes (Network (Testnet))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Credential (
    Credential (ScriptHashObj),
    StakeReference (StakeRefNull),
 )
import Cardano.Ledger.Hashes (extractHash, hashAnnotated)
import Cardano.Ledger.Mary.Value (MaryValue (..), MultiAsset (..))
import Cardano.Ledger.Plutus.Data (mkInlineDatum)
import Lens.Micro ((&), (.~), (^.))
import PlutusCore.Data qualified as PLC

import Cardano.Tx.Blueprint (parseBlueprintJSON)
import Cardano.Tx.Build (output, spend)
import Cardano.Tx.Decode (ConwayTx)
import Cardano.Tx.Graph.Emit (
    BnodeName (..),
    BodySection (..),
    EmitFormat (..),
    EmittedGraph (..),
    Object (..),
    Predicate (..),
    Subject (..),
    SubjectBlock (..),
    emit,
    scopeEmittedGraphBnodes,
    serialize,
    serializeLatticeTurtle,
 )
import Fixtures.TxGraph.Helpers (TxBuilder (..), mkTx, stubTxIn)
import Fixtures.TxGraph.S02_AliceBobAda qualified as S02
import Fixtures.TxGraph.S12BlueprintTyped (swapScriptHash)

spec :: Spec
spec =
    describe "positional blank nodes are scoped by the full transaction id" $ do
        it "keeps two transactions that share a prefix apart" $
            checkCoverage $
                forAll genIdsSharingPrefix $ \(shared, a, b) ->
                    cover 80 (shared >= 8) "share 8 hex digits or more" $
                        counterexample (show (a, b)) $
                            Set.intersection
                                (positionalLabels a)
                                (positionalLabels b)
                                === Set.empty
        it "keeps ids that differ only in the last digit apart" $
            Set.intersection
                (positionalLabels (hexOf 'a'))
                (positionalLabels (Text.replicate 63 "a" <> "b"))
                `shouldBe` Set.empty
        it "leaves content-addressed labels unscoped, so graphs join on them" $
            property $
                forAll genTxId $ \txid ->
                    Set.filter (`Set.member` contentAddressed) (labelsOf txid)
                        === contentAddressed
        it "emit writes the full id into the serialized labels" $ do
            let txid = txIdHex S02.tx
                bytes = serialize Turtle "scope" (emitted S02.tx)
            bytes
                `shouldSatisfy` BS8.isInfixOf
                    (BS8.pack ("_:" <> Text.unpack txid <> "_input1 "))
        it "a merged document writes the full id of each transaction" $ do
            let txid = txIdHex S02.tx
                bytes =
                    serializeLatticeTurtle
                        "scope"
                        mempty
                        [(txid, emitted S02.tx)]
            bytes
                `shouldSatisfy` BS8.isInfixOf
                    (BS8.pack ("_:" <> Text.unpack txid <> "_input1 "))
        it "keeps decoded datum fields of two transactions apart" $
            checkCoverage $
                forAll genFieldTitle $ \title ->
                    cover 15 ("Addr" `Text.isSuffixOf` title) "ends in Addr"
                        $ cover
                            15
                            ("CredPayment" `Text.isSuffixOf` title)
                            "ends in CredPayment"
                        $ cover
                            15
                            ("CredStake" `Text.isSuffixOf` title)
                            "ends in CredStake"
                        $ counterexample (Text.unpack title)
                        $ let a = datumFieldLabels title 0x01
                              b = datumFieldLabels title 0x02
                           in ( Set.size a
                              , Set.size b
                              , Set.intersection a b
                              )
                                === (2, 2, Set.empty)
  where
    emitted tx = case emit tx mempty [] [] of
        Right g -> g
        Left err -> error ("emit: " <> show err)
    txIdHex tx =
        TextEncoding.decodeLatin1 $
            Base16.encode $
                hashToBytes $
                    extractHash $
                        hashAnnotated (tx ^. bodyTxL)

hexOf :: Char -> Text
hexOf = Text.replicate 64 . Text.singleton

genTxId :: Gen Text
genTxId = Text.pack <$> vectorOf 64 genHexDigit

genHexDigit :: Gen Char
genHexDigit = elements "0123456789abcdef"

{- | Two different 64-hex ids with a common prefix of the returned
length (0 to 63 digits).
-}
genIdsSharingPrefix :: Gen (Int, Text, Text)
genIdsSharingPrefix = do
    shared <- choose (0, 63)
    common <- vectorOf shared genHexDigit
    x <- genHexDigit
    y <- elements (filter (/= x) "0123456789abcdef")
    restA <- vectorOf (63 - shared) genHexDigit
    restB <- vectorOf (63 - shared) genHexDigit
    pure
        ( shared
        , Text.pack (common <> (x : restA))
        , Text.pack (common <> (y : restB))
        )

positionalNames :: [Text]
positionalNames =
    ["input1", "resolvedInput1", "outputMultiAsset1", "mint1", "redeemer1"]

contentAddressed :: Set Text
contentAddressed =
    Set.fromList
        [ "hash_txid_00"
        , "cred_paymentkey_00"
        , "00Addr"
        , "00CredPayment"
        , "00CredStake"
        ]

{- | One body with a positional subject per name, each pointing at
every content-addressed node.
-}
body :: [BodySection]
body =
    [ BodySection
        { sectionHeader = "body"
        , sectionBlocks =
            [ SubjectBlock
                { subjectBlockSubject = SBnode (BnodeName name)
                , subjectBlockPredicates =
                    [ (PIri "rdf:first", OBnode (SharedBnodeName target))
                    | target <- Set.toList contentAddressed
                    ]
                }
            | name <- positionalNames
            ]
        }
    ]

-- | Every blank-node label of 'body' after scoping it by @txid@.
labelsOf :: Text -> Set Text
labelsOf txid =
    Set.fromList
        [ label
        | section <- graphBody scoped
        , block <- sectionBlocks section
        , label <-
            subjectLabel (subjectBlockSubject block)
                <> concatMap (objectLabel . snd) (subjectBlockPredicates block)
        ]
  where
    scoped =
        scopeEmittedGraphBnodes
            txid
            EmittedGraph
                { graphPrefixes = []
                , graphOverlayTurtle = mempty
                , graphBody = body
                }
    subjectLabel = \case
        SBnode n -> [unBnodeName n]
        SIri _ -> []
    objectLabel = \case
        OBnode n -> [unBnodeName n]
        _ -> []

positionalLabels :: Text -> Set Text
positionalLabels txid =
    labelsOf txid `Set.difference` contentAddressed

{- | A decoded field title, often ending like one of the address
decomposition labels.
-}
genFieldTitle :: Gen Text
genFieldTitle = do
    stem <- listOf1 (elements ['a' .. 'z'])
    suffix <- elements ["", "Addr", "CredPayment", "CredStake"]
    pure (Text.pack stem <> suffix)

{- | Labels of the nodes holding the bytes of one decoded datum field,
for a transaction whose only output carries an inline datum with that
byte in a field of that title: the typed field node and the byte node of
the plutus data structure.
-}
datumFieldLabels :: Text -> Word8 -> Set Text
datumFieldLabels title byte =
    Set.fromList
        [ label
        | section <- graphBody graph
        , block <- sectionBlocks section
        , (PIri "cardano:bytesHex", OStringLit hex) <-
            subjectBlockPredicates block
        , hex == byteHex
        , SBnode (unBnodeName -> label) <- [subjectBlockSubject block]
        ]
  where
    byteHex = TextEncoding.decodeLatin1 (Base16.encode (BS.singleton byte))
    graph = case emit (datumTx byte) mempty [] [blueprint] of
        Right g -> g
        Left err -> error ("emit: " <> show err)
    blueprint =
        case parseBlueprintJSON (blueprintJson title) of
            Right b -> (swapScriptHash, b, "one-field")
            Left err -> error ("blueprint: " <> show err)

-- | One output at the script address carrying the inline datum.
datumTx :: Word8 -> ConwayTx
datumTx byte = mkTx . TxBuilder $ do
    _ <- spend (stubTxIn 1)
    _ <-
        output $
            mkBasicTxOut
                (Addr Testnet (ScriptHashObj swapScriptHash) StakeRefNull)
                (MaryValue (Coin 2_000_000) (MultiAsset mempty))
                & datumTxOutL
                    .~ mkInlineDatum
                        (PLC.Constr 0 [PLC.B (BS.singleton byte)])
    pure ()

{- | A blueprint whose datum is a record with one bytes field of the
given title.
-}
blueprintJson :: Text -> BSL.ByteString
blueprintJson title =
    BSL.fromStrict . TextEncoding.encodeUtf8 . Text.concat $
        [ "{\"preamble\":{\"title\":\"p\",\"version\":\"0\","
        , "\"plutusVersion\":\"v3\"},"
        , "\"validators\":[{\"title\":\"p.spend\",\"datum\":{\"title\":\"D\","
        , "\"schema\":{\"$ref\":\"#/definitions/D\"}}}],"
        , "\"definitions\":{\"D\":{\"title\":\"D\","
        , "\"dataType\":\"constructor\",\"index\":0,\"fields\":[{\"title\":\""
        , title
        , "\",\"dataType\":\"bytes\"}]}}}"
        ]
