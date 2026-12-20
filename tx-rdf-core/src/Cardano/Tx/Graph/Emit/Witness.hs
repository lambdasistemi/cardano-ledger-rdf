{- |
Module      : Cardano.Tx.Graph.Emit.Witness
Description : Witness-set walker for the joint Turtle emitter (private).
License     : Apache-2.0

Private submodule of 'Cardano.Tx.Graph.Emit'. Walks the
@tx ^. witsTxL@ component of a Conway transaction and emits one
'BodySection' grouping the typed RDF blocks for redeemers, key
witnesses, datum witnesses, script witnesses, and bootstrap
witnesses (T128b / S31).

The five witness collections in 'Cardano.Ledger.Alonzo.TxWits' are:

* @addrTxWitsL@ — @Set (WitVKey 'Witness)@
* @bootAddrTxWitsL@ — @Set BootstrapWitness@
* @scriptTxWitsL@ — @Map ScriptHash (Script era)@
* @datsTxWitsL@ — @TxDats era@ (@Map DataHash (Data era)@)
* @rdmrsTxWitsL@ — @Redeemers era@
  (@Map (PlutusPurpose AsIx era) (Data era, ExUnits)@)

Each non-empty collection contributes a typed cluster of sub-blocks
to the single \"Witness set.\" 'BodySection'. The cluster for an
empty witness set is the empty list; the emitter contributes ZERO
'BodySection' entries when every witness collection is empty, so
body-only fixtures stay byte-stable.

== Bnode sharing

Key witnesses bind 'cardano:hasVerificationKey' to the same
@_:cred_paymentkey_\<bytes16\>@ identifier bnode the body
walker's 'cardano:hasRequiredSigner' targets, via the shared
'Cardano.Tx.Graph.Emit.Project.resolveCredentialAndIntroduceIdent'
helper (T128b shared-identity invariant). Datum-witness and
script-witness hash references go through the same helper so they
join on bnode equality with any output-side inline datum / inline
reference-script reference to the same hash.

== Opaque CBOR

PlutusData typed decoding is deferred to #50; redeemer @data@ and
datum-witness bodies render as
@cardano:hasRawBytes "\<cbor-hex\>"@ inside their
@cardano:Datum@-typed sub-blocks. Bootstrap witnesses are similarly
opaque (Byron-era plumbing).
-}
module Cardano.Tx.Graph.Emit.Witness (
    -- * Entry point
    projectWitness,

    -- * Counts (consumed by 'Cardano.Tx.Graph.Emit.Project.emitTxBlock')
    witnessCounts,
    WitnessCounts (..),
) where

import Data.ByteString (ByteString)
import Data.Foldable (toList)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Word (Word32)

import Lens.Micro ((^.))

import Cardano.Crypto.DSIGN (SignedDSIGN (..))
import Cardano.Crypto.DSIGN.Class (rawSerialiseSigDSIGN)
import Cardano.Crypto.Hash (hashToBytes)
import Cardano.Ledger.Address (
    AccountAddress (..),
    AccountId (..),
    Addr (..),
    Withdrawals (..),
 )
import Cardano.Ledger.Alonzo.Scripts (
    AlonzoScript (NativeScript, PlutusScript),
    AsIx (..),
    plutusScriptLanguage,
 )
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..), TxDats (..))
import Cardano.Ledger.Api.Era (eraProtVerLow)
import Cardano.Ledger.Api.Scripts.Data (
    Data,
    Datum (DatumHash),
    getPlutusData,
    hashData,
 )
import Cardano.Ledger.Api.Tx (
    addrTxWitsL,
    bodyTxL,
    bootAddrTxWitsL,
    witsTxL,
 )
import Cardano.Ledger.Api.Tx.Body (
    certsTxBodyL,
    inputsTxBodyL,
    mintTxBodyL,
    outputsTxBodyL,
    proposalProceduresTxBodyL,
    votingProceduresTxBodyL,
    withdrawalsTxBodyL,
 )
import Cardano.Ledger.Api.Tx.Cert (TxCert, getScriptWitnessTxCert)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, datumTxOutL)
import Cardano.Ledger.Api.Tx.Wits (
    datsTxWitsL,
    rdmrsTxWitsL,
    scriptTxWitsL,
    witVKeyHash,
 )
