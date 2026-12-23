{- |
Module      : Fixtures.VocabularyGraphs.Cases
Description : What the recorded graphs are made from.
License     : Apache-2.0

The cases of the recorded graphs: the transactions of the tx-graph
fixtures, and transactions built here so that each function of the
emitter that writes a statement writes one, and each term of the
vocabulary is written somewhere.

The hashes are one byte repeated and the keys are generated here from
fixed seeds; none is a real one.
-}
module Fixtures.VocabularyGraphs.Cases (
    recordedCases,
    recordedCaseNames,
) where

import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as LBS
import Data.ByteString.Short qualified as SBS
import Data.Function ((&))
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.MemPack.Buffer (byteArrayFromShortByteString)
import Data.OSet.Strict qualified as OSet
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Lens.Micro ((.~), (^.))
import PlutusCore.Data qualified as PLC

import Cardano.Crypto.DSIGN (
    DSIGNAlgorithm (..),
    Ed25519DSIGN,
    signedDSIGN,
 )
import Cardano.Crypto.Hash (Hash, HashAlgorithm, hashFromBytes)
import Cardano.Crypto.Seed (mkSeedFromBytes)
import Cardano.Ledger.Address (
    AccountAddress (..),
    AccountId (..),
    Addr (..),
    Withdrawals (..),
 )
import Cardano.Ledger.Allegra.Scripts (ValidityInterval (..))
import Cardano.Ledger.Alonzo.Scripts (
    AlonzoScript (NativeScript, PlutusScript),
    AsIx (..),
    mkPlutusScript,
 )
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..), TxDats (..))
import Cardano.Ledger.Api.PParams (
    PParamsUpdate,
    emptyPParamsUpdate,
    ppuA0L,
    ppuCoinsPerUTxOByteL,
    ppuCollateralPercentageL,
    ppuCostModelsL,
    ppuEMaxL,
    ppuKeyDepositL,
    ppuMaxBBSizeL,
    ppuMaxBHSizeL,
    ppuMaxBlockExUnitsL,
    ppuMaxCollateralInputsL,
    ppuMaxTxExUnitsL,
    ppuMaxTxSizeL,
    ppuMaxValSizeL,
    ppuMinPoolCostL,
    ppuNOptL,
    ppuPoolDepositL,
    ppuPricesL,
    ppuRhoL,
    ppuTauL,
    ppuTxFeeFixedL,
    ppuTxFeePerByteL,
 )
import Cardano.Ledger.Api.Scripts.Data (Datum (DatumHash))
import Cardano.Ledger.Api.Tx (
    IsValid (..),
    bodyTxL,
    isValidTxL,
    mkBasicTx,
    witsTxL,
 )
import Cardano.Ledger.Api.Tx.Body (
    auxDataHashTxBodyL,
    certsTxBodyL,
    collateralInputsTxBodyL,
    collateralReturnTxBodyL,
    currentTreasuryValueTxBodyL,
    feeTxBodyL,
    inputsTxBodyL,
    mintTxBodyL,
    mkBasicTxBody,
    networkIdTxBodyL,
    outputsTxBodyL,
    proposalProceduresTxBodyL,
    referenceInputsTxBodyL,
    reqSignerHashesTxBodyL,
    scriptIntegrityHashTxBodyL,
    totalCollateralTxBodyL,
    treasuryDonationTxBodyL,
    vldtTxBodyL,
    votingProceduresTxBodyL,
    withdrawalsTxBodyL,
 )
import Cardano.Ledger.Api.Tx.Cert (
    Delegatee (..),
    pattern DelegStakeTxCert,
    pattern DelegTxCert,
    pattern RegPoolTxCert,
    pattern RegTxCert,
    pattern RetirePoolTxCert,
    pattern UnRegTxCert,
 )
import Cardano.Ledger.Api.Tx.Out (
    datumTxOutL,
    mkBasicTxOut,
    referenceScriptTxOutL,
 )
import Cardano.Ledger.Api.Tx.Wits (
    addrTxWitsL,
    bootAddrTxWitsL,
    datsTxWitsL,
    rdmrsTxWitsL,
    scriptTxWitsL,
 )
import Cardano.Ledger.BaseTypes (
    BoundedRational (boundRational),
    CertIx (..),
    EpochInterval (..),
    EpochNo (..),
    Network (Mainnet, Testnet),
    Port (..),
    ProtVer (..),
    SlotNo (..),
    StrictMaybe (SJust, SNothing),
    TxIx (..),
    textToDns,
    textToUrl,
 )
import Cardano.Ledger.Binary (natVersion)
import Cardano.Ledger.Coin (Coin (..), CoinPerByte (..))
import Cardano.Ledger.Compactible (toCompact)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Governance (
    Anchor (..),
    Constitution (..),
    GovAction (..),
    GovActionId (..),
    GovActionIx (..),
    GovPurposeId (..),
    ProposalProcedure (..),
    Vote (..),
    Voter (..),
    VotingProcedure (..),
    VotingProcedures (..),
 )
import Cardano.Ledger.Conway.PParams (
    DRepVotingThresholds (..),
    PoolVotingThresholds (..),
    ppuCommitteeMaxTermLengthL,
    ppuCommitteeMinSizeL,
    ppuDRepActivityL,
    ppuDRepDepositL,
    ppuDRepVotingThresholdsL,
    ppuGovActionDepositL,
    ppuGovActionLifetimeL,
    ppuMinFeeRefScriptCostPerByteL,
    ppuPoolVotingThresholdsL,
 )
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Conway.TxCert (
    pattern AuthCommitteeHotKeyTxCert,
    pattern RegDRepTxCert,
    pattern RegDepositDelegTxCert,
    pattern RegDepositTxCert,
    pattern ResignCommitteeColdTxCert,
    pattern UnRegDRepTxCert,
    pattern UnRegDepositTxCert,
    pattern UpdateDRepTxCert,
 )
