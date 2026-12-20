{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}

{- |
Module      : Cardano.Tx.Graph.Emit.PlutusDataFixtures
Description : Transactions with inline datums, and the graph the emitter writes for them.
License     : Apache-2.0

Shared by the specs of the plutus data structure (issue 122): small
transactions whose outputs carry inline datums, and the parsed graph of
what the emitter writes for them.
-}
module Cardano.Tx.Graph.Emit.PlutusDataFixtures (
    -- * Transactions
    transactionOf,
    keyOutput,
    scriptOutput,
    scriptOutputAt,
    keyOutputWithBytes,
    keyOutputWithHash,
    keyOutputNamingDatum,
    withDatumWitness,
    withCollateralReturn,
    txInOf,

    -- * The emitted graph
    emittedTurtle,
    emittedTriples,
    emittedTriplesWith,
    twoFieldBlueprint,

    -- * Reading a graph
    cardano,
    rdfType,
    xsdInteger,
    Index,
    indexOf,
    objectsOf,
    objectOf,
    literalOf,
) where

import Data.ByteString (ByteString)
import Data.ByteString.Lazy qualified as BSL
import Data.ByteString.Short qualified as SBS
import Data.Function ((&))
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Lens.Micro ((.~))
import PlutusCore.Data qualified as PLC

import Cardano.Crypto.Hash (hashFromStringAsHex)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Alonzo.TxWits (TxDats (..))
import Cardano.Ledger.Api.Scripts.Data (Datum (Datum, DatumHash))
import Cardano.Ledger.Api.Tx (bodyTxL, witsTxL)
import Cardano.Ledger.Api.Tx.Body (collateralReturnTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, datumTxOutL, mkBasicTxOut)
import Cardano.Ledger.Api.Tx.Wits (datsTxWitsL)
import Cardano.Ledger.BaseTypes (Network (Testnet), StrictMaybe (SJust), TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Credential (
    Credential (KeyHashObj, ScriptHashObj),
    StakeReference (StakeRefNull),
 )
import Cardano.Ledger.Hashes (ScriptHash (..), unsafeMakeSafeHash)
import Cardano.Ledger.Keys (KeyHash (..), KeyRole (Payment))
import Cardano.Ledger.Mary.Value (MaryValue (..), MultiAsset (..))
import Cardano.Ledger.Plutus.Data (Data (..), hashData, makeBinaryData, mkInlineDatum)
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))

import Cardano.Tx.Blueprint (Blueprint)
import Cardano.Tx.Build (output, spend)
import Cardano.Tx.Decode (ConwayTx)
import Cardano.Tx.Graph.Emit (
    EmitFormat (Turtle),
    emit,
    renderEmitError,
    serialize,
 )
import Cardano.Tx.Shacl (
    Literal (..),
    Term (..),
    Triple (..),
    defaultLimits,
    graphTriples,
    readTurtleGraph,
    renderRefusal,
 )

import Fixtures.TxGraph.Helpers (TxBuilder (..), mkTx)

-- | A transaction spending the given inputs and creating the outputs, in order.
transactionOf :: [TxIn] -> [TxOut ConwayEra] -> ConwayTx
transactionOf inputs outputs = mkTx . TxBuilder $ do
    mapM_ spend inputs
    mapM_ output outputs

-- | The input at a transaction id, given in hex, and an output index.
txInOf :: String -> Integer -> TxIn
txInOf hex ix =
    TxIn
        (TxId (unsafeMakeSafeHash (fromJust (hashFromStringAsHex hex))))
        (TxIx (fromInteger ix))

keyAddr :: Int -> Addr
keyAddr n = Addr Testnet (KeyHashObj keyHash) StakeRefNull
  where
    keyHash :: KeyHash Payment
    keyHash = KeyHash (fromJust (hashFromStringAsHex (replicate 54 '0' <> twoHex n)))
    twoHex k = [digit (k `div` 16), digit (k `mod` 16)]
    digit k = "0123456789abcdef" !! k

scriptAddr :: Addr
scriptAddr =
    Addr
        Testnet
        (ScriptHashObj (ScriptHash (fromJust (hashFromStringAsHex (concat (replicate 28 "07"))))))
        StakeRefNull

valueOf :: MaryValue
valueOf = MaryValue (Coin 2_000_000) (MultiAsset mempty)

-- | An output at the key address numbered @n@ with an inline datum.
keyOutput :: Int -> PLC.Data -> TxOut ConwayEra
keyOutput n datum =
    mkBasicTxOut (keyAddr n) valueOf & datumTxOutL .~ mkInlineDatum datum

-- | An output at a script address with an inline datum.
scriptOutput :: PLC.Data -> TxOut ConwayEra
scriptOutput datum =
    mkBasicTxOut scriptAddr valueOf & datumTxOutL .~ mkInlineDatum datum

{- | An output at a key address whose inline datum is the given CBOR, kept
byte for byte.
-}
keyOutputWithBytes :: Int -> ByteString -> TxOut ConwayEra
keyOutputWithBytes n bytes =
    mkBasicTxOut (keyAddr n) valueOf
        & datumTxOutL .~ either error Datum (makeBinaryData (SBS.toShort bytes))

