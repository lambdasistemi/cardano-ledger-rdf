{- |
Module      : Cardano.Tx.Graph.TxGraphExeSpec
Description : Exe-level smoke for the tx-graph CLI (post-#114 pure-transformation surface).
License     : Apache-2.0

Drives the freshly-built @tx-graph@ binary as a subprocess to cover
the post-#114 dispatcher modes:

* overlay-only (@--rules@ alone) — the existing #48 contract.
* body-only (single positional @CBOR@) — single-input invocation
  emits one Turtle graph to stdout.
* joint (@--rules@ + positional @CBOR@) — overlay merged into the
  body graph.
* removed batch flags are absent from @--help@.
* multiple positional inputs are rejected.
* Structured error rendering — a missing positional file surfaces
  'Cardano.Tx.Graph.Emit.MalformedTxCbor'; an unknown @--format@
  argument surfaces 'Cardano.Tx.Graph.Emit.UnknownFormat'.

The binary is located via the @TX_GRAPH_EXE@ environment variable
(set by the @nix flake check@ sandbox and the @just unit@ recipe)
or @cabal list-bin -O0 exe:tx-graph@ as a dev-shell fallback —
identical to 'Cardano.Tx.Graph.Rules.LoadExeSpec'.

The fixture-02 @S02.tx@ builder
(@Fixtures.TxGraph.S02_AliceBobAda@) is reused: each test
case writes a tmp @tx.cbor@ to
'System.IO.Temp.withSystemTempDirectory' so no new on-disk
fixture is needed.
-}
module Cardano.Tx.Graph.TxGraphExeSpec (spec) where

import Control.Monad (unless)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BS8
import Data.ByteString.Lazy qualified as BSL
import Data.List (isInfixOf)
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
    pendingWith,
    runIO,
    shouldBe,
    shouldSatisfy,
 )

import Cardano.Ledger.Binary (serialize)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (eraProtVerLow)

import Fixtures.TxGraph.S02_AliceBobAda qualified as S02
import Fixtures.TxGraph.S14BlueprintDecodeFail qualified as S14

----------------------------------------------------------------------
-- Spec
----------------------------------------------------------------------

