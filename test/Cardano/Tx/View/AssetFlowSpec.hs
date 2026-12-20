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
import Data.List (nub)
import Data.Map.Strict qualified as Map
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
    feeTxBodyL,
    inputsTxBodyL,
    mintTxBodyL,
    mkBasicTxBody,
    outputsTxBodyL,
    treasuryDonationTxBodyL,
    withdrawalsTxBodyL,
 )
import Cardano.Ledger.Api.Tx.Out (TxOut, datumTxOutL, mkBasicTxOut)
import Cardano.Ledger.BaseTypes (
    CertIx (..),
    Network (..),
    TxIx (..),
 )
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Credential (
    Credential (..),
    Ptr (..),
    SlotNo32 (..),
    StakeReference (..),
 )
import Cardano.Ledger.Hashes (
    ADDRHASH,
    KeyHash (..),
    ScriptHash (..),
    extractHash,
    hashAnnotated,
 )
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
            out <- viewWith utxoD txD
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
                           , "input"
                           , "output"
                           , "mint"
                           , "withdrawal"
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
                right = ["fee", "donation", "input", "output", "mint", "withdrawal"]
            headerKinds (header "fee, donation, input, output, mint or withdrawal")
                `shouldBe` right
            headerKinds (header "fee, donation,\n# input, output, mint or withdrawal")
                `shouldBe` right
            docsKinds (docs "`fee`, `donation`, `input`, `output`, `mint` or `withdrawal`, in that order")
                `shouldBe` right
            -- each of these must differ from the right list
            mapM_
                (\wrong -> headerKinds (header wrong) `shouldNotBe` right)
                [ "fee, donationTotal, input, output, mint or withdrawal"
                , "fee, input, output, mint or withdrawal"
                , "fee, input, donation, output, mint or withdrawal"
                , "fee, donation, donation, input, output, mint or withdrawal"
                , "fee, donation, input, output, mint, withdrawal or burn"
                ]
            mapM_
                (\wrong -> docsKinds (docs wrong) `shouldNotBe` right)
                [ "`fee`, `donationTotal`, `input`, `output`, `mint` or `withdrawal`"
                , "`fee`, `input`, `output`, `mint` or `withdrawal`"
                , "`fee`, `input`, `donation`, `output`, `mint` or `withdrawal`"
                ]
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
the test, not a promise of the view: deposits are not shown.
-}
txD :: ConwayTx
txD =
    txA
        & bodyTxL . treasuryDonationTxBodyL
            .~ Coin (9_000_000 + 1_000_000 + 110 - 3_000_000 - 170_000)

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