-- | The transaction, returning its collateral to the given output.
withCollateralReturn :: TxOut ConwayEra -> ConwayTx -> ConwayTx
withCollateralReturn out tx = tx & bodyTxL . collateralReturnTxBodyL .~ SJust out

-- | The Turtle text the emitter writes for a transaction.
emittedTurtle :: ConwayTx -> IO ByteString
emittedTurtle = emittedTurtleWith []

-- | The Turtle text the emitter writes under the given blueprints.
emittedTurtleWith ::
    [(ScriptHash, Blueprint, Text)] -> ConwayTx -> IO ByteString
emittedTurtleWith blueprints tx =
    either (fail . renderEmitError) (pure . serialize Turtle "tx") $
        emit tx Map.empty [] blueprints

-- | The triples of the Turtle the emitter writes for a transaction.
emittedTriples :: ConwayTx -> IO [Triple]
emittedTriples = emittedTriplesWith []

-- | The triples of the Turtle the emitter writes under the given blueprints.
emittedTriplesWith ::
    [(ScriptHash, Blueprint, Text)] -> ConwayTx -> IO [Triple]
emittedTriplesWith blueprints tx = do
    turtle <- emittedTurtleWith blueprints tx
    either
        (fail . Text.unpack . renderRefusal)
        (pure . graphTriples)
        (readTurtleGraph defaultLimits "transaction.ttl" turtle)

-- | A term of the @cardano:@ vocabulary.
cardano :: Text -> Term
cardano = Iri . ("https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#" <>)

rdfType :: Term
rdfType = Iri "http://www.w3.org/1999/02/22-rdf-syntax-ns#type"

xsdInteger :: Text
xsdInteger = "http://www.w3.org/2001/XMLSchema#integer"

-- | The triples by subject.
type Index = Map.Map Term [(Term, Term)]

indexOf :: [Triple] -> Index
indexOf triples =
    Map.fromListWith
        (flip (<>))
        [(s, [(p, o)]) | Triple s p o <- triples]

-- | The objects of a subject along a predicate.
objectsOf :: Index -> Term -> Term -> [Term]
objectsOf index s p = [o | (p', o) <- Map.findWithDefault [] s index, p' == p]

-- | The only object of a subject along a predicate.
objectOf :: Index -> Term -> Term -> Either String Term
objectOf index s p = case objectsOf index s p of
    [o] -> Right o
    os -> Left (show s <> " has " <> show (length os) <> " objects along " <> show p)

-- | A literal term, as its components.
literalOf :: Term -> Either String Literal
literalOf = \case
    Lit l -> Right l
    other -> Left ("not a literal: " <> show other)

-- | An output at a key address naming a datum by its hash only.
keyOutputWithHash :: Int -> String -> TxOut ConwayEra
keyOutputWithHash n hex =
    mkBasicTxOut (keyAddr n) valueOf
        & datumTxOutL .~ DatumHash (unsafeMakeSafeHash (fromJust (hashFromStringAsHex hex)))

-- | An output at a key address naming a datum by the hash of the given data.
keyOutputNamingDatum :: Int -> PLC.Data -> TxOut ConwayEra
keyOutputNamingDatum n datum =
    mkBasicTxOut (keyAddr n) valueOf
        & datumTxOutL .~ DatumHash (hashData (Data datum :: Data ConwayEra))

-- | The transaction, carrying the given data as a datum of its witness set.
withDatumWitness :: PLC.Data -> ConwayTx -> ConwayTx
withDatumWitness datum tx =
    tx
        & witsTxL . datsTxWitsL
            .~ TxDats (Map.singleton (hashData witnessed) witnessed)
  where
    witnessed = Data datum :: Data ConwayEra

-- | An output at the address of the given script with an inline datum.
scriptOutputAt :: ScriptHash -> PLC.Data -> TxOut ConwayEra
scriptOutputAt script datum =
    mkBasicTxOut
        (Addr Testnet (ScriptHashObj script) StakeRefNull)
        valueOf
        & datumTxOutL .~ mkInlineDatum datum

{- | A blueprint whose datum is a record of two bytes fields with the given
titles.
-}
twoFieldBlueprint :: Text -> Text -> BSL.ByteString
twoFieldBlueprint first second =
    BSL.fromStrict . TextEncoding.encodeUtf8 . Text.concat $
        [ "{\"preamble\":{\"title\":\"p\",\"version\":\"0\","
        , "\"plutusVersion\":\"v3\"},"
        , "\"validators\":[{\"title\":\"p.spend\",\"datum\":{\"title\":\"D\","
        , "\"schema\":{\"$ref\":\"#/definitions/D\"}}}],"
        , "\"definitions\":{\"D\":{\"title\":\"D\","
        , "\"dataType\":\"constructor\",\"index\":0,\"fields\":["
        , "{\"title\":\"" <> first <> "\",\"dataType\":\"bytes\"},"
        , "{\"title\":\"" <> second <> "\",\"dataType\":\"bytes\"}]}}}"
        ]