spec :: Spec
spec = describe "tx-graph executable (post-#114 pure-transformation CLI)" $ do
    mEnvPath <- runIO (lookupEnv "TX_GRAPH_EXE")
    case mEnvPath of
        Nothing ->
            it "skipped — TX_GRAPH_EXE not set" $
                pendingWith
                    ( "TX_GRAPH_EXE not set; exe-level tests require the "
                        <> "nix flake check / just unit harness."
                    )
        Just "" ->
            it "skipped — TX_GRAPH_EXE empty" $
                pendingWith "TX_GRAPH_EXE is set but empty."
        Just txGraphPath -> do
            it
                ( "(1) overlay-only mode (--rules alone) — exit 0, stdout"
                    <> " byte-equals expected.entities.ttl"
                )
                $ do
                    let rulesPath =
                            "test/fixtures/tx-graph"
                                </> "02-alice-bob-ada"
                                </> "rules.yaml"
                        expectedPath =
                            "test/fixtures/tx-graph"
                                </> "02-alice-bob-ada"
                                </> "expected.entities.ttl"
                    expected <- BS.readFile expectedPath
                    (code, out, err) <-
                        runExe txGraphPath ["--rules", rulesPath]
                    BS8.unpack err
                        `shouldSatisfy` ("deprecation: --rules is deprecated" `isInfixOf`)
                    unless (out == expected) $
                        expectationFailure $
                            "tx-graph overlay-only stdout mismatch ("
                                <> expectedPath
                                <> ")"
                    code `shouldBe` ExitSuccess

            it "says the vocabulary version on standard error and in its help" $
                withSystemTempDirectory "tx-graph-version" $ \dir -> do
                    let txPath = dir </> "tx.cbor"
                        rulesPath =
                            "test/fixtures/tx-graph"
                                </> "02-alice-bob-ada"
                                </> "rules.yaml"
                        line =
                            "vocabulary: https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano/transactions 0.1.0-phaseA"
                    BS.writeFile txPath s02CborBytes
                    mapM_
                        ( \args -> do
                            (code, out, err) <- runExe txGraphPath args
                            code `shouldBe` ExitSuccess
                            filter (== line) (BS8.lines err) `shouldBe` [line]
                            BS8.unpack out
                                `shouldSatisfy` (not . ("vocabulary: " `isInfixOf`))
                        )
                        [["--rules", rulesPath], [txPath], ["--rules", rulesPath, txPath]]
                    (_, help, _) <- runExe txGraphPath ["--help"]
                    unwords (words (BS8.unpack help))
                        `shouldSatisfy` isInfixOf
                            "Writes vocabulary version 0.1.0-phaseA of"

            it
                ( "(2) body-only mode (positional CBOR) — exit 0, stdout"
                    <> " carries the # Transaction body. section"
                )
                $ withSystemTempDirectory "tx-graph-body"
                $ \dir -> do
                    let txPath = dir </> "tx.cbor"
                    BS.writeFile txPath s02CborBytes
                    (code, out, _err) <-
                        runExe txGraphPath [txPath]
                    code `shouldBe` ExitSuccess
                    BS8.unpack out
                        `shouldSatisfy` ("# Transaction body." `isInfixOf`)

            it
                ( "(3) joint mode (--rules + positional CBOR) — exit 0,"
                    <> " stdout carries both the entities overlay and the"
                    <> " transaction body"
                )
                $ withSystemTempDirectory "tx-graph-joint"
                $ \dir -> do
                    let txPath = dir </> "tx.cbor"
                        rulesPath =
                            "test/fixtures/tx-graph"
                                </> "02-alice-bob-ada"
                                </> "rules.yaml"
                    BS.writeFile txPath s02CborBytes
                    (code, out, _err) <-
                        runExe
                            txGraphPath
                            ["--rules", rulesPath, txPath]
                    code `shouldBe` ExitSuccess
                    BS8.unpack out
                        `shouldSatisfy` ( "Operator-declared entities"
                                            `isInfixOf`
                                        )
                    BS8.unpack out
                        `shouldSatisfy` ("# Transaction body." `isInfixOf`)

            it
                ( "(4) missing positional file — non-zero exit, stderr"
                    <> " contains MalformedTxCbor"
                )
                $ withSystemTempDirectory "tx-graph-missing"
                $ \dir -> do
                    let rulesPath =
                            "test/fixtures/tx-graph"
                                </> "02-alice-bob-ada"
                                </> "rules.yaml"
                        bogusTx = dir </> "does-not-exist.cbor"
                    (code, _out, err) <-
                        runExe
                            txGraphPath
                            ["--rules", rulesPath, bogusTx]
                    code `shouldSatisfy` isFailure
                    BS8.unpack err
                        `shouldSatisfy` ("MalformedTxCbor" `isInfixOf`)

            it
                ( "(5) unknown --format value — non-zero exit, stderr"
                    <> " contains UnknownFormat"
                )
                $ withSystemTempDirectory "tx-graph-format"
                $ \dir -> do
                    let txPath = dir </> "tx.cbor"
                        rulesPath =
                            "test/fixtures/tx-graph"
                                </> "02-alice-bob-ada"
                                </> "rules.yaml"
                    BS.writeFile txPath s02CborBytes
                    (code, _out, err) <-
                        runExe
                            txGraphPath
                            [ "--rules"
                            , rulesPath
                            , txPath
                            , "--format"
                            , "yaml"
                            ]
                    code `shouldSatisfy` isFailure
                    BS8.unpack err
                        `shouldSatisfy` ("UnknownFormat" `isInfixOf`)

            it
                ( "(6) stdin input (positional '-') — exit 0, stdout"
                    <> " carries the # Transaction body. section"
                )
                $ do
                    (code, out, _err) <-
                        runExeWithStdin
                            txGraphPath
                            ["-"]
                            s02CborBytes
                    code `shouldBe` ExitSuccess
                    BS8.unpack out
                        `shouldSatisfy` ("# Transaction body." `isInfixOf`)

            it
                ( "(7) --help documents the single-CBOR surface and"
                    <> " does not mention removed batch flags"
                )
                $ do
                    (code, out, _err) <-
                        runExe
                            txGraphPath
                            ["--help"]
                    code `shouldBe` ExitSuccess
                    BS8.unpack out `shouldSatisfy` not . ("--in-dir" `isInfixOf`)
                    BS8.unpack out `shouldSatisfy` not . ("--out-dir" `isInfixOf`)

            it
                ( "(8) multiple positional CBORs are rejected —"
                    <> " non-zero exit, stderr explains the single-input shape"
                )
                $ withSystemTempDirectory "tx-graph-multi"
                $ \dir -> do
                    let txPath1 = dir </> "tx1.cbor"
                        txPath2 = dir </> "tx2.cbor"
                    BS.writeFile txPath1 s02CborBytes
                    BS.writeFile txPath2 s02CborBytes
                    (code, _out, err) <-
                        runExe
                            txGraphPath
                            [txPath1, txPath2]
                    code `shouldSatisfy` isFailure
                    BS8.unpack err
                        `shouldSatisfy` ("expected at most one CBOR input" `isInfixOf`)

            it
                ( "(9) fixture 14-blueprint-decode-fail — exit 0,"
                    <> " stderr carries the FR-014 WARN line matching"
                    <> " expected.stderr (T105 / S5)"
                )
                $ withSystemTempDirectory "tx-graph-decode-fail"
                $ \dir -> do
                    let rulesPath =
                            "test/fixtures/tx-graph"
                                </> "14-blueprint-decode-fail"
                                </> "rules.yaml"
                        expectedTxtPath =
                            "test/fixtures/tx-graph"
                                </> "14-blueprint-decode-fail"
                                </> "expected.stderr"
                        txPath = dir </> "tx.cbor"
                    BS.writeFile txPath s14CborBytes
                    expectedTxt <- BS.readFile expectedTxtPath
                    (code, _out, err) <-
                        runExe
                            txGraphPath
                            ["--rules", rulesPath, txPath]
                    code `shouldBe` ExitSuccess
                    let needle = BS8.unpack (stripTrailingNewline expectedTxt)
                    BS8.unpack err `shouldSatisfy` (needle `isInfixOf`)