import Cardano.Ledger.Core (Script, TxCert, hashScript)
import Cardano.Ledger.Credential (
    Credential (KeyHashObj, ScriptHashObj),
    Ptr (..),
    SlotNo32 (..),
    StakeReference (..),
 )
import Cardano.Ledger.DRep (DRep (..))
import Cardano.Ledger.Hashes (
    KeyHash (..),
    ScriptHash (..),
    TxAuxDataHash (..),
    VRFVerKeyHash (..),
    extractHash,
    hashAnnotated,
    unsafeMakeSafeHash,
 )
import Cardano.Ledger.Keys (
    KeyRole (Witness),
    VKey (..),
    WitVKey (..),
 )
import Cardano.Ledger.Keys.Bootstrap (
    BootstrapWitness (..),
    ChainCode (..),
 )
import Cardano.Ledger.Mary.Value (
    AssetName (..),
    MaryValue (..),
    MultiAsset (..),
    PolicyID (..),
 )
import Cardano.Ledger.Metadata (Metadatum (..))
import Cardano.Ledger.Plutus.CostModels (emptyCostModels)
import Cardano.Ledger.Plutus.Data (Data (..), hashData, mkInlineDatum)
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..), Prices (..))
import Cardano.Ledger.Plutus.Language (
    Language (..),
    Plutus (..),
    PlutusBinary (..),
 )
import Cardano.Ledger.Shelley.Scripts (
    pattern RequireAllOf,
    pattern RequireAnyOf,
    pattern RequireMOf,
    pattern RequireSignature,
 )
import Cardano.Ledger.State (
    PoolMetadata (..),
    StakePoolParams (..),
    StakePoolRelay (..),
 )
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))

import Cardano.Tx.Build (setMetadata)
import Cardano.Tx.Decode (ConwayTx)

import Fixtures.TxGraph.Helpers (
    TxBuilder (..),
    mkTx,
    stubTxIn,
    stubTxOutMA,
 )
import Fixtures.TxGraph.S01_AmaruTreasurySwap qualified as S01
import Fixtures.TxGraph.S02_AliceBobAda qualified as S02
import Fixtures.TxGraph.S03_MultiAssetTransfer qualified as S03
import Fixtures.TxGraph.S04_MintSpendScriptOverlap qualified as S04
import Fixtures.TxGraph.S05_WithdrawalScriptStake qualified as S05
import Fixtures.TxGraph.S06_StakePoolDelegation qualified as S06
import Fixtures.TxGraph.S07_VoteDelegation qualified as S07
import Fixtures.TxGraph.S08_ContingencyDisburse qualified as S08
import Fixtures.TxGraph.S09_MpfsFactsRequest qualified as S09
import Fixtures.TxGraph.S10_GovernanceTreasuryWithdrawal qualified as S10
import Fixtures.TxGraph.S11_AmaruTreasurySwapReal qualified as S11
import Fixtures.TxGraph.S12BlueprintTyped qualified as S12
import Fixtures.TxGraph.S13BlueprintPassthrough qualified as S13
import Fixtures.TxGraph.S14BlueprintDecodeFail qualified as S14
import Fixtures.TxGraph.S15_AmaruDisburseNetworkCompliance qualified as S15
import Fixtures.TxGraph.S17_AmaruDisburseContingency qualified as S17
import Fixtures.TxGraph.S18_NativeScriptNested qualified as S18
import Fixtures.TxGraph.S19_NativeScriptTimelock qualified as S19
import Fixtures.TxGraph.S21_AuxiliaryData qualified as S21
import Fixtures.TxGraph.S22_IsValidFalse qualified as S22
import Fixtures.TxGraph.S23_CertStakeRegistration qualified as S23
import Fixtures.TxGraph.S24_CertDRepAnchors qualified as S24
import Fixtures.TxGraph.S25_CertPoolParams qualified as S25
import Fixtures.TxGraph.S26_CertCommittee qualified as S26
import Fixtures.TxGraph.S27_CurrentTreasuryValue qualified as S27
import Fixtures.TxGraph.S28_Donation qualified as S28
import Fixtures.TxGraph.S29_GovActionParameterChange qualified as S29
import Fixtures.TxGraph.S30_GovActionUpdateCommittee qualified as S30
import Fixtures.TxGraph.S31_GovActionNewConstitution qualified as S31
import Fixtures.TxGraph.S32_GovActionHardForkInitiation qualified as S32
import Fixtures.TxGraph.S33_MetadataScalarMap qualified as S33
import Fixtures.TxGraph.S34_MetadataFaithful qualified as S34
import Fixtures.TxGraph.S35_MetadataContingency1694 qualified as S35
import Fixtures.TxGraph.S36_MetadataEmptyContainers qualified as S36
import Fixtures.TxGraph.S37_VotingProcedure qualified as S37
import Fixtures.VocabularyGraphs (CaseInputs (..))

-- | The names of the cases, in the order 'recordedCases' gives them.
recordedCaseNames :: IO [String]
recordedCaseNames = map fst <$> recordedCases

