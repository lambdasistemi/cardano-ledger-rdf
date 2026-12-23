{- |
Module      : Cardano.Tx.Graph.CliDocsSpec
Description : The documentation quotes the program and walks the pin workflow.
License     : Apache-2.0

The help blocks of @docs\/cq-rdf.md@ are what the built executable
prints, so a changed option cannot be left undocumented. The reference
page of the package format walks publisher @rules check@, @rules id@,
then consumer @shacl --rules --identity@ on the Amaru treasury case
study, with the identity the documented shell recipe gives for it.
-}
module Cardano.Tx.Graph.CliDocsSpec (spec) where

import Control.Monad (forM_)
import Data.ByteString.Char8 qualified as BS8
import Data.Char (isSpace)
import Data.List (dropWhileEnd, isInfixOf)
import Data.Text qualified as Text
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import Test.Hspec (Spec, describe, it, runIO, shouldBe, shouldSatisfy)

import Cardano.Tx.Graph.Exe (runExe, withCqRdf)

import Fixtures.RuleSet.Support (shellIdentity)
import Fixtures.RuleSet.Transactions (caseStudyPackage, caseStudyRoot)

spec :: Spec
spec = describe "docs-pin-workflow" $ withCqRdf $ \cqRdf -> do
    cliPage <- runIO (readFile "docs/cq-rdf.md")
    formatPage <- runIO (readFile "docs/rule-set-package.md")
    readme <- runIO (readFile (caseStudyRoot </> "README.md"))

    describe "docs/cq-rdf.md" $ do
        forM_ [["shacl"], ["rules", "check"], ["rules", "id"], ["verify"]] $ \command ->
            it ("quotes the help of cq-rdf " <> unwords command) $ do
                (code, out, _) <- runExe cqRdf (command <> ["--help"])
                code `shouldBe` ExitSuccess
                squeezed cliPage `shouldSatisfy` isInfixOf (squeezed (BS8.unpack out))

        forM_ ["--rules", "--identity", "rules check", "rules id", "`--shapes` is deprecated"] $ \word ->
            it ("mentions " <> word) $
                cliPage `shouldSatisfy` isInfixOf word

    describe "docs/rule-set-package.md" $ do
        it "walks the pin workflow on the case study package, with its real identity" $ do
            identity <- Text.unpack <$> shellIdentity (caseStudyRoot </> caseStudyPackage)
            forM_
                [ "cq-rdf rules check"
                , "cq-rdf rules id"
                , "cq-rdf shacl --rules"
                , "--identity " <> identity
                ]
                $ \needle -> formatPage `shouldSatisfy` isInfixOf needle

    describe "the case study README" $
        it "names the package and the commands that check it" $
            forM_ [caseStudyPackage, "rules check", "shacl --rules", "attested-disbursement"] $ \needle ->
                readme `shouldSatisfy` isInfixOf needle
  where
    -- a help line may end in a space that an editor drops from the page
    squeezed = unlines . map (dropWhileEnd isSpace) . lines . trim
    trim = dropWhileEnd isSpace . dropWhile isSpace