----------------------------------------------------------------------
-- Tx fixture bytes
----------------------------------------------------------------------

{- | Serialized ConwayEra CBOR of the fixture-02 @S02.tx@ builder.
Reuses the same @ConwayTx@ value that 'Cardano.Tx.Graph.EmitSmokeSpec'
exercises; we ship the bytes through a temp file so the executable
can read them via a positional argument without a new on-disk fixture.
-}
s02CborBytes :: ByteString
s02CborBytes =
    BSL.toStrict (serialize (eraProtVerLow @ConwayEra) S02.tx)

{- | Serialized ConwayEra CBOR of the fixture-14 @S14.tx@ builder
(T105 / S5). Same datum body as fixtures 12 + 13; the behaviour
under test is what the exe writes to stderr when fixture 14's
@rules.yaml@ registers a wrong-shape blueprint against the
SwapOrder script hash. The CBOR ships through a temp file so the
executable consumes it via a positional argument; no on-disk
@tx.cbor@ lives under the fixture directory.
-}
s14CborBytes :: ByteString
s14CborBytes =
    BSL.toStrict (serialize (eraProtVerLow @ConwayEra) S14.tx)

{- | Drop a single trailing @\\n@ off a ByteString (Unix line-ending
convention). Used by the fixture-14 stderr-substring assertion so
@expected.stderr@ can ship its single WARN line as one logical line
followed by a terminating newline without breaking the
@isInfixOf@ match.
-}
stripTrailingNewline :: ByteString -> ByteString
stripTrailingNewline bs
    | BS.null bs = bs
    | BS.last bs == 0x0A = BS.init bs
    | otherwise = bs

----------------------------------------------------------------------
-- Subprocess helpers
----------------------------------------------------------------------

-- | Spawn an external program, capture stdout + stderr, return exit code.
runExe :: FilePath -> [String] -> IO (ExitCode, ByteString, ByteString)
runExe prog args = do
    let cp =
            (proc prog args)
                { std_in = NoStream
                , std_out = CreatePipe
                , std_err = CreatePipe
                }
    withCreateProcess cp $ \_mStdin mStdout mStderr ph ->
        case (mStdout, mStderr) of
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

{- | Same as 'runExe' but feeds the supplied bytes on the spawned
process's stdin. The CBOR payloads we use are small enough that the
write-then-close-then-read pattern fits inside the OS pipe buffer.
-}
runExeWithStdin ::
    FilePath -> [String] -> ByteString -> IO (ExitCode, ByteString, ByteString)
runExeWithStdin prog args input = do
    let cp =
            (proc prog args)
                { std_in = CreatePipe
                , std_out = CreatePipe
                , std_err = CreatePipe
                }
    withCreateProcess cp $ \mStdin mStdout mStderr ph ->
        case (mStdin, mStdout, mStderr) of
            (Just hIn, Just hOut, Just hErr) -> do
                BS.hPut hIn input
                hClose hIn
                out <- BS.hGetContents hOut
                err <- BS.hGetContents hErr
                hClose hOut
                hClose hErr
                code <- waitForProcess ph
                pure (code, out, err)
            _ ->
                fail $
                    "runExeWithStdin: pipes not created for " <> prog

-- | Non-zero exit detector.
isFailure :: ExitCode -> Bool
isFailure ExitSuccess = False
isFailure (ExitFailure _) = True