{- | Every case, by name. The blueprints of the tx-graph fixtures are read
from their files.
-}
recordedCases :: IO [(String, CaseInputs)]
recordedCases = do
    swap <- blueprintFile "swap-v2-datum"
    swapWrong <- blueprintFile "swap-v2-wrong-shape"
    mpfs <- blueprintFile "mpfs-fact"
    treasury <- blueprintFile "amaru-treasury"
    let swapAt = [(S12.swapScriptHash, swap)]
    pure
        [ ("01-amaru-treasury-swap", (plain S01.tx){caseBlueprints = swapAt})
        , ("02-alice-bob-ada", plain S02.tx)
        , ("03-multi-asset-transfer", plain S03.tx)
        , ("04-mint-spend-script-overlap", plain S04.tx)
        , ("05-withdrawal-script-stake", plain S05.tx)
        , ("06-stake-pool-delegation", plain S06.tx)
        , ("07-vote-delegation", plain S07.tx)
        , ("08-contingency-disburse", plain S08.tx)
        , ("09-mpfs-facts-request", (plain S09.tx){caseBlueprints = mpfsAt mpfs})
        , ("10-governance-treasury-withdrawal", plain S10.tx)
        ,
            ( "11-amaru-treasury-swap-real"
            , (plain S11.tx)
                { caseResolved =
                    Map.singleton
                        (stubTxIn 2)
                        ( stubTxOutMA
                            1_137_000_000_000
                            [(S11.swapUsdmPolicy, S11.swapUsdmName, 2_500_000_000)]
                        )
                }
            )
        , ("12-blueprint-typed", (plain S12.tx){caseBlueprints = swapAt})
        , ("13-blueprint-passthrough", plain S13.tx)
        ,
            ( "14-blueprint-decode-fail"
            , (plain S14.tx){caseBlueprints = [(S14.swapScriptHash, swapWrong)]}
            )
        ,
            ( "15-amaru-disburse-network-compliance"
            , (plain S15.tx)
                { caseResolved =
                    Map.fromList
                        [(txIn, S15.treasuryUtxoEntry) | txIn <- S15.treasuryInputs]
                , caseBlueprints = [(S15.treasuryScriptHash, treasury)]
                }
            )
        ,
            ( "17-amaru-disburse-contingency"
            , (plain S17.tx)
                { caseResolved =
                    Map.singleton S17.treasuryInput S17.treasuryUtxoEntry
                , caseBlueprints = [(S17.treasuryScriptHash, treasury)]
                }
            )
        , ("18-native-script-nested", plain S18.tx)
        , ("19-native-script-timelock", plain S19.tx)
        , ("21-auxiliary-data", plain S21.tx)
        , ("22-isvalid-false", plain S22.tx)
        , ("23-cert-stake-registration", plain S23.tx)
        , ("24-cert-drep-anchors", plain S24.tx)
        , ("25-cert-pool-params", plain S25.tx)
        , ("26-cert-committee", plain S26.tx)
        , ("27-current-treasury-value", plain S27.tx)
        , ("28-donation", plain S28.tx)
        , ("29-govaction-parameter-change", plain S29.tx)
        , ("30-govaction-update-committee", plain S30.tx)
        , ("31-govaction-new-constitution", plain S31.tx)
        , ("32-govaction-hard-fork-initiation", plain S32.tx)
        , ("33-metadata-scalar-map", plain S33.tx)
        , ("34-metadata-faithful", plain S34.tx)
        , ("35-metadata-contingency-1694", plain S35.tx)
        , ("36-metadata-empty-containers", plain S36.tx)
        , ("37-voting-procedure", plain S37.tx)
        , ("inputs-and-outputs", inputsAndOutputs)
        , ("addresses", plain addresses)
        , ("body-fields", plain bodyFields)
        , ("certificates", plain certificates)
        , ("pool-relays", plain poolRelays)
        , ("governance-actions", plain governanceActions)
        , ("votes", plain votes)
        , ("witnesses", witnesses)
        , ("blueprint-data", blueprintData)
        ]
  where
    mpfsAt document =
        [(ScriptHash (hashOf 0x99), document)]

-- | A case with a transaction and nothing else.
plain :: ConwayTx -> CaseInputs
plain tx =
    CaseInputs
        { caseTransaction = tx
        , caseResolved = Map.empty
        , caseDatums = []
        , caseBlueprints = []
        }

blueprintFile :: String -> IO BS.ByteString
blueprintFile name =
    BS.readFile
        ("test/fixtures/tx-graph/blueprints/" <> name <> ".cip57.json")

----------------------------------------------------------------------
-- Throwaway values
----------------------------------------------------------------------

-- | A hash made of one byte, repeated to the length the algorithm has.
hashOf :: forall h a. (HashAlgorithm h) => Int -> Hash h a
hashOf byte =
    fromJust $
        hashFromBytes (BS.replicate 28 (fromIntegral byte))
            `orElse` hashFromBytes (BS.replicate 32 (fromIntegral byte))
  where
    orElse (Just x) _ = Just x
    orElse Nothing y = y

keyHash :: Int -> KeyHash r
keyHash = KeyHash . hashOf

scriptHash :: Int -> ScriptHash
scriptHash = ScriptHash . hashOf

keyCredential :: Int -> Credential r
keyCredential = KeyHashObj . keyHash

scriptCredential :: Int -> Credential r
scriptCredential = ScriptHashObj . scriptHash

txInAt :: Int -> Int -> TxIn
txInAt byte ix =
    TxIn (TxId (unsafeMakeSafeHash (hashOf byte))) (TxIx (fromIntegral ix))

anchorAt :: Int -> Anchor
anchorAt byte =
    Anchor
        ( fromJust
            ( textToUrl
                128
                ( "https://example.invalid/anchor-"
                    <> Text.pack (show byte)
                )
            )
        )
        (unsafeMakeSafeHash (hashOf byte))

enterprise :: Int -> Addr
enterprise byte = Addr Testnet (keyCredential byte) StakeRefNull

scriptAddressOf :: ScriptHash -> Addr
scriptAddressOf script =
    Addr Testnet (ScriptHashObj script) StakeRefNull

rewardAccount :: Network -> Credential r -> AccountAddress
rewardAccount network = \case
    KeyHashObj (KeyHash h) ->
        AccountAddress network (AccountId (KeyHashObj (KeyHash h)))
    ScriptHashObj h ->
        AccountAddress network (AccountId (ScriptHashObj h))

ada :: Integer -> MaryValue
ada n = MaryValue (Coin n) (MultiAsset mempty)

policy :: Int -> PolicyID
policy = PolicyID . scriptHash