import Cardano.Ledger.Binary (serialize')
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Governance (Voter, VotingProcedures (..))
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Core (Script, hashScript)
import Cardano.Ledger.Credential (Credential (ScriptHashObj))
import Cardano.Ledger.Hashes (
    DataHash,
    KeyHash (..),
    ScriptHash (..),
    extractHash,
 )
import Cardano.Ledger.Keys (KeyRole (..), WitVKey (..))
import Cardano.Ledger.Keys.Bootstrap (BootstrapWitness)
import Cardano.Ledger.Mary.Value (MultiAsset (..), PolicyID (..))
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.Plutus.Language (
    Language (PlutusV1, PlutusV2, PlutusV3, PlutusV4),
 )
import Cardano.Ledger.TxIn (TxIn)

import Cardano.Tx.Blueprint (Blueprint)
import Cardano.Tx.Decode (ConwayTx)
import Cardano.Tx.Graph.Emit.Blueprint (
    BlueprintDecodeResult (..),
    RdmrPurpose (..),
    decodeDatumForOutput,
    decodeRedeemerForPurpose,
 )
import Cardano.Tx.Graph.Emit.Lookup (BnodeName (..), LookupTable)
import Cardano.Tx.Graph.Emit.Monad (Emit, tellTriple)
import Cardano.Tx.Graph.Emit.NativeScript (emitNativeScriptTree)
import Cardano.Tx.Graph.Emit.PlutusData (emitPlutusData)
import Cardano.Tx.Graph.Emit.Project (
    clusterBlocks,
    datumValidatorPick,
    emitDecodedOrOpaque,
    hexText,
    idBootstrapWitnessBnode,
    idCertBnode,
    idDatumWitnessBnode,
    idInputTxOutRefBnode,
    idKeyWitnessBnode,
    idProposalBnode,
    idRedeemerBnode,
    idScriptWitnessBnode,
    idWithdrawalBnode,
    redeemerValidatorPick,
    resolveCredentialAndIntroduceIdent,
    voterDiscrimination,
 )
import Cardano.Tx.Graph.Emit.Triple (
    BodySection (..),
    Object (..),
    Predicate (..),
    Subject (..),
    Triple (..),
 )
import Cardano.Tx.Graph.Emit.Vocab (VocabTerm (..), vocabCurie)
import Cardano.Tx.Graph.Rules.Load.Types (EntityDecl, LeafType (..))

----------------------------------------------------------------------
-- Counts
----------------------------------------------------------------------

{- | The per-collection cardinalities the @_:tx@ block needs to
emit one @cardano:hasX _:xK@ edge per witness. Produced by
'witnessCounts'; consumed by
'Cardano.Tx.Graph.Emit.Project.emitTxBlock'.
-}
data WitnessCounts = WitnessCounts
    { wcRedeemers :: !Int
    , wcKeyWitnesses :: !Int
    , wcDatumWitnesses :: !Int
    , wcScriptWitnesses :: !Int
    , wcBootstrapWitnesses :: !Int
    }
    deriving stock (Eq, Show)

-- | Read the witness-set cardinalities off a 'ConwayTx'.
witnessCounts :: ConwayTx -> WitnessCounts
witnessCounts tx =
    let wits = tx ^. witsTxL
        Redeemers redeemers = wits ^. rdmrsTxWitsL
        TxDats datums = wits ^. datsTxWitsL
     in WitnessCounts
            { wcRedeemers = Map.size redeemers
            , wcKeyWitnesses = Set.size (wits ^. addrTxWitsL)
            , wcDatumWitnesses = Map.size datums
            , wcScriptWitnesses = Map.size (wits ^. scriptTxWitsL)
            , wcBootstrapWitnesses = Set.size (wits ^. bootAddrTxWitsL)
            }

----------------------------------------------------------------------
-- Entry point
----------------------------------------------------------------------

{- | Walk the @tx ^. witsTxL@ component and emit one
\"Witness set.\" 'BodySection' grouping every non-empty
witness-type cluster. Returns @[]@ when every witness collection
is empty so body-only fixtures stay byte-stable.

T102 / S2 (#50): the @blueprints@ index is consulted on each
redeemer (via 'decodeRedeemerForPurpose' keyed by purpose-resolved
script hash) and on each datum witness (via
'decodeDatumForOutput' keyed by the referencing output's
payment-credential script hash — looked up by 'DataHash' against
the body's outputs). Empty index ⇒ every consultation returns
'NoBlueprintRegistered' ⇒ no behaviour change.
-}
projectWitness ::
    [EntityDecl] ->
    LookupTable ->
    [(ScriptHash, Blueprint, Text)] ->
    ConwayTx ->
    Map TxIn (TxOut ConwayEra) ->
    [BodySection]
projectWitness _entities lookupTbl blueprints tx utxo =
    let body = tx ^. bodyTxL
        wits = tx ^. witsTxL
        Redeemers redeemers = wits ^. rdmrsTxWitsL
        TxDats datums = wits ^. datsTxWitsL
        keyWits = wits ^. addrTxWitsL
        scripts = wits ^. scriptTxWitsL
        boots = wits ^. bootAddrTxWitsL
        bodyOutputs = foldr (:) [] (body ^. outputsTxBodyL)
        MultiAsset mintMap = body ^. mintTxBodyL
        Withdrawals withdrawalMap = body ^. withdrawalsTxBodyL
        VotingProcedures votingMap = body ^. votingProceduresTxBodyL
        driven =
            DrivenItems
                { diUtxo = utxo
                , diInputs = Set.toAscList (body ^. inputsTxBodyL)
                , diMintPolicies = Map.keys mintMap
                , diAccounts = Map.keys withdrawalMap
                , diCerts = toList (body ^. certsTxBodyL)
                , diVoters = Map.keys votingMap
                , diProposals = length (body ^. proposalProceduresTxBodyL)
                }
        action = do
            emitRedeemers lookupTbl blueprints driven redeemers
            emitKeyWitnesses lookupTbl keyWits
            emitDatumWitnesses lookupTbl blueprints bodyOutputs datums
            emitScriptWitnesses lookupTbl scripts
            emitBootstrapWitnesses boots
        anyNonEmpty =
            not (Map.null redeemers)
                || not (Set.null keyWits)
                || not (Map.null datums)
                || not (Map.null scripts)
                || not (Set.null boots)
     in [ BodySection
            { sectionHeader = "Witness set."
            , sectionBlocks = clusterBlocks action
            }
        | anyNonEmpty
        ]

----------------------------------------------------------------------
-- Redeemers
----------------------------------------------------------------------

-- | Bnode name for the @k@-th redeemer's data sub-block.
idRedeemerDataBnode :: Int -> BnodeName
idRedeemerDataBnode k = BnodeName ("redeemerData" <> Text.pack (show k))

-- | Bnode name for the @k@-th redeemer's ExUnits sub-block.
idExUnitsBnode :: Int -> BnodeName
idExUnitsBnode k = BnodeName ("exUnits" <> Text.pack (show k))

emitRedeemers ::
    LookupTable ->
    [(ScriptHash, Blueprint, Text)] ->
    DrivenItems ->
    Map (ConwayPlutusPurpose AsIx ConwayEra) (Data ConwayEra, ExUnits) ->
    Emit ()
emitRedeemers lookupTbl blueprints driven rdmrs =
    mapM_
        (uncurry (emitRedeemerEntry lookupTbl blueprints driven))
        (zip [1 ..] (Map.toAscList rdmrs))

emitRedeemerEntry ::
    LookupTable ->
    [(ScriptHash, Blueprint, Text)] ->
    DrivenItems ->
    Int ->
    (ConwayPlutusPurpose AsIx ConwayEra, (Data ConwayEra, ExUnits)) ->
    Emit ()
emitRedeemerEntry lookupTbl blueprints driven k (purpose, (datum, exUnits)) = do
    let rdmrSubj = SBnode (idRedeemerBnode k)
        dataSubj = SBnode (idRedeemerDataBnode k)
        exUnitsSubj = SBnode (idExUnitsBnode k)
        (purposeTag, purposeIx) = purposeDiscrimination purpose
        ExUnits memUnits cpuUnits = exUnits
        dataHashBytes = hashToBytes (extractHash (hashData datum))
        dataBytes = serialize' (eraProtVerLow @ConwayEra) datum
        mResolved = resolveRedeemerPurposeHash driven purpose
        decodeResult =
            case mResolved of
                Nothing -> NoBlueprintRegistered
                Just (rdmrPurpose, sh) ->
                    decodeRedeemerForPurpose
                        blueprints
                        rdmrPurpose
                        sh
                        datum
        bnodeBase = "redeemerData" <> Text.pack (show k)
    tellTriple (Triple rdmrSubj PRdfType (OIri (vocabCurie TermRedeemer)))
    tellTriple
        ( Triple
            rdmrSubj
            (PIri (vocabCurie TermHasPurpose))
            (OStringLit purposeTag)
        )
    tellTriple
        ( Triple
            rdmrSubj
            (PIri (vocabCurie TermHasIndex))
            (OIntLit purposeIx)
        )
    mapM_
        ( tellTriple
            . Triple rdmrSubj (PIri (vocabCurie TermRedeemerFor))
        )
        =<< drivenNode lookupTbl driven purpose
    tellTriple
        ( Triple
            rdmrSubj
            (PIri (vocabCurie TermHasData))
            (OBnode (idRedeemerDataBnode k))
        )
    tellTriple
        ( Triple
            rdmrSubj
            (PIri (vocabCurie TermHasExUnits))
            (OBnode (idExUnitsBnode k))
        )
    tellTriple (Triple dataSubj PRdfType (OIri (vocabCurie TermDatum)))
    hashObj <-
        resolveCredentialAndIntroduceIdent
            lookupTbl
            LtDatumHash
            dataHashBytes
    tellTriple
        ( Triple
            dataSubj
            (PIri (vocabCurie TermHasHash))
            hashObj
        )
    emitDecodedOrOpaque
        dataSubj
        bnodeBase
        redeemerValidatorPick
        decodeResult
        dataBytes
    -- a purpose no blueprint could type before keeps the raw bytes its
    -- data node carried when a blueprint now types it
    case (purpose, decodeResult) of
        (ConwayRewarding _, Decoded{}) -> tellRawBytes dataSubj dataBytes
        (ConwayCertifying _, Decoded{}) -> tellRawBytes dataSubj dataBytes
        _ -> pure ()
    emitPlutusData (idRedeemerDataBnode k) dataSubj (getPlutusData datum)
    tellTriple
        (Triple exUnitsSubj PRdfType (OIri (vocabCurie TermExUnits)))
    tellTriple
        ( Triple
            exUnitsSubj
            (PIri (vocabCurie TermMemoryUnits))
            (OIntLit (toInteger memUnits))
        )
    tellTriple
        ( Triple
            exUnitsSubj
            (PIri (vocabCurie TermCpuUnits))
            (OIntLit (toInteger cpuUnits))
        )

{- | Map a Conway 'ConwayPlutusPurpose' to its @hasPurpose@ enum
literal plus its 'AsIx' numeric component (cast to 'Integer' so
the literal renders as a typed xsd:integer).
-}
purposeDiscrimination ::
    ConwayPlutusPurpose AsIx ConwayEra -> (Text, Integer)
purposeDiscrimination = \case
    ConwaySpending (AsIx ix) -> ("Spend", toInteger ix)
    ConwayMinting (AsIx ix) -> ("Mint", toInteger ix)
    ConwayCertifying (AsIx ix) -> ("Cert", toInteger ix)
    ConwayRewarding (AsIx ix) -> ("Withdraw", toInteger ix)
    ConwayVoting (AsIx ix) -> ("Vote", toInteger ix)
    ConwayProposing (AsIx ix) -> ("Propose", toInteger ix)

-- | The raw bytes of a data node, in hex.
tellRawBytes :: Subject -> ByteString -> Emit ()
tellRawBytes subj bytes =
    tellTriple
        ( Triple
            subj
            (PIri (vocabCurie TermHasRawBytes))
            (OStringLit (hexText bytes))
        )

{- | What the body lists, in the order the ledger indexes it: a redeemer's
index counts into one of these lists.
-}
data DrivenItems = DrivenItems
    { diUtxo :: Map TxIn (TxOut ConwayEra)
    -- ^ the resolved outputs the transaction spends
    , diInputs :: [TxIn]
    -- ^ the inputs, ascending
    , diMintPolicies :: [PolicyID]
    -- ^ the minted policies, ascending
    , diAccounts :: [AccountAddress]
    -- ^ the reward accounts of the withdrawals, ascending
    , diCerts :: [TxCert ConwayEra]
    -- ^ the certificates, in the order written
    , diVoters :: [Voter]
    -- ^ the voters, ascending
    , diProposals :: Int
    -- ^ how many proposals the body holds
    }

{- | The node the graph emits for what a redeemer drives, from the ledger
index of its purpose; 'Nothing' when the body has no item at that index.

* spend — the output reference node of the input, the one the input's
  @cardano:fromTxOutRef@ reaches;
* withdrawal, certificate, proposal — the node the body walker numbers
  by position;
* mint — the identifier node of the policy; the graph has one mint node
  per asset, not per policy;
* vote — the identifier node of the voter; the graph has one voter node
  per vote, not per voter.
-}
drivenNode ::
    LookupTable ->
    DrivenItems ->
    ConwayPlutusPurpose AsIx ConwayEra ->
    Emit (Maybe Object)
drivenNode lookupTbl driven = \case
    ConwaySpending (AsIx ix) ->
        pure (numbered idInputTxOutRefBnode ix (length (diInputs driven)))
    ConwayMinting (AsIx ix) ->
        traverse
            ( \(PolicyID (ScriptHash h)) ->
                resolveCredentialAndIntroduceIdent
                    lookupTbl
                    Policy
                    (hashToBytes h)
            )
            (at ix (diMintPolicies driven))
    ConwayRewarding (AsIx ix) ->
        pure (numbered idWithdrawalBnode ix (length (diAccounts driven)))
    ConwayCertifying (AsIx ix) ->
        pure (numbered idCertBnode ix (length (diCerts driven)))
    ConwayVoting (AsIx ix) ->
        traverse
            ( \voter ->
                let (_, leafType, identifier) = voterDiscrimination voter
                 in resolveCredentialAndIntroduceIdent
                        lookupTbl
                        leafType
                        identifier
            )
            (at ix (diVoters driven))
    ConwayProposing (AsIx ix) ->
        pure (numbered idProposalBnode ix (diProposals driven))
  where
    -- the body walker numbers its nodes from 1, in ledger order
    numbered name ix count
        | fromIntegral ix < count = Just (OBnode (name (fromIntegral ix + 1)))
        | otherwise = Nothing

-- | The item at a ledger index, when the list has one.
at :: Word32 -> [a] -> Maybe a
at ix items = case drop (fromIntegral ix) items of
    item : _ -> Just item
    [] -> Nothing

{- | Resolve a Conway 'ConwayPlutusPurpose' to the script hash the
blueprint index keys on, paired with the 'RdmrPurpose' tag the
decoder expects. Returns 'Nothing' when the resolution cannot be carried
out from local state alone.

* 'Spend' — the payment-credential script hash of the output the
  input of that index spends; 'Nothing' when the input is not in the
  resolved-UTxO map or its address has a key-credential payment part.
* 'Mint' — the policy id, already a 'ScriptHash'.
* 'Reward' — the script credential of the withdrawal's reward account.
* 'Cert' — the script credential of the certificate, when it has one.
* 'Propose' / 'Vote' — 'Nothing': the blueprint index does not name
  guardrail or voting scripts.
-}
resolveRedeemerPurposeHash ::
    DrivenItems ->
    ConwayPlutusPurpose AsIx ConwayEra ->
    Maybe (RdmrPurpose, ScriptHash)
resolveRedeemerPurposeHash driven = \case
    ConwaySpending (AsIx ix) -> do
        txIn <- at ix (diInputs driven)
        txOut <- Map.lookup txIn (diUtxo driven)
        sh <- paymentScriptHash (txOut ^. addrTxOutL)
        pure (Spend, sh)
    ConwayMinting (AsIx ix) -> do
        PolicyID sh <- at ix (diMintPolicies driven)
        pure (Mint, sh)
    ConwayRewarding (AsIx ix) -> do
        AccountAddress _ (AccountId (ScriptHashObj sh)) <-
            at ix (diAccounts driven)
        pure (Reward, sh)
    ConwayCertifying (AsIx ix) -> do
        sh <- at ix (diCerts driven) >>= getScriptWitnessTxCert
        pure (Cert, sh)
    ConwayVoting _ -> Nothing
    ConwayProposing _ -> Nothing
  where
    paymentScriptHash :: Addr -> Maybe ScriptHash
    paymentScriptHash (Addr _network (ScriptHashObj sh) _stake) = Just sh
    paymentScriptHash _ = Nothing

----------------------------------------------------------------------
-- Key witnesses
----------------------------------------------------------------------

emitKeyWitnesses ::
    LookupTable -> Set (WitVKey Witness) -> Emit ()
emitKeyWitnesses lookupTbl wits =
    mapM_
        (uncurry (emitKeyWitnessEntry lookupTbl))
        (zip [1 ..] (Set.toAscList wits))

emitKeyWitnessEntry ::
    LookupTable -> Int -> WitVKey Witness -> Emit ()
emitKeyWitnessEntry lookupTbl k wit = do
    let kwSubj = SBnode (idKeyWitnessBnode k)
        WitVKey _ (SignedDSIGN sig) = wit
        KeyHash keyHashHash = witVKeyHash wit
        keyHashBytes = hashToBytes keyHashHash
    keyObj <-
        resolveCredentialAndIntroduceIdent
            lookupTbl
            PaymentKey
            keyHashBytes
    tellTriple
        (Triple kwSubj PRdfType (OIri (vocabCurie TermKeyWitness)))
    tellTriple
        ( Triple
            kwSubj
            (PIri (vocabCurie TermHasSignature))
            (OStringLit (hexText (rawSerialiseSigDSIGN sig)))
        )
    tellTriple
        ( Triple
            kwSubj
            (PIri (vocabCurie TermHasVerificationKey))
            keyObj
        )

----------------------------------------------------------------------
-- Datum witnesses
----------------------------------------------------------------------

emitDatumWitnesses ::
    LookupTable ->
    [(ScriptHash, Blueprint, Text)] ->
    [TxOut ConwayEra] ->
    Map DataHash (Data ConwayEra) ->
    Emit ()
emitDatumWitnesses lookupTbl blueprints outputs datums =
    mapM_
        (uncurry (emitDatumWitnessEntry lookupTbl blueprints outputs))
        (zip [1 ..] (Map.toAscList datums))

emitDatumWitnessEntry ::
    LookupTable ->
    [(ScriptHash, Blueprint, Text)] ->
    [TxOut ConwayEra] ->
    Int ->
    (DataHash, Data ConwayEra) ->
    Emit ()
emitDatumWitnessEntry lookupTbl blueprints outputs k (dHash, datum) = do
    let datumSubj = SBnode (idDatumWitnessBnode k)
        hashBytes = hashToBytes (extractHash dHash)
        rawBytes = serialize' (eraProtVerLow @ConwayEra) datum
        bnodeBase = "datumWitness" <> Text.pack (show k)
        decodeResult =
            case findOutputForDatumHash dHash outputs of
                Nothing -> NoBlueprintRegistered
                Just txOut -> decodeDatumForOutput blueprints txOut datum
    tellTriple (Triple datumSubj PRdfType (OIri (vocabCurie TermDatum)))
    hashObj <-
        resolveCredentialAndIntroduceIdent
            lookupTbl
            LtDatumHash
            hashBytes
    tellTriple
        ( Triple
            datumSubj
            (PIri (vocabCurie TermHasHash))
            hashObj
        )
    emitDecodedOrOpaque
        datumSubj
        bnodeBase
        datumValidatorPick
        decodeResult
        rawBytes
    emitPlutusData (idDatumWitnessBnode k) datumSubj (getPlutusData datum)

{- | Find a body output whose 'DatumHash'-only datum references the
given hash. Used by 'emitDatumWitnessEntry' to recover the
payment-credential script hash the blueprint index keys on
(FR-006).

Inline-datum outputs do not contribute — their datum body emits
in 'Cardano.Tx.Graph.Emit.Project.emitOutputDatum' against the
output directly. Outputs with @NoDatum@ obviously don't either.
-}
findOutputForDatumHash ::
    DataHash -> [TxOut ConwayEra] -> Maybe (TxOut ConwayEra)
findOutputForDatumHash needle = go
  where
    go [] = Nothing
    go (out : rest) =
        case out ^. datumTxOutL of
            DatumHash dh | dh == needle -> Just out
            _ -> go rest

----------------------------------------------------------------------
-- Script witnesses
----------------------------------------------------------------------

emitScriptWitnesses ::
    LookupTable -> Map ScriptHash (Script ConwayEra) -> Emit ()
emitScriptWitnesses lookupTbl scripts =
    mapM_
        (uncurry (emitScriptWitnessEntry lookupTbl))
        (zip [1 ..] (Map.toAscList scripts))

emitScriptWitnessEntry ::
    LookupTable ->
    Int ->
    (ScriptHash, Script ConwayEra) ->
    Emit ()
emitScriptWitnessEntry lookupTbl k (_, script) = do
    let scriptSubj = SBnode (idScriptWitnessBnode k)
        ScriptHash hh = hashScript script
        hashBytes = hashToBytes hh
    case script of
        NativeScript native ->
            emitNativeScriptTree
                lookupTbl
                resolveCredentialAndIntroduceIdent
                (idScriptWitnessBnode k)
                hashBytes
                native
        PlutusScript ps -> do
            let rawBytes = scriptRawBytes script
                version = plutusVersionInt (plutusScriptLanguage ps)
            tellTriple
                (Triple scriptSubj PRdfType (OIri (vocabCurie TermPlutusScript)))
            hashObj <-
                resolveCredentialAndIntroduceIdent
                    lookupTbl
                    LtScriptHash
                    hashBytes
            tellTriple
                ( Triple
                    scriptSubj
                    (PIri (vocabCurie TermHasHash))
                    hashObj
                )
            tellTriple
                ( Triple
                    scriptSubj
                    (PIri (vocabCurie TermHasRawBytes))
                    (OStringLit (hexText rawBytes))
                )
            tellTriple
                ( Triple
                    scriptSubj
                    (PIri (vocabCurie TermHasVersion))
                    (OIntLit (fromIntegral version))
                )

scriptRawBytes :: Script ConwayEra -> ByteString
scriptRawBytes = serialize' (eraProtVerLow @ConwayEra)

-- | Map ledger 'Language' to its Plutus version integer.
plutusVersionInt :: Language -> Int
plutusVersionInt = \case
    PlutusV1 -> 1
    PlutusV2 -> 2
    PlutusV3 -> 3
    PlutusV4 -> 4

----------------------------------------------------------------------
-- Bootstrap witnesses
----------------------------------------------------------------------

emitBootstrapWitnesses :: Set BootstrapWitness -> Emit ()
emitBootstrapWitnesses wits =
    mapM_
        (uncurry emitBootstrapWitnessEntry)
        (zip [1 ..] (Set.toAscList wits))

emitBootstrapWitnessEntry :: Int -> BootstrapWitness -> Emit ()
emitBootstrapWitnessEntry k wit = do
    let bwSubj = SBnode (idBootstrapWitnessBnode k)
        rawBytes = serialize' (eraProtVerLow @ConwayEra) wit
    tellTriple
        (Triple bwSubj PRdfType (OIri (vocabCurie TermBootstrapWitness)))
    tellTriple
        (Triple bwSubj PRdfType (OIri (vocabCurie TermOpaqueLeaf)))
    tellTriple
        ( Triple
            bwSubj
            (PIri (vocabCurie TermHasRawBytes))
            (OStringLit (hexText rawBytes))
        )
