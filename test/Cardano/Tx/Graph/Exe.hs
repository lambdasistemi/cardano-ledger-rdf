{- |
Module      : Cardano.Tx.Graph.Exe
Description : Run the built @cq-rdf@ executable from a spec.
License     : Apache-2.0
-}
module Cardano.Tx.Graph.Exe (
    withCqRdf,
    runExe,
    runExeWithStdin,
    runWithStdin,
) where

import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import System.Environment (lookupEnv)
import System.Exit (ExitCode)
import System.IO (hClose)
import System.Process (
    CreateProcess (..),
    StdStream (..),
    proc,
    waitForProcess,
    withCreateProcess,
 )
import Test.Hspec (Spec, it, pendingWith, runIO)

{- | Run the examples against @CQ_RDF_EXE@, or report them pending
when it is not set.
-}
withCqRdf :: (FilePath -> Spec) -> Spec
withCqRdf examples = do
    mCqRdf <- runIO (lookupEnv "CQ_RDF_EXE")
    case mCqRdf of
        Just cqRdf@(_ : _) -> examples cqRdf
        _ ->
            it "skipped — CQ_RDF_EXE not set" $
                pendingWith "CQ_RDF_EXE is required for exe-level tests."

runExe :: FilePath -> [String] -> IO (ExitCode, ByteString, ByteString)
runExe prog args = runExeWithStdin prog args BS.empty

runExeWithStdin ::
    FilePath -> [String] -> ByteString -> IO (ExitCode, ByteString, ByteString)
runExeWithStdin prog args = runWithStdin (proc prog args)

-- | Run a process with the given standard input, capturing both outputs.
runWithStdin ::
    CreateProcess -> ByteString -> IO (ExitCode, ByteString, ByteString)
runWithStdin process input = do
    let piped =
            process
                { std_in = CreatePipe
                , std_out = CreatePipe
                , std_err = CreatePipe
                }
    withCreateProcess piped $ \mStdin mStdout mStderr ph ->
        case (mStdin, mStdout, mStderr) of
            (Just hIn, Just hOut, Just hErr) -> do
                BS.hPut hIn input
                hClose hIn
                out <- BS.hGetContents hOut
                err <- BS.hGetContents hErr
                code <- waitForProcess ph
                pure (code, out, err)
            _ -> fail "runWithStdin: pipes not created"