assets :: [(Int, [(Text, Integer)])] -> MultiAsset
assets entries =
    MultiAsset $
        Map.fromList
            [ ( policy byte
              , Map.fromList
                    [ (AssetName (SBS.toShort (TextEncoding.encodeUtf8 name)), n)
                    | (name, n) <- names
                    ]
              )
            | (byte, names) <- entries
            ]

datumOf :: Integer -> Data ConwayEra
datumOf = Data . PLC.I

----------------------------------------------------------------------
-- Scripts
----------------------------------------------------------------------

nativeScript :: Script ConwayEra
nativeScript =
    NativeScript $
        RequireMOf 1 $
            StrictSeq.fromList
                [ RequireSignature (keyHash 0x31)
                , RequireAllOf
                    (StrictSeq.fromList [RequireSignature (keyHash 0x32)])
                , RequireAnyOf
                    (StrictSeq.fromList [RequireSignature (keyHash 0x33)])
                ]

plutusScript :: Language -> Script ConwayEra
plutusScript language =
    PlutusScript $ case language of
        PlutusV1 -> fromJust (mkPlutusScript (Plutus @'PlutusV1 binary))
        PlutusV2 -> fromJust (mkPlutusScript (Plutus @'PlutusV2 binary))
        _ -> fromJust (mkPlutusScript (Plutus @'PlutusV3 binary))
  where
    binary = PlutusBinary (SBS.toShort "\x46\x01\x00\x00\x22\x20\x01")

----------------------------------------------------------------------
-- Transactions
----------------------------------------------------------------------

{- | Spent, reference and collateral inputs, resolved and not; every form
of datum and of reference script; the collateral return.
-}
inputsAndOutputs :: CaseInputs
inputsAndOutputs =
    (plain tx)
        { caseResolved =
            Map.fromList
                [
                    ( txInAt 1 0
                    , output (enterprise 0x11) (withAssets 3_000_000)
                        & datumTxOutL .~ mkInlineDatum (PLC.I 1)
                        & referenceScriptTxOutL .~ SJust (plutusScript PlutusV2)
                    )
                ,
                    ( txInAt 2 0
                    , output (enterprise 0x12) (ada 2_000_000)
                        & datumTxOutL .~ DatumHash (hashData witnessed)
                    )
                ,
                    ( txInAt 3 0
                    , output (enterprise 0x13) (ada 2_000_000)
                        & datumTxOutL .~ DatumHash (hashData fromProducer)
                    )
                , (txInAt 5 0, output (enterprise 0x14) (ada 2_000_000))
                ,
                    ( txInAt 6 0
                    , output (enterprise 0x15) (withAssets 2_000_000)
                        & datumTxOutL .~ mkInlineDatum (PLC.I 6)
                    )
                ,
                    ( txInAt 8 0
                    , output (enterprise 0x16) (ada 2_000_000)
                        & datumTxOutL .~ DatumHash (hashData fromProducer)
                    )
                , (txInAt 9 0, output (enterprise 0x17) (withAssets 5_000_000))
                ]
        , caseDatums = [fromProducer]
        }
  where
    witnessed = datumOf 2
    fromProducer = datumOf 3
    output = mkBasicTxOut @ConwayEra
    withAssets n =
        MaryValue
            (Coin n)
            (assets [(0x21, [("first", 5), ("second", 7)]), (0x22, [("", 1)])])
    tx =
        mkBasicTx mkBasicTxBody
            & bodyTxL . inputsTxBodyL
                .~ Set.fromList [txInAt k 0 | k <- [1 .. 5]]
            & bodyTxL . referenceInputsTxBodyL
                .~ Set.fromList [txInAt 6 0, txInAt 7 0, txInAt 8 0]
            & bodyTxL . collateralInputsTxBodyL
                .~ Set.fromList [txInAt 9 0, txInAt 10 0]
            & bodyTxL . outputsTxBodyL
                .~ StrictSeq.fromList
                    [ output (enterprise 0x18) (withAssets 2_000_000)
                        & datumTxOutL .~ DatumHash (hashData witnessed)
                    , output (enterprise 0x19) (ada 2_000_000)
                        & datumTxOutL .~ mkInlineDatum (PLC.I 4)
                        & referenceScriptTxOutL .~ SJust (plutusScript PlutusV1)
                    , output (enterprise 0x1a) (ada 2_000_000)
                        & referenceScriptTxOutL .~ SJust (plutusScript PlutusV3)
                    , output (enterprise 0x1d) (ada 2_000_000)
                        & referenceScriptTxOutL .~ SJust (plutusScript PlutusV2)
                    , output (enterprise 0x1b) (ada 2_000_000)
                        & referenceScriptTxOutL .~ SJust nativeScript
                    ]
            & bodyTxL . collateralReturnTxBodyL
                .~ SJust
                    ( output (enterprise 0x1c) (withAssets 1_000_000)
                        & datumTxOutL .~ mkInlineDatum (PLC.I 5)
                        & referenceScriptTxOutL .~ SJust nativeScript
                    )
            & bodyTxL . totalCollateralTxBodyL .~ SJust (Coin 4_000_000)
            & witsTxL . datsTxWitsL
                .~ TxDats (Map.singleton (hashData witnessed) witnessed)

-- | Each kind of credential and of stake reference, on both networks.
addresses :: ConwayTx
addresses =
    mkBasicTx mkBasicTxBody
        & bodyTxL . outputsTxBodyL
            .~ StrictSeq.fromList
                [ mkBasicTxOut address (ada 2_000_000)
                | address <-
                    [ enterprise 0x41
                    , Addr Testnet (keyCredential 0x41) (StakeRefBase (keyCredential 0x42))
                    , Addr Mainnet (scriptCredential 0x43) (StakeRefBase (scriptCredential 0x44))
                    , Addr
                        Testnet
                        (scriptCredential 0x45)
                        (StakeRefPtr (Ptr (SlotNo32 2_498_243) (TxIx 27) (CertIx 3)))
                    ]
                ]

{- | The fields of a body that no other case writes: validity, network,
treasury, donation, metadata of every kind, hashes, signers, withdrawals
and mints.
-}
bodyFields :: ConwayTx
bodyFields =
    metadata
        & bodyTxL . feeTxBodyL .~ Coin 170_000
        & bodyTxL . vldtTxBodyL
            .~ ValidityInterval (SJust (SlotNo 100)) (SJust (SlotNo 200))
        & bodyTxL . networkIdTxBodyL .~ SJust Mainnet
        & bodyTxL . currentTreasuryValueTxBodyL .~ SJust (Coin 9_000_000)
        & bodyTxL . treasuryDonationTxBodyL .~ Coin 1_000_000
        & bodyTxL . scriptIntegrityHashTxBodyL
            .~ SJust (unsafeMakeSafeHash (hashOf 0x51))
        & bodyTxL . auxDataHashTxBodyL
            .~ SJust (TxAuxDataHash (unsafeMakeSafeHash (hashOf 0x52)))
        & bodyTxL . reqSignerHashesTxBodyL
            .~ Set.fromList [keyHash 0x53, keyHash 0x54]
        & bodyTxL . withdrawalsTxBodyL
            .~ Withdrawals
                ( Map.fromList
                    [ (rewardAccount Testnet (keyCredential @Witness 0x55), Coin 1)
                    , (rewardAccount Mainnet (scriptCredential @Witness 0x56), Coin 2)
                    ]
                )
        & bodyTxL . mintTxBodyL .~ assets [(0x57, [("minted", 3), ("burnt", -3)])]
        & isValidTxL .~ IsValid False
  where
    metadata =
        mkTx . TxBuilder $
            setMetadata
                674
                ( Map
                    [ (S "text", S "value")
                    , (I 1, List [I 2, B "bytes", List [], Map []])
                    , (B "key", Map [(I 3, S "nested")])
                    ]
                )

-- | Every certificate the walker tells apart.
certificates :: ConwayTx
certificates =
    mkBasicTx mkBasicTxBody
        & bodyTxL . certsTxBodyL .~ StrictSeq.fromList certs
  where
    keyStake = keyCredential 0x61
    scriptStake = scriptCredential 0x62
    pool = keyHash 0x63
    dreps =
        [ DRepKeyHash (keyHash 0x64)
        , DRepScriptHash (scriptHash 0x65)
        , DRepAlwaysAbstain
        , DRepAlwaysNoConfidence
        ]
    certs :: [TxCert ConwayEra]
    certs =
        [ RegTxCert keyStake
        , UnRegTxCert scriptStake
        , RegDepositTxCert scriptStake (Coin 2_000_000)
        , UnRegDepositTxCert keyStake (Coin 2_000_000)
        , DelegStakeTxCert keyStake pool
        , DelegStakeTxCert scriptStake pool
        , DelegTxCert keyStake (DelegStakeVote pool DRepAlwaysAbstain)
        , RegDepositDelegTxCert keyStake (DelegStake pool) (Coin 1)
        , RegDepositDelegTxCert scriptStake (DelegStake pool) (Coin 2)
        ]
            <> [DelegTxCert keyStake (DelegVote drep) | drep <- dreps]
            <> [ RegDepositDelegTxCert keyStake (DelegVote drep) (Coin 3)
               | drep <- dreps
               ]
            <> [ RegDepositDelegTxCert
                scriptStake
                (DelegStakeVote pool drep)
                (Coin 4)
               | drep <- dreps
               ]
            <> [ RegDRepTxCert (keyCredential 0x66) (Coin 500) (SJust (anchorAt 0x67))
               , RegDRepTxCert (scriptCredential 0x68) (Coin 500) SNothing
               , UnRegDRepTxCert (keyCredential 0x66) (Coin 500)
               , UnRegDRepTxCert (scriptCredential 0x68) (Coin 500)
               , UpdateDRepTxCert (keyCredential 0x66) (SJust (anchorAt 0x69))
               , UpdateDRepTxCert (scriptCredential 0x68) SNothing
               , AuthCommitteeHotKeyTxCert (keyCredential 0x6a) (keyCredential 0x6b)
               , AuthCommitteeHotKeyTxCert
                    (scriptCredential 0x6c)
                    (scriptCredential 0x6d)
               , ResignCommitteeColdTxCert (keyCredential 0x6a) (SJust (anchorAt 0x6e))
               , ResignCommitteeColdTxCert (scriptCredential 0x6c) SNothing
               ]

-- | A pool registration with every form of relay, and one with no metadata.
poolRelays :: ConwayTx
poolRelays =
    mkBasicTx mkBasicTxBody
        & bodyTxL . certsTxBodyL
            .~ StrictSeq.fromList
                [ RegPoolTxCert (params 0x71 (SJust metadata) relays)
                , RegPoolTxCert (params 0x72 SNothing [])
                , RetirePoolTxCert (keyHash 0x71) (EpochNo 500)
                ]
  where
    params byte meta listed =
        StakePoolParams
            { sppId = keyHash byte
            , sppVrf = VRFVerKeyHash (hashOf 0x73)
            , sppPledge = Coin 1
            , sppCost = Coin 2
            , sppMargin = fraction 0.25
            , sppAccountAddress = rewardAccount Testnet (scriptCredential @Witness 0x74)
            , sppOwners = Set.fromList [keyHash 0x75]
            , sppRelays = StrictSeq.fromList listed
            , sppMetadata = meta
            }
    metadata =
        PoolMetadata
            (fromJust (textToUrl 128 "https://example.invalid/pool.json"))
            (byteArrayFromShortByteString (SBS.toShort (BS.replicate 32 0x76)))
    dns = fromJust (textToDns 128 "relay.example.invalid")
    relays =
        [ SingleHostAddr
            (SJust (Port 3001))
            (SJust "192.0.2.1")
            (SJust "2001:db8::1")
        , SingleHostAddr SNothing SNothing SNothing
        , SingleHostName SNothing dns
        , SingleHostName (SJust (Port 3002)) dns
        , MultiHostName dns
        ]

fraction :: (BoundedRational r) => Rational -> r
fraction = fromJust . boundRational

-- | Every governance action, with every parameter of an update.
governanceActions :: ConwayTx
governanceActions =
    mkBasicTx mkBasicTxBody
        & bodyTxL . proposalProceduresTxBodyL
            .~ OSet.fromList
                [ ProposalProcedure
                    (Coin 100_000)
                    (rewardAccount Testnet (keyCredential @Witness byte))
                    action
                    (anchorAt byte)
                | (byte, action) <- zip [0x81 ..] actions
                ]
  where
    previous :: GovPurposeId p
    previous = GovPurposeId (GovActionId (TxId (unsafeMakeSafeHash (hashOf 0x80))) (GovActionIx 1))
    actions =
        [ ParameterChange (SJust previous) everyParameter (SJust (scriptHash 0x90))
        , ParameterChange SNothing emptyPParamsUpdate SNothing
        , HardForkInitiation (SJust previous) (ProtVer (natVersion @11) 0)
        , TreasuryWithdrawals
            ( Map.fromList
                [ (rewardAccount Testnet (keyCredential @Witness 0x91), Coin 5)
                , (rewardAccount Testnet (scriptCredential @Witness 0x92), Coin 6)
                ]
            )
            (SJust (scriptHash 0x93))
        , NoConfidence (SJust previous)
        , UpdateCommittee
            (SJust previous)
            (Set.fromList [keyCredential 0x94, scriptCredential 0x95])
            ( Map.fromList
                [ (keyCredential 0x96, EpochNo 10)
                , (scriptCredential 0x97, EpochNo 11)
                ]
            )
            (fraction 0.5)
        , NewConstitution
            (SJust previous)
            (Constitution (anchorAt 0x98) (SJust (scriptHash 0x99)))
        , NewConstitution SNothing (Constitution (anchorAt 0x9a) SNothing)
        , InfoAction
        ]

everyParameter :: PParamsUpdate ConwayEra
everyParameter =
    emptyPParamsUpdate
        & ppuTxFeePerByteL .~ SJust (CoinPerByte (compact 44))
        & ppuTxFeeFixedL .~ SJust (Coin 155_381)
        & ppuMaxBBSizeL .~ SJust 90_112
        & ppuMaxTxSizeL .~ SJust 16_384
        & ppuMaxBHSizeL .~ SJust 1_100
        & ppuKeyDepositL .~ SJust (Coin 2_000_000)
        & ppuPoolDepositL .~ SJust (Coin 500_000_000)
        & ppuEMaxL .~ SJust (EpochInterval 18)
        & ppuNOptL .~ SJust 500
        & ppuA0L .~ SJust (fraction 0.3)
        & ppuRhoL .~ SJust (fraction 0.003)
        & ppuTauL .~ SJust (fraction 0.2)
        & ppuMinPoolCostL .~ SJust (Coin 170_000_000)
        & ppuCoinsPerUTxOByteL .~ SJust (CoinPerByte (compact 4_310))
        & ppuCostModelsL .~ SJust emptyCostModels
        & ppuPricesL .~ SJust (Prices (fraction 0.0577) (fraction 0.0000721))
        & ppuMaxTxExUnitsL .~ SJust (ExUnits 14_000_000 10_000_000_000)
        & ppuMaxBlockExUnitsL .~ SJust (ExUnits 62_000_000 20_000_000_000)
        & ppuMaxValSizeL .~ SJust 5_000
        & ppuCollateralPercentageL .~ SJust 150
        & ppuMaxCollateralInputsL .~ SJust 3
        & ppuPoolVotingThresholdsL
            .~ SJust
                ( PoolVotingThresholds
                    (fraction 0.51)
                    (fraction 0.52)
                    (fraction 0.53)
                    (fraction 0.54)
                    (fraction 0.55)
                )
        & ppuDRepVotingThresholdsL
            .~ SJust
                ( DRepVotingThresholds
                    (fraction 0.61)
                    (fraction 0.62)
                    (fraction 0.63)
                    (fraction 0.64)
                    (fraction 0.65)
                    (fraction 0.66)
                    (fraction 0.67)
                    (fraction 0.68)
                    (fraction 0.69)
                    (fraction 0.70)
                )
        & ppuCommitteeMinSizeL .~ SJust 7
        & ppuCommitteeMaxTermLengthL .~ SJust (EpochInterval 146)
        & ppuGovActionLifetimeL .~ SJust (EpochInterval 6)
        & ppuGovActionDepositL .~ SJust (Coin 100_000_000_000)
        & ppuDRepDepositL .~ SJust (Coin 500_000_000)
        & ppuDRepActivityL .~ SJust (EpochInterval 20)
        & ppuMinFeeRefScriptCostPerByteL .~ SJust (fraction 15)
  where
    compact n = fromJust (toCompact (Coin n))

-- | Every kind of voter and every verdict.
votes :: ConwayTx
votes =
    mkBasicTx mkBasicTxBody
        & bodyTxL . votingProceduresTxBodyL
            .~ VotingProcedures
                ( Map.fromList
                    [ (voter, Map.fromList ballot)
                    | (voter, ballot) <- ballots
                    ]
                )
  where
    action byte ix =
        GovActionId
            (TxId (unsafeMakeSafeHash (hashOf byte)))
            (GovActionIx ix)
    yes = VotingProcedure VoteYes (SJust (anchorAt 0xa0))
    no = VotingProcedure VoteNo SNothing
    abstain = VotingProcedure Abstain SNothing
    ballots =
        [ (DRepVoter (keyCredential 0xa1), [(action 0xa9 0, yes), (action 0xa9 1, no)])
        , (DRepVoter (scriptCredential 0xa2), [(action 0xa9 0, abstain)])
        , (StakePoolVoter (keyHash 0xa3), [(action 0xa9 0, yes)])
        , (CommitteeVoter (keyCredential 0xa4), [(action 0xa9 0, no)])
        , (CommitteeVoter (scriptCredential 0xa5), [(action 0xa9 0, abstain)])
        ]

{- | A redeemer at every purpose, each form of witness, and the body items
the redeemers point at.
-}
witnesses :: CaseInputs
witnesses =
    (plain signed)
        { caseResolved =
            Map.singleton
                (txInAt 0xb1 0)
                ( mkBasicTxOut
                    (scriptAddressOf (scriptHash 0xb2))
                    (ada 2_000_000)
                )
        }
  where
    datum = datumOf 0xb0
    body =
        mkBasicTx mkBasicTxBody
            & bodyTxL . inputsTxBodyL .~ Set.singleton (txInAt 0xb1 0)
            & bodyTxL . mintTxBodyL .~ assets [(0xb3, [("minted", 1)])]
            & bodyTxL . certsTxBodyL
                .~ StrictSeq.fromList
                    [DelegStakeTxCert (scriptCredential 0xb4) (keyHash 0xb5)]
            & bodyTxL . withdrawalsTxBodyL
                .~ Withdrawals
                    ( Map.singleton
                        (rewardAccount Testnet (scriptCredential @Witness 0xb6))
                        (Coin 1)
                    )
            & bodyTxL . votingProceduresTxBodyL
                .~ VotingProcedures
                    ( Map.singleton
                        (DRepVoter (scriptCredential 0xb7))
                        ( Map.singleton
                            (GovActionId (TxId (unsafeMakeSafeHash (hashOf 0xb8))) (GovActionIx 0))
                            (VotingProcedure VoteYes SNothing)
                        )
                    )
            & bodyTxL . proposalProceduresTxBodyL
                .~ OSet.fromList
                    [ ProposalProcedure
                        (Coin 1)
                        (rewardAccount Testnet (keyCredential @Witness 0xb9))
                        InfoAction
                        (anchorAt 0xba)
                    ]
    redeemers =
        Redeemers $
            Map.fromList
                [ (purpose, (datumOf n, ExUnits 1000 2000))
                | (n, purpose) <-
                    zip
                        [1 ..]
                        [ ConwaySpending (AsIx 0)
                        , ConwayMinting (AsIx 0)
                        , ConwayCertifying (AsIx 0)
                        , ConwayRewarding (AsIx 0)
                        , ConwayVoting (AsIx 0)
                        , ConwayProposing (AsIx 0)
                        ]
                ]
    scripts =
        Map.fromList
            [ (hashScript script, script)
            | script <-
                [ nativeScript
                , plutusScript PlutusV1
                , plutusScript PlutusV2
                , plutusScript PlutusV3
                ]
            ]
    signingKey :: Int -> SignKeyDSIGN Ed25519DSIGN
    signingKey byte =
        genKeyDSIGN (mkSeedFromBytes (BS.replicate 32 (fromIntegral byte)))
    bodyHash = extractHash (hashAnnotated (body ^. bodyTxL))
    keyWitness byte =
        let key = signingKey byte
         in WitVKey
                (VKey (deriveVerKeyDSIGN key))
                (signedDSIGN @Ed25519DSIGN () bodyHash key)
    bootstrapWitness =
        let key = signingKey 0xc3
         in BootstrapWitness
                (VKey (deriveVerKeyDSIGN key))
                (signedDSIGN @Ed25519DSIGN () bodyHash key)
                (ChainCode (BS.replicate 32 0xc4))
                "\xa0"
    signed =
        body
            & witsTxL . rdmrsTxWitsL .~ redeemers
            & witsTxL . datsTxWitsL
                .~ TxDats (Map.singleton (hashData datum) datum)
            & witsTxL . scriptTxWitsL .~ scripts
            & witsTxL . addrTxWitsL
                .~ Set.fromList [keyWitness 0xc1, keyWitness 0xc2]
            & witsTxL . bootAddrTxWitsL
                .~ Set.singleton bootstrapWitness

{- | Data a blueprint types: every shape of field, on inline datums,
witnessed datums and redeemers, with data that does not decode and data
with no blueprint.
-}
blueprintData :: CaseInputs
blueprintData =
    (plain tx)
        { caseResolved =
            Map.fromList
                [ (txInAt 0xd1 0, scriptOutput typed (mkInlineDatum order))
                , (txInAt 0xd1 1, scriptOutput untyped (mkInlineDatum order))
                , (txInAt 0xd1 2, scriptOutput untitled (mkInlineDatum go))
                ]
        , caseBlueprints =
            [ (typed, LBS.toStrict orderBlueprint)
            , (untitled, fieldsBlueprint "\"title\": \"fallback.spend\",")
            , (nameless, fieldsBlueprint "")
            , (dangling, danglingBlueprint)
            ]
        }
  where
    typed = scriptHash 0xd2
    untyped = scriptHash 0xd3
    untitled = scriptHash 0xd6
    nameless = scriptHash 0xd7
    dangling = scriptHash 0xd8
    order =
        PLC.Constr
            0
            [ PLC.I 5
            , PLC.B (BS.replicate 28 0xd4)
            , PLC.Constr 0 [PLC.I 6]
            , PLC.Map
                [ (PLC.B "usd", PLC.I 7)
                , (PLC.B "eur", PLC.I 8)
                ]
            , PLC.List [PLC.I 9, PLC.I 10]
            , PLC.Map []
            , PLC.List [PLC.I 11, PLC.B "pair"]
            ]
    wrong = PLC.I 12
    witnessed = Data order :: Data ConwayEra
    scriptOutput script datum =
        mkBasicTxOut (scriptAddressOf script) (ada 2_000_000)
            & datumTxOutL .~ datum
    policyId = PolicyID typed
    tx =
        mkBasicTx mkBasicTxBody
            & bodyTxL . inputsTxBodyL
                .~ Set.fromList [txInAt 0xd1 0, txInAt 0xd1 1, txInAt 0xd1 2]
            & bodyTxL . mintTxBodyL
                .~ MultiAsset
                    (Map.singleton policyId (Map.singleton (AssetName "x") 1))
            & bodyTxL . certsTxBodyL
                .~ StrictSeq.fromList
                    [DelegStakeTxCert (ScriptHashObj typed) (keyHash 0xd5)]
            & bodyTxL . withdrawalsTxBodyL
                .~ Withdrawals
                    ( Map.singleton
                        (AccountAddress Testnet (AccountId (ScriptHashObj typed)))
                        (Coin 1)
                    )
            & bodyTxL . outputsTxBodyL
                .~ StrictSeq.fromList
                    [ scriptOutput typed (mkInlineDatum order)
                    , scriptOutput typed (mkInlineDatum wrong)
                    , scriptOutput untyped (mkInlineDatum order)
                    , scriptOutput typed (DatumHash (hashData witnessed))
                    , scriptOutput untitled (mkInlineDatum go)
                    , scriptOutput nameless (mkInlineDatum go)
                    , scriptOutput dangling (mkInlineDatum go)
                    ]
            & witsTxL . datsTxWitsL
                .~ TxDats (Map.singleton (hashData witnessed) witnessed)
            & witsTxL . rdmrsTxWitsL
                .~ Redeemers
                    ( Map.fromList
                        [ (purpose, (Data redeemer, ExUnits 1 1))
                        | (purpose, redeemer) <-
                            [ (ConwaySpending (AsIx 0), go)
                            , (ConwaySpending (AsIx 1), go)
                            , (ConwaySpending (AsIx 2), go)
                            , (ConwayMinting (AsIx 0), wrong)
                            , (ConwayCertifying (AsIx 0), go)
                            , (ConwayRewarding (AsIx 0), go)
                            ]
                        ]
                    )
    go = PLC.Constr 0 [PLC.I 13]

-- | A blueprint typing the data of 'blueprintData'.
orderBlueprint :: LBS.ByteString
orderBlueprint =
    LBS.fromStrict . TextEncoding.encodeUtf8 . Text.unlines $
        [ "{ \"preamble\": {\"title\": \"recorded\", \"version\": \"0\", \"plutusVersion\": \"v3\"},"
        , "  \"validators\": [{\"title\": \"recorded.spend\","
        , "    \"datum\": {\"title\": \"order\", \"schema\": {\"$ref\": \"#/definitions/Order\"}},"
        , "    \"redeemer\": {\"title\": \"go\", \"schema\": {\"$ref\": \"#/definitions/Go\"}}}],"
        , "  \"definitions\": {"
        , "    \"Go\": {\"title\": \"Go\", \"dataType\": \"constructor\", \"index\": 0, \"fields\": ["
        , "      {\"title\": \"amount\", \"dataType\": \"integer\"}]},"
        , "    \"Order\": {\"title\": \"Order\", \"dataType\": \"constructor\", \"index\": 0, \"fields\": ["
        , "      {\"title\": \"amount\", \"dataType\": \"integer\"},"
        , "      {\"title\": \"owner\", \"dataType\": \"bytes\"},"
        , "      {\"title\": \"inner\", \"dataType\": \"constructor\", \"index\": 0, \"fields\": ["
        , "        {\"title\": \"n\", \"dataType\": \"integer\"}]},"
        , "      {\"title\": \"prices\", \"dataType\": \"map\", \"keys\": {\"dataType\": \"bytes\"}, \"values\": {\"dataType\": \"integer\"}},"
        , "      {\"title\": \"steps\", \"dataType\": \"list\", \"items\": {\"dataType\": \"integer\"}},"
        , "      {\"title\": \"none\", \"dataType\": \"map\", \"keys\": {\"dataType\": \"bytes\"}, \"values\": {\"dataType\": \"integer\"}},"
        , "      {\"title\": \"pair\", \"dataType\": \"list\", \"items\": [{\"dataType\": \"integer\"}, {\"dataType\": \"bytes\"}]}]}"
        , "  }"
        , "}"
        ]

{- | A blueprint whose datum schema has no title, so that the validator's
title names the fields, or a fallback when it has none. It declares no
redeemer.
-}
fieldsBlueprint :: Text -> BS.ByteString
fieldsBlueprint validatorTitle =
    TextEncoding.encodeUtf8 . Text.unlines $
        [ "{ \"preamble\": {\"title\": \"untitled\", \"version\": \"0\", \"plutusVersion\": \"v3\"},"
        , "  \"validators\": [{" <> validatorTitle
        , "    \"datum\": {\"schema\": {\"dataType\": \"constructor\", \"index\": 0, \"fields\": ["
        , "      {\"title\": \"amount\", \"dataType\": \"integer\"}]}}}]"
        , "}"
        ]

-- | A blueprint whose datum schema names a definition it does not have.
danglingBlueprint :: BS.ByteString
danglingBlueprint =
    TextEncoding.encodeUtf8 . Text.unlines $
        [ "{ \"preamble\": {\"title\": \"dangling\", \"version\": \"0\", \"plutusVersion\": \"v3\"},"
        , "  \"validators\": [{\"title\": \"dangling.spend\","
        , "    \"datum\": {\"schema\": {\"$ref\": \"#/definitions/Missing\"}}}],"
        , "  \"definitions\": {}"
        , "}"
        ]
