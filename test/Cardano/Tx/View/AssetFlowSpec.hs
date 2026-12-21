{- |
Module      : Cardano.Tx.View.AssetFlowSpec
Description : tx-view --view asset-flow over emitted transaction graphs.
License     : Apache-2.0

The graphs are produced by the emitter and the rules loader, and the
view is run through the @tx-view@ executable. Each expectation is the
whole output, built from the ledger values of the transaction and of
the operator-supplied UTxO, never from the view's own output.

Row format, one row per line, tab-separated:

@
kind  tx  ref  asset  label  quantity  party  trust
@
-}
module Cardano.Tx.View.AssetFlowSpec (spec) where

import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Base16 qualified as Base16
import Data.ByteString.Char8 qualified as BS8
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.List (nub)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.OSet.Strict qualified as OSet
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Data.Word (Word16)
import System.Directory (findExecutable)
import System.Environment (lookupEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO (hClose)
import System.IO.Temp (withSystemTempDirectory)
import System.Process (
    CreateProcess (..),
    StdStream (..),
    proc,
    waitForProcess,
    withCreateProcess,
 )
import Test.Hspec (
    Spec,
    describe,
    expectationFailure,
    it,
    runIO,
    shouldBe,
    shouldNotBe,
    shouldSatisfy,
 )

import Codec.Binary.Bech32 qualified as Bech32
import Lens.Micro ((&), (.~), (^.))

import Cardano.Crypto.Hash (Hash, hashFromStringAsHex, hashToBytes)
import Cardano.Ledger.Address (
    AccountAddress (..),
    AccountId (..),
    Addr (..),
    Withdrawals (..),
    serialiseAddr,
 )
import Cardano.Ledger.Api.Tx (bodyTxL, mkBasicTx)
import Cardano.Ledger.Api.Tx.Body (
    certsTxBodyL,
    feeTxBodyL,
    inputsTxBodyL,
    mintTxBodyL,
    mkBasicTxBody,
    outputsTxBodyL,
    proposalProceduresTxBodyL,
    treasuryDonationTxBodyL,
    withdrawalsTxBodyL,
 )
import Cardano.Ledger.Api.Tx.Cert (
    Delegatee (..),
    pattern DelegTxCert,
    pattern RegPoolTxCert,
    pattern RegTxCert,
    pattern RetirePoolTxCert,
    pattern UnRegTxCert,
 )
import Cardano.Ledger.Api.Tx.Out (TxOut, datumTxOutL, mkBasicTxOut)
import Cardano.Ledger.BaseTypes (
    CertIx (..),
    Network (..),
    StrictMaybe (SJust, SNothing),
    TxIx (..),
    textToUrl,
 )
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Governance (
    Anchor (..),
    GovAction (InfoAction),
    ProposalProcedure (..),
 )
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
import Cardano.Ledger.Core (TxCert)
import Cardano.Ledger.Credential (
    Credential (..),
    Ptr (..),
    SlotNo32 (..),
    StakeReference (..),
 )
import Cardano.Ledger.DRep (DRep (..))
import Cardano.Ledger.Hashes (
    ADDRHASH,
    HASH,
    KeyHash (..),
    ScriptHash (..),
    extractHash,
    hashAnnotated,
    unsafeMakeSafeHash,
 )
import Cardano.Ledger.Keys (KeyRole (..))
import Cardano.Ledger.Mary.Value (
    AssetName (..),
    MaryValue (..),
    MultiAsset (..),
    PolicyID (..),
 )
import Cardano.Ledger.Plutus.Data (mkInlineDatum)
import Cardano.Ledger.TxIn (TxIn)
import PlutusCore.Data qualified as PLC

import Cardano.Tx.Blueprint (
    Blueprint (..),
    BlueprintArgument (..),
    BlueprintPreamble (..),
    BlueprintSchema (..),
    BlueprintSchemaKind (..),
    BlueprintValidator (..),
 )
import Cardano.Tx.Decode (ConwayTx, decodeBech32Address)
import Cardano.Tx.Graph.Emit (
    EmitFormat (..),
    EmittedGraph (..),
    ResolvedUTxO,
    emit,
    serialize,
    serializeLatticeTurtle,
 )
import Cardano.Tx.Graph.Rules.Load (
    RulesLoadResult (..),
    loadRulesFile,
 )
import Cardano.Tx.Graph.Rules.Load.Types (EntityDecl)
import Fixtures.TxGraph.Helpers (stubRewardAccount, stubTxIn)
import Fixtures.TxGraph.S25_CertPoolParams qualified as PoolFixture

spec :: Spec
spec = describe "Cardano.Tx.View — asset-flow projection" $ do
    mExe <- runIO locateTxView
    case mExe of
        Nothing ->
            it "tx-view executable is on PATH or pointed at by TX_VIEW_EXE" $
                expectationFailure
                    "tx-view is neither on PATH nor pointed at by TX_VIEW_EXE"
        Just exe -> do
            rowsSpec exe
            selectionSpec exe
            labelSpec exe
            destinationSpec exe
            donationSpec exe
            depositSpec exe
            mismatchedDatumSpec exe

----------------------------------------------------------------------
-- Rows
----------------------------------------------------------------------

rowsSpec :: FilePath -> Spec
rowsSpec exe =
    describe "rows of one transaction" $ do
        it "lists fee, inputs, outputs, mints and withdrawals" $ do
            (entities, overlay) <- loadRules rulesYaml
            let graph = turtle overlay (emitted entities utxoA txA)
            (code, out, err) <- runView exe graph []
            err `shouldBe` BS.empty
            code `shouldBe` ExitSuccess
            lines' out `shouldBe` rowsA

        it "selecting the only transaction changes nothing" $ do
            (entities, overlay) <- loadRules rulesYaml
            let graph = turtle overlay (emitted entities utxoA txA)
            (code, out, _) <- runView exe graph ["--tx", txIdOf txA]
            code `shouldBe` ExitSuccess
            lines' out `shouldBe` rowsA

        it "shows every input as unresolved when no UTxO is supplied" $ do
            (entities, overlay) <- loadRules rulesYaml
            let graph = turtle overlay (emitted entities Map.empty txA)
            (code, out, _) <- runView exe graph []
            code `shouldBe` ExitSuccess
            filter ("input\t" `Text.isPrefixOf`) (lines' out)
                `shouldBe` [ unresolvedRow txA (stubTxIn 1)
                           , unresolvedRow txA (stubTxIn 2)
                           ]

----------------------------------------------------------------------
-- Selection
----------------------------------------------------------------------

selectionSpec :: FilePath -> Spec
selectionSpec exe =
    describe "transaction selection" $ do
        it "renders only the chosen transaction of a merged graph" $ do
            graph <- lattice
            (codeA, outA, _) <- runView exe graph ["--tx", txIdOf txA]
            (codeB, outB, _) <- runView exe graph ["--tx", txIdOf txB]
            (codeA, codeB) `shouldBe` (ExitSuccess, ExitSuccess)
            lines' outA `shouldBe` rowsA
            lines' outB `shouldBe` rowsB

        it "refuses a merged graph with no selection, naming the ids" $ do
            graph <- lattice
            refusal <- runView exe graph []
            refusedNaming refusal [txIdOf txA, txIdOf txB]

        it "refuses an id that is not in the graph" $ do
            graph <- lattice
            let absent = replicate 64 '0'
            refusal <- runView exe graph ["--tx", absent]
            refusedNaming refusal [absent]

        it "refuses a selection that is not 64 lowercase hex digits" $ do
            graph <- lattice
            mapM_
                ( \bad -> do
                    refusal <- runView exe graph ["--tx", bad]
                    refusedNaming refusal [bad]
                )
                [ "abc"
                , replicate 63 'a'
                , replicate 65 'a'
                , replicate 64 'A'
                , replicate 64 'g'
                ]

        it "refuses a graph with no transaction" $ do
            refusal <- runView exe emptyGraph []
            refusedNaming refusal ["transaction"]

        it "refuses --tx with a view that does not select" $ do
            graph <- lattice
            refusal <-
                runExeOn
                    exe
                    graph
                    ["--view", "cli-tree", "--tx", txIdOf txA]
            refusedNaming refusal ["--tx"]
  where
    lattice = do
        (entities, overlay) <- loadRules rulesYaml
        pure $
            serializeLatticeTurtle
                "asset-flow"
                overlay
                [ (Text.pack (txIdOf txA), emitted entities utxoA txA)
                , (Text.pack (txIdOf txB), emitted entities utxoA txB)
                ]
    emptyGraph =
        BS8.pack
            "@prefix cardano: \
            \<https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#> .\n"

refusedNaming :: (ExitCode, ByteString, ByteString) -> [String] -> IO ()
refusedNaming (code, out, err) names = do
    code `shouldNotBe` ExitSuccess
    out `shouldBe` BS.empty
    BS8.count '\n' err `shouldBe` 1
    mapM_
        (\name -> err `shouldSatisfy` BS.isInfixOf (BS8.pack name))
        names

----------------------------------------------------------------------
-- Labels
----------------------------------------------------------------------

labelSpec :: FilePath -> Spec
labelSpec exe =
    it "a label cannot add fields or rows" $ do
        (entities, overlay) <- loadRules hostileRulesYaml
        let graph = turtle overlay (emitted entities utxoA txA)
        (code, out, _) <- runView exe graph []
        code `shouldBe` ExitSuccess
        length (lines' out) `shouldBe` length rowsA
        map (length . Text.splitOn "\t") (lines' out)
            `shouldBe` replicate (length rowsA) 8

----------------------------------------------------------------------
-- The two transactions
----------------------------------------------------------------------

{- | Spends two outputs, one of which the operator resolves; pays the
labelled address a native asset and another address ada; mints one
asset and burns another; withdraws from two reward accounts.
-}
txA :: ConwayTx
txA =
    mkBasicTx mkBasicTxBody
        & bodyTxL . inputsTxBodyL
            .~ Set.fromList [stubTxIn 2, stubTxIn 1]
        & bodyTxL . outputsTxBodyL
            .~ StrictSeq.fromList
                [ txOut aliceAddr 2_000_000 [(usdmPolicy, usdmName, 5)]
                , txOut bobAddr 1_000_000 []
                ]
        & bodyTxL . feeTxBodyL .~ Coin 170_000
        & bodyTxL . mintTxBodyL
            .~ multiAsset
                [(usdmPolicy, usdmName, 100), (memePolicy, memeName, -7)]
        & bodyTxL . withdrawalsTxBodyL
            .~ Withdrawals
                ( Map.fromList
                    [ (stubRewardAccount 7, Coin 50)
                    , (aliceRewardAccount, Coin 60)
                    ]
                )

txB :: ConwayTx
txB =
    mkBasicTx mkBasicTxBody
        & bodyTxL . inputsTxBodyL .~ Set.fromList [stubTxIn 2]
        & bodyTxL . outputsTxBodyL
            .~ StrictSeq.fromList [txOut bobAddr 3_333_333 []]
        & bodyTxL . feeTxBodyL .~ Coin 180_000

-- | The operator resolves the second input only.
utxoA :: ResolvedUTxO
utxoA =
    Map.singleton
        (stubTxIn 2)
        (txOut aliceAddr 9_000_000 [(usdmPolicy, usdmName, 42)])

rowsA :: [Text]
rowsA =
    [ feeRow txA 170_000
    , unresolvedRow txA (stubTxIn 1)
    , inputRow txA (stubTxIn 2) "ada" "-" 9_000_000
    , inputRow txA (stubTxIn 2) usdmId "usdm" 42
    , row txA ["output", "0", "ada", "-", "2000000", aliceParty]
    , row txA ["output", "0", usdmId, "usdm", "5", aliceParty]
    , row txA ["output", "1", "ada", "-", "1000000", address bobAddr]
    , row txA ["mint", "-", memeId, "-", "-7", "<mint>"]
    , row txA ["mint", "-", usdmId, "usdm", "100", "<mint>"]
    , row
        txA
        [ "withdrawal"
        , rewardAccount (stubRewardAccount 7)
        , "ada"
        , "-"
        , "50"
        , credentialHex (stubRewardAccount 7)
        ]
    , row
        txA
        [ "withdrawal"
        , rewardAccount aliceRewardAccount
        , "ada"
        , "-"
        , "60"
        , "alice"
        ]
    ]
  where
    aliceParty = address aliceAddr <> " (alice)"

rowsB :: [Text]
rowsB =
    [ feeRow txB 180_000
    , inputRow txB (stubTxIn 2) "ada" "-" 9_000_000
    , inputRow txB (stubTxIn 2) usdmId "usdm" 42
    , row txB ["output", "0", "ada", "-", "3333333", address bobAddr]
    ]

----------------------------------------------------------------------
-- Treasury donation
----------------------------------------------------------------------

donationSpec :: FilePath -> Spec
donationSpec exe =
    describe "the treasury donation" $ do
        it "donation-row: a donating transaction gets one donation row after the fee" $ do
            out <- viewWith utxoD txD
            lines' out `shouldBe` rowsD

        it "donation-row: the row is rendered like the fee" $ do
            out <- viewWith utxoD txD
            [ fields
                | line <- lines' out
                , let fields = Text.splitOn "\t" line
                , take 1 fields == ["donation"]
                ]
                `shouldBe` [
                               [ "donation"
                               , Text.pack (txIdOf txD)
                               , "-"
                               , "ada"
                               , "-"
                               , showText (donated txD)
                               , "-"
                               , "body"
                               ]
                           ]

        it "donation-row: in a merged graph only the donating transaction has the row" $ do
            (entities, overlay) <- loadRules rulesYaml
            let graph =
                    serializeLatticeTurtle
                        "asset-flow"
                        overlay
                        [ (Text.pack (txIdOf tx), emitted entities utxoD tx)
                        | tx <- [txD, txB]
                        ]
                donations tx = do
                    (code, out, _) <- runView exe graph ["--tx", txIdOf tx]
                    code `shouldBe` ExitSuccess
                    pure (filter ("donation\t" `Text.isPrefixOf`) (lines' out))
            donations txB >>= (`shouldBe` [])
            donations txD
                >>= (`shouldBe` [Text.intercalate "\t" ["donation", Text.pack (txIdOf txD), "-", "ada", "-", showText (donated txD), "-", "body"]])

        it "no-donation-no-row: a transaction without field 22 has no donation row" $ do
            out <- viewOf txA
            filter ("donation\t" `Text.isPrefixOf`) (lines' out)
                `shouldBe` []
            lines' out `shouldBe` rowsA

        it "no-donation-no-row: a zero donation is no donation" $ do
            let zero = txA & bodyTxL . treasuryDonationTxBodyL .~ Coin 0
            out <- viewOf zero
            filter ("donation\t" `Text.isPrefixOf`) (lines' out)
                `shouldBe` []

        it "rows-balance: on this fixture (resolved inputs, no certificate) inputs plus withdrawals equal outputs plus fee plus donation" $ do
            out <- viewWith utxoD txD
            let ada' = adaOf out
            -- the donation is not trivially zero
            donated txD `shouldSatisfy` (> 0)
            ada' "donation" `shouldBe` donated txD
            ada' "input" + ada' "withdrawal"
                `shouldBe` ada' "output" + ada' "fee" + ada' "donation"

        it "rows-balance: the fixture balances only with every input resolved" $ do
            out <- viewWith utxoA txD
            let ada' = adaOf out
            ada' "input" + ada' "withdrawal"
                `shouldNotBe` ada' "output" + ada' "fee" + ada' "donation"

        it "contract-says-it: the contract header and the docs list the kinds the view renders, in order" $ do
            out <- viewWith utxoD txKinds
            let kinds =
                    nub
                        [ kind
                        | line <- lines' out
                        , kind : _ <- [Text.splitOn "\t" line]
                        ]
            -- the fixture exercises every kind the view has
            kinds
                `shouldBe` [ "fee"
                           , "donation"
                           , "deposit"
                           , "input"
                           , "output"
                           , "mint"
                           , "withdrawal"
                           , "refund"
                           ]
            header <- Text.pack <$> readFile "views/asset-flow.rq"
            docs <- Text.pack <$> readFile "docs/tx-view.md"
            -- whole tokens, in order: a wrong or extra kind is a difference
            headerKinds header `shouldBe` kinds
            docsKinds docs `shouldBe` kinds

        it "contract-says-it: the kind lists are read as whole tokens, in order" $ do
            let header kindList =
                    "# * kind: " <> kindList <> ". Rows come in that order;\n# * tx: x\n"
                docs cell = "| `kind` | " <> cell <> " |\n| `tx` | 64-hex |\n"
                right = ["fee", "donation", "deposit", "input", "output", "mint", "withdrawal", "refund"]
            headerKinds (header "fee, donation, deposit, input, output, mint, withdrawal or refund")
                `shouldBe` right
            headerKinds (header "fee, donation, deposit,\n# input, output, mint, withdrawal or refund")
                `shouldBe` right
            docsKinds (docs "`fee`, `donation`, `deposit`, `input`, `output`, `mint`, `withdrawal` or `refund`, in that order")
                `shouldBe` right
            -- every list that differs from the right one by one named fault
            -- must be read as different: a renamed, a missing, a repeated or
            -- a swapped kind, and an extra one
            let wrongs = faults right
            length wrongs `shouldSatisfy` (> 3 * length right)
            mapM_
                ( \wrong ->
                    headerKinds (header (listed wrong)) `shouldNotBe` right
                )
                wrongs
            mapM_
                ( \wrong ->
                    docsKinds (docs (listed (map tick wrong) <> ", in that order"))
                        `shouldNotBe` right
                )
                wrongs
  where
    viewOf = viewWith utxoA
    viewWith utxo tx = do
        (entities, overlay) <- loadRules rulesYaml
        let graph = turtle overlay (emitted entities utxo tx)
        (code, out, err) <- runView exe graph []
        err `shouldBe` BS.empty
        code `shouldBe` ExitSuccess
        pure out

{- | The kinds the contract header names after @kind:@, as whole words in
the order written; the list ends at the first full stop.
-}
headerKinds :: Text -> [Text]
headerKinds =
    filter (`notElem` ["or", "#", "*"])
        . Text.words
        . Text.map (\c -> if c == ',' then ' ' else c)
        . fst
        . Text.breakOn "."
        . Text.drop (Text.length "kind:")
        . snd
        . Text.breakOn "kind:"

-- | The backquoted kinds in the @kind@ row of the docs table, in order.
docsKinds :: Text -> [Text]
docsKinds docs =
    [ token
    | line <- Text.lines docs
    , "| `kind` |" `Text.isPrefixOf` line
    , cell <- take 1 (drop 2 (Text.splitOn "|" line))
    , (token, True) <- zip (Text.splitOn "`" cell) (cycle [False, True])
    ]

-- | The ada of the rows of one kind, summed.
adaOf :: ByteString -> Text -> Integer
adaOf out kind =
    sum
        [ read (Text.unpack quantity)
        | line <- lines' out
        , [k, _, _, "ada", _, quantity, _, _] <- [Text.splitOn "\t" line]
        , k == kind
        ]

-- | The lovelace the body donates, read from the ledger value.
donated :: ConwayTx -> Integer
donated tx = unCoin (tx ^. bodyTxL . treasuryDonationTxBodyL)

{- | 'txA' that also donates to the treasury. With 'utxoD' every input is
resolved: the inputs (9000000 and 1000000 ada) and the withdrawals (110)
pay for the ada outputs (3000000), the fee and the donation. A fixture for
the test.
-}
txD :: ConwayTx
txD =
    txA
        & bodyTxL . treasuryDonationTxBodyL
            .~ Coin (9_000_000 + 1_000_000 + 110 - 3_000_000 - 170_000)

{- | 'txD' that also pays and takes back a deposit: every kind of row the
view has.
-}
txKinds :: ConwayTx
txKinds =
    txD
        & bodyTxL . certsTxBodyL
            .~ StrictSeq.fromList
                [ RegDepositTxCert stakeA (Coin 2_000_000)
                , UnRegDepositTxCert stakeB (Coin 1_500_000)
                ]

-- | 'utxoA' with the first input resolved too.
utxoD :: ResolvedUTxO
utxoD = Map.insert (stubTxIn 1) (txOut aliceAddr 1_000_000 []) utxoA

-- | The rows of 'txD' with 'utxoD': the donation right after the fee.
rowsD :: [Text]
rowsD =
    [ feeRow txD 170_000
    , row txD ["donation", "-", "ada", "-", showText (donated txD), "-"]
    , inputRow txD (stubTxIn 1) "ada" "-" 1_000_000
    , inputRow txD (stubTxIn 2) "ada" "-" 9_000_000
    , inputRow txD (stubTxIn 2) usdmId "usdm" 42
    ]
        <> map retarget (drop 4 rowsA)
  where
    retarget = Text.replace (Text.pack (txIdOf txA)) (Text.pack (txIdOf txD))

----------------------------------------------------------------------
-- Deposits and refunds
----------------------------------------------------------------------

depositSpec :: FilePath -> Spec
depositSpec exe =
    describe "deposits paid and refunded" $ do
        it "deposit-paid-rows: the registration example has one deposit row, rendered like the fee" $ do
            out <- viewOutput exe registrationUtxo registrationTx
            lines' out `shouldBe` registrationRows

        it "deposit-paid-rows: every certificate and proposal that pays a deposit has its own row, in body order" $ do
            out <- viewOutput exe (flowUtxo everyInput) everyPaying
            lines' out
                `shouldBe` flowRows
                    everyPaying
                    everyInput
                    everyFlow
                    everyDeposits
                    []

        it "deposit-paid-rows: body order holds past nine certificates" $ do
            let certs = [elevenRegistration i | i <- [0 .. 10]]
                flow =
                    flow0
                        { flowCerts = [c | (c, _, _) <- certs]
                        }
                tx = flowTx flow
            out <- viewOutput exe (flowUtxo 20_000_000) tx
            lines' out
                `shouldBe` flowRows
                    tx
                    20_000_000
                    flow
                    [(r, a) | (_, r, a) <- certs]
                    []

        it "deposit-paid-rows: in a merged graph a transaction has only its own deposit rows" $ do
            (entities, overlay) <- loadRules rulesYaml
            let graph =
                    serializeLatticeTurtle
                        "asset-flow"
                        overlay
                        [ (Text.pack (txIdOf tx), emitted entities utxo tx)
                        | (tx, utxo) <-
                            [ (registrationTx, registrationUtxo)
                            , (txB, Map.empty)
                            ]
                        ]
                depositsOf tx = do
                    (code, out, _) <- runView exe graph ["--tx", txIdOf tx]
                    code `shouldBe` ExitSuccess
                    pure (filter ("deposit\t" `Text.isPrefixOf`) (lines' out))
            depositsOf txB >>= (`shouldBe` [])
            depositsOf registrationTx
                >>= (`shouldBe` [paidRow registrationTx "deposit" ("RegDeposit", Just 2_000_000)])

        it "deposit-refund-rows: the deregistration example has one refund row on the incoming side" $ do
            out <- viewOutput exe deregistrationUtxo deregistrationTx
            lines' out `shouldBe` deregistrationRows

        it "deposit-refund-rows: stake and DRep deregistrations each have a refund row, after the withdrawals" $ do
            let flow =
                    flow0
                        { flowWithdrawn = 60
                        , flowCerts = [c | (c, _, _) <- refundCerts]
                        }
                tx = flowTx flow
            out <- viewOutput exe (flowUtxo 900_000_000) tx
            lines' out
                `shouldBe` flowRows
                    tx
                    900_000_000
                    flow
                    []
                    [(r, a) | (_, r, a) <- refundCerts]

        it "deposit-refund-rows: a transaction that pays and refunds has both kinds in their places" $ do
            let flow =
                    flow0
                        { flowWithdrawn = 60
                        , flowCerts =
                            [c | (c, _, _) <- paidCerts]
                                <> [c | (c, _, _) <- refundCerts]
                        }
                tx = flowTx flow
            out <- viewOutput exe (flowUtxo 900_000_000) tx
            lines' out
                `shouldBe` flowRows
                    tx
                    900_000_000
                    flow
                    [(r, a) | (_, r, a) <- paidCerts]
                    [(r, a) | (_, r, a) <- refundCerts]

        it "balances: the registration example balances from the rendered rows" $ do
            out <- viewOutput exe registrationUtxo registrationTx
            flowSides everyKind out `shouldBe` Right (10_000_000, 10_000_000)

        it "balances: the deregistration example balances from the rendered rows" $ do
            out <- viewOutput exe deregistrationUtxo deregistrationTx
            flowSides everyKind out `shouldBe` Right (7_000_000, 7_000_000)

        it "balances: without the deposit and refund rows neither example balances (the view before)" $ do
            let before = flowSides withoutDeposits
            reg <- viewOutput exe registrationUtxo registrationTx
            dereg <- viewOutput exe deregistrationUtxo deregistrationTx
            before reg `shouldBe` Right (10_000_000, 8_000_000)
            before dereg `shouldBe` Right (5_000_000, 7_000_000)

        it "balances: a transaction with every kind of row balances" $ do
            let flow = mixFlow
                tx = flowTx flow
            out <- viewOutput exe (flowUtxo mixInput) tx
            flowSides everyKind out
                `shouldSatisfy` \case
                    Right (inbound, outbound) ->
                        inbound == outbound
                            && inbound > mixInput
                    Left _ -> False
            -- every kind is present in this transaction
            [ kind
                | line <- lines' out
                , kind : _ <- [Text.splitOn "\t" line]
                ]
                `shouldSatisfy` \kinds ->
                    all
                        (`elem` kinds)
                        [ "fee"
                        , "donation"
                        , "deposit"
                        , "input"
                        , "output"
                        , "withdrawal"
                        , "refund"
                        ]

        it "amounts-from-the-graph: the amount is the one in the graph, not the one the ledger transaction carries" $ do
            (entities, overlay) <- loadRules rulesYaml
            let graph =
                    replaceInGraph
                        "cardano:hasDeposit 2000000"
                        "cardano:hasDeposit 3000000"
                        (turtle overlay (emitted entities registrationUtxo registrationTx))
            (code, out, _) <- runView exe graph []
            code `shouldBe` ExitSuccess
            [ quantity
                | line <- lines' out
                , ["deposit", _, _, _, _, quantity, _, _] <- [Text.splitOn "\t" line]
                ]
                `shouldBe` ["3000000"]

        it "amounts-from-the-graph: a deposit the graph does not carry is unknown, and the balance says so" $ do
            (entities, overlay) <- loadRules rulesYaml
            let graph =
                    replaceInGraph
                        "cardano:hasDeposit 2000000"
                        "cardano:hasDepositElsewhere 2000000"
                        (turtle overlay (emitted entities registrationUtxo registrationTx))
            (code, out, _) <- runView exe graph []
            code `shouldBe` ExitSuccess
            filter ("deposit\t" `Text.isPrefixOf`) (lines' out)
                `shouldBe` [paidRow registrationTx "deposit" ("RegDeposit", Nothing)]
            flowSides everyKind out
                `shouldSatisfy` either (Text.isInfixOf "unknown") (const False)

        it "amounts-from-the-graph: a pool registration says the deposit is unknown" $ do
            let flow = flow0{flowCerts = [c | (c, _, _) <- poolRegistrations]}
                tx = flowTx flow
            out <- viewOutput exe (flowUtxo 20_000_000) tx
            lines' out
                `shouldBe` flowRows
                    tx
                    20_000_000
                    flow
                    [("PoolRegistration", Nothing)]
                    []
            flowSides everyKind out
                `shouldSatisfy` either (Text.isInfixOf "unknown") (const False)

        it "amounts-from-the-graph: an older registration and deregistration have rows with unknown amounts" $ do
            let flow = flow0{flowCerts = legacyCerts}
                tx = flowTx flow
            out <- viewOutput exe (flowUtxo 20_000_000) tx
            lines' out
                `shouldBe` flowRows
                    tx
                    20_000_000
                    flow
                    [("LegacyRegistration", Nothing)]
                    [("LegacyDeregistration", Nothing)]
            flowSides everyKind out
                `shouldSatisfy` either (Text.isInfixOf "unknown") (const False)

        it "rest-unchanged: certificates that move no deposit add no row" $ do
            let flow = flow0{flowCerts = quietCerts}
                tx = flowTx flow
            out <- viewOutput exe (flowUtxo 20_000_000) tx
            lines' out `shouldBe` flowRows tx 20_000_000 flow [] []
            quietCerts `shouldSatisfy` ((> 5) . length)

        it "docs: the examples in the docs are the rows the view renders" $ do
            docs <- Text.lines . Text.pack <$> readFile "docs/tx-view.md"
            reg <- viewOutput exe registrationUtxo registrationTx
            dereg <- viewOutput exe deregistrationUtxo deregistrationTx
            let isMovement l =
                    any (`Text.isPrefixOf` l) ["deposit\t", "refund\t"]
                shown = [lines' reg, lines' dereg]
                -- the example blocks of the docs: those with a deposit or
                -- refund row
                blocks = [b | b <- fencedBlocks docs, any isMovement b]
                -- the same rows with the deposit and refund exchanged
                exchanged =
                    [ [if isMovement l then m else l | l <- block]
                    | (block, m) <- zip shown (reverse moved)
                    ]
                moved = concatMap (filter isMovement) shown
            -- one block per example, each the rows of its own transaction
            blocks `shouldBe` shown
            moved `shouldSatisfy` ((== 2) . length)
            exchanged `shouldNotBe` shown

        it "docs: the quantity entry of the contract and of the docs lists unknown and unresolved" $ do
            header <- Text.pack <$> readFile "views/asset-flow.rq"
            docs <- Text.pack <$> readFile "docs/tx-view.md"
            let headerEntry =
                    fst
                        ( Text.breakOn "\n# * "
                            . Text.drop (Text.length "# * quantity:")
                            . snd
                            $ Text.breakOn "# * quantity:" header
                        )
                docsEntry =
                    Text.concat
                        [l | l <- Text.lines docs, "| `quantity` |" `Text.isPrefixOf` l]
            mapM_
                ( \(name, entry) ->
                    ( name
                    , [ alternative
                      | alternative <- ["<unresolved>", "<unknown>"]
                      , alternative `Text.isInfixOf` entry
                      ]
                    )
                        `shouldBe` (name, ["<unresolved>", "<unknown>"])
                )
                [ ("views/asset-flow.rq" :: String, headerEntry)
                , ("docs/tx-view.md", docsEntry)
                ]

        it "docs: the contract and the docs no longer say deposits are not shown" $ do
            header <- Text.pack <$> readFile "views/asset-flow.rq"
            docs <- Text.pack <$> readFile "docs/tx-view.md"
            mapM_
                ( \(name, text) ->
                    (name, "not shown" `Text.isInfixOf` text) `shouldBe` (name, False)
                )
                [("views/asset-flow.rq" :: String, header), ("docs/tx-view.md", docs)]
            ( "does not show certificate and proposal deposits"
                    `Text.isInfixOf` Text.unwords (Text.words docs)
                )
                `shouldBe` False

----------------------------------------------------------------------
-- Deposit fixtures
----------------------------------------------------------------------

{- | A transaction of one resolved input (stub input 1, alice's), one
output to bob, and what the fields say. Every amount is a ledger value of
the transaction or of the operator-supplied UTxO.
-}
data Flow = Flow
    { flowOut :: Integer
    , flowFee :: Integer
    , flowDonation :: Integer
    , flowWithdrawn :: Integer
    , flowCerts :: [TxCert ConwayEra]
    , flowProposals :: [Integer]
    }

flow0 :: Flow
flow0 = Flow 6_800_000 200_000 0 0 [] []

flowTx :: Flow -> ConwayTx
flowTx f =
    mkBasicTx mkBasicTxBody
        & bodyTxL . inputsTxBodyL .~ Set.singleton (stubTxIn 1)
        & bodyTxL . outputsTxBodyL
            .~ StrictSeq.singleton (txOut bobAddr (flowOut f) [])
        & bodyTxL . feeTxBodyL .~ Coin (flowFee f)
        & bodyTxL . treasuryDonationTxBodyL .~ Coin (flowDonation f)
        & bodyTxL . withdrawalsTxBodyL
            .~ Withdrawals
                ( Map.fromList
                    [ (aliceRewardAccount, Coin (flowWithdrawn f))
                    | flowWithdrawn f > 0
                    ]
                )
        & bodyTxL . certsTxBodyL .~ StrictSeq.fromList (flowCerts f)
        & bodyTxL . proposalProceduresTxBodyL
            .~ OSet.fromFoldable
                [proposalOf n | n <- flowProposals f]

-- | The operator resolves the one input to this many lovelace.
flowUtxo :: Integer -> ResolvedUTxO
flowUtxo lovelace =
    Map.singleton (stubTxIn 1) (txOut aliceAddr lovelace [])

{- | The rows of a 'Flow' transaction: the fee, the donation when there is
one, the deposits, the input, the output, the withdrawal when there is
one, the refunds.
-}
flowRows ::
    ConwayTx ->
    Integer ->
    Flow ->
    [(Text, Maybe Integer)] ->
    [(Text, Maybe Integer)] ->
    [Text]
flowRows tx inputAda f deposits refunds =
    [feeRow tx (flowFee f)]
        <> [ row tx ["donation", "-", "ada", "-", showText (flowDonation f), "-"]
           | flowDonation f > 0
           ]
        <> map (paidRow tx "deposit") deposits
        <> [ inputRow tx (stubTxIn 1) "ada" "-" inputAda
           , row
                tx
                [ "output"
                , "0"
                , "ada"
                , "-"
                , showText (flowOut f)
                , address bobAddr
                ]
           ]
        <> [ row
            tx
            [ "withdrawal"
            , rewardAccount aliceRewardAccount
            , "ada"
            , "-"
            , showText (flowWithdrawn f)
            , "alice"
            ]
           | flowWithdrawn f > 0
           ]
        <> map (paidRow tx "refund") refunds

{- | A deposit or refund row: rendered like the fee, naming what it is
for in the @ref@ column.
-}
paidRow :: ConwayTx -> Text -> (Text, Maybe Integer) -> Text
paidRow tx kind (what, amount') =
    row
        tx
        [ kind
        , what
        , "ada"
        , "-"
        , maybe "<unknown>" showText amount'
        , "-"
        ]

{- | The issue's example: 10 000 000 in; 6 800 000 out, 200 000 fee,
1 000 000 donation, 2 000 000 deposit.
-}
registrationTx :: ConwayTx
registrationTx =
    flowTx
        flow0
            { flowDonation = 1_000_000
            , flowCerts = [RegDepositTxCert stakeA (Coin 2_000_000)]
            }

registrationUtxo :: ResolvedUTxO
registrationUtxo = flowUtxo 10_000_000

registrationRows :: [Text]
registrationRows =
    flowRows
        registrationTx
        10_000_000
        flow0{flowDonation = 1_000_000}
        [("RegDeposit", Just 2_000_000)]
        []

{- | A deregistration: 5 000 000 in and the 2 000 000 refund pay for
6 800 000 out and 200 000 fee.
-}
deregistrationTx :: ConwayTx
deregistrationTx =
    flowTx flow0{flowCerts = [UnRegDepositTxCert stakeA (Coin 2_000_000)]}

deregistrationUtxo :: ResolvedUTxO
deregistrationUtxo = flowUtxo 5_000_000

deregistrationRows :: [Text]
deregistrationRows =
    flowRows
        deregistrationTx
        5_000_000
        flow0
        []
        [("UnRegDeposit", Just 2_000_000)]

-- | Certificates that pay a deposit, with what the row names and its amount.
paidCerts :: [(TxCert ConwayEra, Text, Maybe Integer)]
paidCerts =
    [
        ( RegDepositTxCert stakeA (Coin 2_100_000)
        , "RegDeposit"
        , Just 2_100_000
        )
    ,
        ( RegDepositDelegTxCert
            stakeB
            (DelegStake poolKey)
            (Coin 2_200_000)
        , "StakeRegDeleg"
        , Just 2_200_000
        )
    ,
        ( RegDepositDelegTxCert
            stakeB
            (DelegVote (DRepKeyHash drepKey))
            (Coin 2_300_000)
        , "VoteRegDeleg"
        , Just 2_300_000
        )
    ,
        ( RegDepositDelegTxCert
            stakeB
            (DelegStakeVote poolKey (DRepKeyHash drepKey))
            (Coin 2_400_000)
        , "StakeVoteRegDeleg"
        , Just 2_400_000
        )
    ,
        ( RegDRepTxCert drepCred (Coin 501_000_000) (SJust anchor)
        , "RegDRep"
        , Just 501_000_000
        )
    ]

-- | The pool registrations of the pool fixture: the graph carries no deposit.
poolRegistrations :: [(TxCert ConwayEra, Text, Maybe Integer)]
poolRegistrations =
    [ (cert, "PoolRegistration", Nothing)
    | cert@(RegPoolTxCert _) <-
        toList (PoolFixture.tx ^. bodyTxL . certsTxBodyL)
    ]

-- | Certificates that take a deposit back.
refundCerts :: [(TxCert ConwayEra, Text, Maybe Integer)]
refundCerts =
    [
        ( UnRegDepositTxCert stakeA (Coin 2_100_000)
        , "UnRegDeposit"
        , Just 2_100_000
        )
    ,
        ( UnRegDRepTxCert drepCred (Coin 501_000_000)
        , "UnRegDRep"
        , Just 501_000_000
        )
    ]

-- | The older certificate forms, with no deposit field.
legacyCerts :: [TxCert ConwayEra]
legacyCerts = [RegTxCert stakeA, UnRegTxCert stakeB]

-- | Certificates that move no deposit, typed and opaque alike.
quietCerts :: [TxCert ConwayEra]
quietCerts =
    [ DelegTxCert stakeA (DelegStake poolKey)
    , DelegTxCert stakeA (DelegVote (DRepKeyHash drepKey))
    , DelegTxCert stakeA (DelegVote DRepAlwaysAbstain)
    , UpdateDRepTxCert drepCred (SJust anchor)
    , AuthCommitteeHotKeyTxCert coldCred hotCred
    , ResignCommitteeColdTxCert coldCred SNothing
    ]
        <> [ cert
           | cert@(RetirePoolTxCert _ _) <-
                toList (PoolFixture.tx ^. bodyTxL . certsTxBodyL)
           ]

-- | The n-th of eleven registrations, each with its own amount.
elevenRegistration :: Int -> (TxCert ConwayEra, Text, Maybe Integer)
elevenRegistration i =
    ( RegDepositTxCert
        (KeyHashObj (KeyHash (hash28 ("0123456789a" !! i))))
        (Coin amount')
    , "RegDeposit"
    , Just amount'
    )
  where
    amount' = 3_000_001 + fromIntegral i

-- | Every paying certificate and two proposals.
everyPaying :: ConwayTx
everyPaying = flowTx everyFlow

everyFlow :: Flow
everyFlow =
    flow0
        { flowCerts =
            [c | (c, _, _) <- paidCerts <> poolRegistrations]
        , flowProposals = [1_000_000_000, 1_100_000_000]
        }

everyInput :: Integer
everyInput = 9_000_000_000_000

everyDeposits :: [(Text, Maybe Integer)]
everyDeposits =
    [(r, a) | (_, r, a) <- paidCerts <> poolRegistrations]
        <> [("Proposal", Just 1_000_000_000), ("Proposal", Just 1_100_000_000)]

{- | A transaction with a fee, a donation, a withdrawal, deposits and
refunds, whose input is just what it needs.
-}
mixFlow :: Flow
mixFlow =
    flow0
        { flowDonation = 1_000_000
        , flowWithdrawn = 60
        , flowCerts =
            [c | (c, _, _) <- paidCerts] <> [c | (c, _, _) <- refundCerts]
        , flowProposals = [1_000_000_000]
        }

-- | The input that balances 'mixFlow', from its ledger values.
mixInput :: Integer
mixInput =
    flowOut f
        + flowFee f
        + flowDonation f
        + sum [a | (_, _, Just a) <- paidCerts]
        + sum (flowProposals f)
        - sum [a | (_, _, Just a) <- refundCerts]
        - flowWithdrawn f
  where
    f = mixFlow

stakeA, stakeB :: Credential Staking
stakeA = KeyHashObj (KeyHash (hash28 '1'))
stakeB = KeyHashObj (KeyHash (hash28 '6'))

poolKey :: KeyHash StakePool
poolKey = KeyHash (hash28 '2')

drepKey :: KeyHash DRepRole
drepKey = KeyHash (hash28 '3')

drepCred :: Credential DRepRole
drepCred = KeyHashObj (KeyHash (hash28 '4'))

coldCred :: Credential ColdCommitteeRole
coldCred = KeyHashObj (KeyHash (hash28 '5'))

hotCred :: Credential HotCommitteeRole
hotCred = KeyHashObj (KeyHash (hash28 '7'))

hash28 :: Char -> Hash ADDRHASH a
hash28 c = fromJust (hashFromStringAsHex (replicate 56 c))

anchor :: Anchor
anchor =
    Anchor
        (fromJust (textToUrl 128 "https://example.invalid/anchor"))
        (unsafeMakeSafeHash (hash32 'b'))

proposalOf :: Integer -> ProposalProcedure ConwayEra
proposalOf lovelace =
    ProposalProcedure (Coin lovelace) aliceRewardAccount InfoAction anchor

----------------------------------------------------------------------
-- The balance, from the rendered rows
----------------------------------------------------------------------

-- | The kinds of row each side counts.
everyKind, withoutDeposits :: ([Text], [Text])
everyKind =
    ( ["input", "refund", "withdrawal"]
    , ["output", "fee", "donation", "deposit"]
    )
withoutDeposits =
    (["input", "withdrawal"], ["output", "fee", "donation"])

{- | Both sides of the balance in lovelace, read from the rendered rows
alone: @(incoming, outgoing)@. A row whose amount is not a number says
why there is no balance.
-}
flowSides :: ([Text], [Text]) -> ByteString -> Either Text (Integer, Integer)
flowSides (incoming, outgoing) out = do
    amounts <- traverse amountOf adaRows
    pure
        ( sum [a | (k, a) <- amounts, k `elem` incoming]
        , sum [a | (k, a) <- amounts, k `elem` outgoing]
        )
  where
    adaRows =
        [ (kind, quantity)
        | line <- lines' out
        , [kind, _, _, asset, _, quantity, _, _] <- [Text.splitOn "\t" line]
        , asset == "ada" || quantity `elem` ["<unknown>", "<unresolved>"]
        ]
    amountOf (kind, quantity)
        | quantity `elem` ["<unknown>", "<unresolved>"] =
            Left ("the amount of a " <> kind <> " row is " <> Text.drop 1 (Text.dropEnd 1 quantity))
        | otherwise = Right (kind, read (Text.unpack quantity))

{- | Replace text in a rendered graph, so the graph says what the ledger
transaction does not.
-}
replaceInGraph :: Text -> Text -> ByteString -> ByteString
replaceInGraph from to =
    TextEncoding.encodeUtf8
        . Text.replace from to
        . TextEncoding.decodeUtf8

-- | The view of one transaction, with the rules of the tests.
viewOutput :: FilePath -> ResolvedUTxO -> ConwayTx -> IO ByteString
viewOutput exe utxo tx = do
    (entities, overlay) <- loadRules rulesYaml
    (code, out, err) <-
        runView exe (turtle overlay (emitted entities utxo tx)) []
    err `shouldBe` BS.empty
    code `shouldBe` ExitSuccess
    pure out

----------------------------------------------------------------------
-- Destinations
----------------------------------------------------------------------

{- | Addresses built from one 28-byte hash differ only in the network,
the credential kinds and the stake reference. Each output must still
show its own.
-}
destinationSpec :: FilePath -> Spec
destinationSpec exe =
    describe "each output shows its own address" $ do
        it "tells a key from a script payment credential" $
            showsItsAddresses
                [ Addr Testnet (KeyHashObj sameKey) StakeRefNull
                , Addr Testnet (ScriptHashObj sameScript) StakeRefNull
                ]

        it "tells a stake pointer from no stake reference" $
            showsItsAddresses
                [ Addr
                    Testnet
                    (KeyHashObj sameKey)
                    (StakeRefPtr (pointer 1))
                , Addr Testnet (KeyHashObj sameKey) StakeRefNull
                ]

        it "tells every address form of one hash apart" $
            showsItsAddresses (formsOn Testnet)

        it "tells the two networks apart in a merged graph" $ do
            let test = txPaying (formsOn Testnet)
                main' = txPaying (formsOn Mainnet)
                graph =
                    serializeLatticeTurtle
                        "asset-flow"
                        mempty
                        [ (Text.pack (txIdOf tx), emitted [] Map.empty tx)
                        | tx <- [test, main']
                        ]
            mapM_
                ( \(tx, network) -> do
                    parties <- destinations graph ["--tx", txIdOf tx]
                    parties `shouldBe` map address (formsOn network)
                )
                [(test, Testnet), (main', Mainnet)]
  where
    showsItsAddresses addrs = do
        let graph =
                turtle mempty (emitted [] Map.empty (txPaying addrs))
        parties <- destinations graph []
        parties `shouldBe` map address addrs
    destinations graph selection = do
        (code, out, err) <- runView exe graph selection
        (code, err) `shouldBe` (ExitSuccess, BS.empty)
        pure
            [ party
            | line <- lines' out
            , ["output", _, _, _, _, _, party, _] <-
                [Text.splitOn "\t" line]
            ]

formsOn :: Network -> [Addr]
formsOn network =
    [ Addr network payment stake
    | payment <- [KeyHashObj sameKey, ScriptHashObj sameScript]
    , stake <-
        [ StakeRefNull
        , StakeRefBase (KeyHashObj (KeyHash sameHash))
        , StakeRefBase (ScriptHashObj sameScript)
        , StakeRefPtr (pointer 1)
        , StakeRefPtr (pointer 2)
        ]
    ]

sameKey :: KeyHash r
sameKey = KeyHash sameHash

sameScript :: ScriptHash
sameScript = ScriptHash sameHash

sameHash :: Hash ADDRHASH a
sameHash =
    case hashFromStringAsHex usdmPolicyHex of
        Just h -> h
        Nothing -> error "sameHash: bad hex"

pointer :: Word16 -> Ptr
pointer n = Ptr (SlotNo32 1) (TxIx 0) (CertIx n)

-- | A transaction paying one output to each address, in order.
txPaying :: [Addr] -> ConwayTx
txPaying addrs =
    mkBasicTx $
        mkBasicTxBody
            & outputsTxBodyL
                .~ StrictSeq.fromList [txOut a 2_000_000 [] | a <- addrs]

----------------------------------------------------------------------
-- Expected rows
----------------------------------------------------------------------

-- | @[kind, ref, asset, label, quantity, party]@ of a body row.
row :: ConwayTx -> [Text] -> Text
row tx = \case
    (kind : rest) ->
        Text.intercalate "\t" (kind : Text.pack (txIdOf tx) : rest)
            <> "\tbody"
    [] -> error "row: no kind"

feeRow :: ConwayTx -> Integer -> Text
feeRow tx lovelace =
    row tx ["fee", "-", "ada", "-", showText lovelace, "-"]

inputRow :: ConwayTx -> TxIn -> Text -> Text -> Integer -> Text
inputRow tx txIn asset label quantity =
    Text.intercalate
        "\t"
        [ "input"
        , Text.pack (txIdOf tx)
        , outRef txIn
        , asset
        , label
        , showText quantity
        , address aliceAddr
        , "resolved"
        ]

unresolvedRow :: ConwayTx -> TxIn -> Text
unresolvedRow tx txIn =
    Text.intercalate
        "\t"
        [ "input"
        , Text.pack (txIdOf tx)
        , outRef txIn
        , "-"
        , "-"
        , "<unresolved>"
        , "<unresolved>"
        , "unresolved"
        ]

-- | The stub out-refs are 64 hex digits ending in the input number.
outRef :: TxIn -> Text
outRef txIn
    | txIn == stubTxIn 1 = Text.replicate 63 "0" <> "1#0"
    | txIn == stubTxIn 2 = Text.replicate 63 "0" <> "2#0"
    | otherwise = error "outRef: not a stub input of these transactions"

showText :: Integer -> Text
showText = Text.pack . show

----------------------------------------------------------------------
-- Ledger values
----------------------------------------------------------------------

txIdOf :: ConwayTx -> String
txIdOf tx =
    BS8.unpack $
        Base16.encode $
            hashToBytes $
                extractHash $
                    hashAnnotated (tx ^. bodyTxL)

aliceBech32, bobBech32 :: Text
aliceBech32 =
    "addr1qx9aqvsf6gne2640jec828s25gzhk5wp2day8u24kf8mrs2v0zyuvk80\
    \fay35dx008p45ts0u6cdrv9g2maetq8jm8psznjcrz"
bobBech32 =
    "addr1qy5yrukx9ysjqqa79jrl6qkql7glhqwcnycjjqmdwk962j89fcz6lc7\
    \tj6k5yegw8zdnj7chytcfrr9fwlernl2etg2qdhrzz0"

aliceAddr, bobAddr :: Addr
aliceAddr = decodeAddress aliceBech32
bobAddr = decodeAddress bobBech32

decodeAddress :: Text -> Addr
decodeAddress = either error id . decodeBech32Address

aliceRewardAccount :: AccountAddress
aliceRewardAccount = case aliceAddr of
    Addr network _ (StakeRefBase credential) ->
        AccountAddress network (AccountId credential)
    _ -> error "alice's address has no stake credential"

-- | An address as the view prints it: the ledger bytes under its prefix.
address :: Addr -> Text
address addr = bech32 prefix (serialiseAddr addr)
  where
    prefix = case addr of
        Addr Mainnet _ _ -> "addr"
        _ -> "addr_test"

{- | A key reward account as the view prints it (CIP-19: header @0xe0@
or-ed with the network id, then the key hash).
-}
rewardAccount :: AccountAddress -> Text
rewardAccount = \case
    AccountAddress Mainnet (AccountId (KeyHashObj (KeyHash h))) ->
        bech32 "stake" (BS.cons 0xe1 (hashToBytes h))
    AccountAddress Testnet (AccountId (KeyHashObj (KeyHash h))) ->
        bech32 "stake_test" (BS.cons 0xe0 (hashToBytes h))
    _ -> error "rewardAccount: key credentials only"

credentialHex :: AccountAddress -> Text
credentialHex = \case
    AccountAddress _ (AccountId (KeyHashObj (KeyHash h))) ->
        TextEncoding.decodeLatin1 (Base16.encode (hashToBytes h))
    _ -> error "credentialHex: key credentials only"

bech32 :: Text -> ByteString -> Text
bech32 prefix bytes =
    case Bech32.humanReadablePartFromText prefix of
        Right hrp ->
            Bech32.encodeLenient hrp (Bech32.dataPartFromBytes bytes)
        Left err -> error (show err)

txOut ::
    Addr -> Integer -> [(PolicyID, AssetName, Integer)] -> TxOut ConwayEra
txOut addr lovelace assets =
    mkBasicTxOut addr (MaryValue (Coin lovelace) (multiAsset assets))

multiAsset :: [(PolicyID, AssetName, Integer)] -> MultiAsset
multiAsset assets =
    MultiAsset $
        Map.fromList
            [ (policy, Map.singleton name quantity)
            | (policy, name, quantity) <- assets
            ]

usdmPolicyHex, memePolicyHex :: String
usdmPolicyHex = "c48cbb3d5e57ed56e276bc45f99ab39abe94e6cd7ac39fb402da47ad"
memePolicyHex = "aa11bb22cc33dd44ee55ff6677889900112233445566778899aabbcc"

usdmPolicy, memePolicy :: PolicyID
usdmPolicy = policyOf usdmPolicyHex
memePolicy = policyOf memePolicyHex

policyOf :: String -> PolicyID
policyOf hex =
    case hashFromStringAsHex hex of
        Just h -> PolicyID (ScriptHash h)
        Nothing -> error "policyOf: bad hex"

usdmName, memeName :: AssetName
usdmName = AssetName (SBS.toShort "USDM")
memeName = AssetName (SBS.toShort "MEME")

usdmId, memeId :: Text
usdmId = Text.pack usdmPolicyHex <> ".5553444d"
memeId = Text.pack memePolicyHex <> ".4d454d45"

----------------------------------------------------------------------
-- Operator rules and graphs
----------------------------------------------------------------------

rulesYaml :: Text
rulesYaml =
    Text.unlines
        [ "entities:"
        , "  - name: alice"
        , "    from-address: " <> aliceBech32
        , "  - name: usdm"
        , "    asset: { policy: "
            <> Text.pack usdmPolicyHex
            <> ", name: USDM }"
        ]

-- | The same rules with entity names that carry a tab and a line break.
hostileRulesYaml :: Text
hostileRulesYaml =
    Text.replace "name: alice" "name: \"alice\\tmallory\\nfee\"" $
        Text.replace "name: usdm\n" "name: \"usdm\\r\\nrow\"\n" rulesYaml

loadRules :: Text -> IO ([EntityDecl], ByteString)
loadRules yaml =
    withSystemTempDirectory "asset-flow-rules" $ \dir -> do
        let path = dir </> "rules.yaml"
        BS.writeFile path (TextEncoding.encodeUtf8 yaml)
        loadRulesFile path >>= \case
            Right result@RulesLoadResult{rulesOverlayTurtle} ->
                pure (rulesEntities result, rulesOverlayTurtle)
            Left err -> fail ("loadRules: " <> show err)

emitted :: [EntityDecl] -> ResolvedUTxO -> ConwayTx -> EmittedGraph
emitted entities utxo tx =
    case emit tx utxo entities [] of
        Right g -> g
        Left err -> error ("emit: " <> show err)

turtle :: ByteString -> EmittedGraph -> ByteString
turtle overlay g =
    serialize Turtle "asset-flow" g{graphOverlayTurtle = overlay}

----------------------------------------------------------------------
-- The executable
----------------------------------------------------------------------

runView ::
    FilePath ->
    ByteString ->
    [String] ->
    IO (ExitCode, ByteString, ByteString)
runView exe graph extra =
    runExeOn exe graph (["--view", "asset-flow"] <> extra)

runExeOn ::
    FilePath ->
    ByteString ->
    [String] ->
    IO (ExitCode, ByteString, ByteString)
runExeOn exe graph args =
    withSystemTempDirectory "asset-flow-graph" $ \dir -> do
        let path = dir </> "graph.ttl"
        BS.writeFile path graph
        runExe exe (["--graph", path] <> args)

lines' :: ByteString -> [Text]
lines' = Text.lines . TextEncoding.decodeUtf8

{- | Locate the tx-view binary. Prefers @TX_VIEW_EXE@ when set (the
nix flake check sandbox path); falls back to @findExecutable@ on
@PATH@ (the @cabal test@ path, where cabal places the binary on
@PATH@ via @build-tool-depends@).
-}
locateTxView :: IO (Maybe FilePath)
locateTxView = do
    mEnv <- lookupEnv "TX_VIEW_EXE"
    case mEnv of
        Just p | not (null p) -> pure (Just p)
        _ -> findExecutable "tx-view"

-- | Spawn an external program, capture stdout + stderr, return exit code.
runExe :: FilePath -> [String] -> IO (ExitCode, ByteString, ByteString)
runExe prog args = do
    let cp =
            (proc prog args)
                { std_in = NoStream
                , std_out = CreatePipe
                , std_err = CreatePipe
                }
    withCreateProcess cp $ \_mIn mOut mErr ph ->
        case (mOut, mErr) of
            (Just hOut, Just hErr) -> do
                out <- BS.hGetContents hOut
                err <- BS.hGetContents hErr
                hClose hOut
                hClose hErr
                code <- waitForProcess ph
                pure (code, out, err)
            _ ->
                fail $
                    "runExe: stdout/stderr pipes not created for " <> prog

----------------------------------------------------------------------
-- A datum that fails its blueprint
----------------------------------------------------------------------

{- | A transaction whose output datum does not match the blueprint
registered for the output's script carries @cardano:decodeError@ with a
quoted string. Its rows are still shown.
-}
mismatchedDatumSpec :: FilePath -> Spec
mismatchedDatumSpec exe =
    describe "a datum that fails its blueprint" $ do
        it "the graph carries the decode error with escaped quotes" $
            graphOf `shouldSatisfy` \g ->
                BS8.pack "cardano:decodeError \"" `BS.isInfixOf` g
                    && BS8.pack "\\\"" `BS.isInfixOf` g

        it "mismatched-datum-flow-shown: the view shows the transaction's rows" $ do
            (code, out, err) <- runView exe graphOf []
            err `shouldBe` BS.empty
            code `shouldBe` ExitSuccess
            lines' out `shouldBe` rowsM
  where
    graphOf = turtle mempty (emittedWith mismatchBlueprints Map.empty txM)

-- | The output at the script address holds an integer where bytes are due.
txM :: ConwayTx
txM =
    mkBasicTx mkBasicTxBody
        & bodyTxL . outputsTxBodyL
            .~ StrictSeq.fromList
                [ mkBasicTxOut scriptAddr (MaryValue (Coin 2_000_000) mempty)
                    & datumTxOutL .~ mkInlineDatum (PLC.I 42)
                , txOut bobAddr 1_000_000 []
                ]
        & bodyTxL . feeTxBodyL .~ Coin 170_000
  where
    scriptAddr = Addr Testnet (ScriptHashObj sameScript) StakeRefNull

rowsM :: [Text]
rowsM =
    [ feeRow txM 170_000
    , row
        txM
        [ "output"
        , "0"
        , "ada"
        , "-"
        , "2000000"
        , address (Addr Testnet (ScriptHashObj sameScript) StakeRefNull)
        ]
    , row txM ["output", "1", "ada", "-", "1000000", address bobAddr]
    ]

-- | The blueprint of the script: its datum is bytes.
mismatchBlueprints :: [(ScriptHash, Blueprint, Text)]
mismatchBlueprints =
    [(sameScript, bytesDatumBlueprint, "bytes-datum")]

bytesDatumBlueprint :: Blueprint
bytesDatumBlueprint =
    Blueprint
        { blueprintPreamble =
            BlueprintPreamble
                { preambleTitle = "bytes-datum"
                , preamblePlutusVersion = "v3"
                }
        , blueprintValidators =
            [ BlueprintValidator
                { validatorTitle = Just "bytes.spend"
                , validatorDatum =
                    Just
                        BlueprintArgument
                            { argumentTitle = Just "datum"
                            , argumentSchema =
                                BlueprintSchema
                                    { schemaTitle = Just "Bytes"
                                    , schemaKind = SchemaBytes
                                    }
                            }
                , validatorRedeemer = Nothing
                }
            ]
        , blueprintDefinitions = Map.empty
        }

emittedWith ::
    [(ScriptHash, Blueprint, Text)] ->
    ResolvedUTxO ->
    ConwayTx ->
    EmittedGraph
emittedWith blueprints utxo tx =
    case emit tx utxo [] blueprints of
        Right g -> g
        Left err -> error ("emit: " <> show err)

hash32 :: Char -> Hash HASH a
hash32 c = fromJust (hashFromStringAsHex (replicate 64 c))

{- | Every list that is the given one with one fault: a kind renamed, a kind
missing, a kind repeated, two neighbours swapped, or an extra kind.
-}
faults :: [Text] -> [[Text]]
faults kinds =
    [ take i kinds <> [kind <> "Total"] <> drop (i + 1) kinds
    | (i, kind) <- indexed
    ]
        <> [take i kinds <> drop (i + 1) kinds | (i, _) <- indexed]
        <> [take (i + 1) kinds <> [kind] <> drop (i + 1) kinds | (i, kind) <- indexed]
        <> [ take i kinds
            <> [kinds !! (i + 1), kinds !! i]
            <> drop (i + 2) kinds
           | i <- [0 .. length kinds - 2]
           ]
        <> [kinds <> ["burn"]]
  where
    indexed = zip [0 ..] kinds

-- | Kinds as a sentence: @a, b or c@.
listed :: [Text] -> Text
listed kinds = Text.intercalate ", " (init kinds) <> " or " <> last kinds

tick :: Text -> Text
tick kind = "`" <> kind <> "`"

-- | The lines between fences of a markdown document, one list per block.
fencedBlocks :: [Text] -> [[Text]]
fencedBlocks = \case
    [] -> []
    line : rest
        | "```" `Text.isPrefixOf` line ->
            let (block, after) = break ("```" `Text.isPrefixOf`) rest
             in block : fencedBlocks (drop 1 after)
        | otherwise -> fencedBlocks rest
