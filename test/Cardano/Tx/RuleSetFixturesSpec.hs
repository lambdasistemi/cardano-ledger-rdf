{- |
Module      : Cardano.Tx.RuleSetFixturesSpec
Description : The committed example transactions are what their builders produce.
License     : Apache-2.0

The transaction files of the rule set fixture packages are written by
"Fixtures.RuleSet.Transactions". Run the unit suite with
@RULE_SET_FIXTURES_WRITE=1@ to write them again; without it, the committed
bytes must equal the builders' output, so a fixture cannot drift from the
code that explains it.
-}
module Cardano.Tx.RuleSetFixturesSpec (spec) where

import Control.Monad (forM_)
import Data.ByteString qualified as BS
import System.Directory (createDirectoryIfMissing)
import System.Environment (lookupEnv)
import System.FilePath (takeDirectory, (</>))
import Test.Hspec (Spec, describe, it, runIO, shouldBe)

import Fixtures.RuleSet.Transactions (
    ExampleFile (..),
    caseStudyFiles,
    encodeExample,
    exampleFiles,
 )

spec :: Spec
spec = describe "rule set fixture transactions" $ do
    write <- runIO (lookupEnv "RULE_SET_FIXTURES_WRITE")
    forM_ (exampleFiles <> caseStudyFiles) $ \example -> do
        let path =
                exampleFileRoot example
                    </> exampleFilePackage example
                    </> exampleFilePath example
            bytes =
                encodeExample
                    (exampleFileEncoding example)
                    (exampleFileTx example)
        it (path <> " is what its builder produces") $ do
            case write of
                Just "1" -> do
                    createDirectoryIfMissing True (takeDirectory path)
                    BS.writeFile path bytes
                _ -> pure ()
            BS.readFile path >>= (`shouldBe` bytes)
