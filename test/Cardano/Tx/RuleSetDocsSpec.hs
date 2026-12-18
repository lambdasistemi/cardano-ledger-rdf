{- |
Module      : Cardano.Tx.RuleSetDocsSpec
Description : The reference page states every requirement and names the test that covers it.
License     : Apache-2.0

@docs\/rule-set-package.md@ has one table row for each requirement of
the specification (@specs\/106-rule-set-package\/spec.md@): the
requirement's name, the rule, and the specification module that covers
it. The row's module must hold a @describe@ of that name. The identity
pipeline of the page is run here against a fixture package and must give
the identity the library gives.
-}
module Cardano.Tx.RuleSetDocsSpec (spec) where

import Control.Exception (IOException, try)
import Control.Monad (forM_)
import Data.Char (isAlphaNum, toLower)
import Data.List (isInfixOf, isPrefixOf)
import Data.Text qualified as Text
import System.Directory (makeAbsolute)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.Process (readCreateProcessWithExitCode, shell)
import Test.Hspec (
    Spec,
    describe,
    expectationFailure,
    it,
    runIO,
    shouldBe,
    shouldSatisfy,
 )

import Cardano.Tx.RuleSet (packageIdentity, renderPackageIdentity)

import Fixtures.RuleSet.Support (packagesRoot)

page, specification :: FilePath
page = "docs/rule-set-package.md"
specification = "specs/106-rule-set-package/spec.md"

-- | The requirement names of the specification's table.
requirementNames :: String -> [String]
requirementNames text =
    [ name
    | line <- section
    , name : _ <- [cells line]
    , name /= "name"
    , not (null name)
    , all (\c -> isAlphaNum c || c == '-') name
    , not ("---" `isPrefixOf` name)
    ]
  where
    section =
        takeWhile (not . ("## Rejection" `isPrefixOf`))
            . dropWhile (not . ("## Requirements" `isPrefixOf`))
            $ lines text

-- | The cells of a table row.
cells :: String -> [String]
cells = map trim . splitOn '|' . dropWhile (== '|')
  where
    trim = reverse . dropWhile (== ' ') . reverse . dropWhile (== ' ')
    splitOn c s = case break (== c) s of
        (a, []) -> [a]
        (a, _ : rest) -> a : splitOn c rest

-- | The contents of a file, or nothing at all when it is not there yet.
readOrEmpty :: FilePath -> IO String
readOrEmpty path = either (\(_ :: IOException) -> "") id <$> try (readFile path)

spec :: Spec
spec = describe "docs-reference" $ do
    text <- runIO (readOrEmpty page)
    requirements <- runIO (requirementNames <$> readFile specification)
    let rows = [cells line | line <- lines text, "|" `isPrefixOf` line]
        rowFor name =
            [row | row@(first : _) <- rows, filter (/= '`') first == name]

    it "reads the requirement names of the specification" $
        length requirements `shouldBe` 20

    describe "every requirement has a row with its rule and the specification that covers it" $
        forM_ requirements $ \name ->
            it name $
                case rowFor name of
                    [_ : rule : covered : _] -> do
                        rule `shouldSatisfy` (not . null)
                        let modules = words (filter (`notElem` ("`," :: String)) covered)
                        modules `shouldSatisfy` (not . null)
                        forM_ modules $ \moduleName -> do
                            source <- readOrEmpty ("test/Cardano/Tx" </> moduleName <> ".hs")
                            source `shouldSatisfy` isInfixOf ("describe \"" <> name <> "\"")
                    other -> expectationFailure (name <> ": " <> show (length other) <> " rows")

    it "names each refusal reason"
        $ forM_
            [ "malformed manifest"
            , "unknown format version"
            , "unsupported vocabulary"
            , "unsupported construct"
            , "missing file"
            , "path escaping the package"
            , "symbolic link"
            , "identity mismatch"
            , "undecodable example transaction"
            , "unreadable file"
            , "limit exceeded"
            ]
        $ \reason -> map toLower text `shouldSatisfy` isInfixOf reason

    it "maps each key of the wallet's rule set file to its version 1 form" $
        forM_ ["version", "shapes", "overlay", "blueprints", "evidence"] $ \key ->
            [row | row@(first : _) <- rows, first == "`" <> key <> "`", length row >= 3]
                `shouldSatisfy` (not . null)

    it "is in the navigation of the site" $
        readOrEmpty "mkdocs.yml" >>= (`shouldSatisfy` isInfixOf "rule-set-package.md")

    it "is linked from the vocabulary page" $
        readOrEmpty "docs/vocab.md" >>= (`shouldSatisfy` isInfixOf "rule-set-package.md")

    it "is linked from the shacl section of the cq-rdf page" $ do
        cq <- readOrEmpty "docs/cq-rdf.md"
        let afterShacl =
                dropWhile
                    (not . (\l -> "#" `isPrefixOf` l && "shacl" `isInfixOf` map toLower l))
                    (lines cq)
        afterShacl `shouldSatisfy` (not . null)
        unlines afterShacl `shouldSatisfy` isInfixOf "rule-set-package.md"

    it "gives an identity pipeline that produces the identity the library gives" $ do
        let fenced =
                takeWhile (/= "```")
                    . drop 1
                    . dropWhile (/= "```sh")
                    . dropWhile (not . isInfixOf "Reproducing an identity")
                    $ lines text
        fenced `shouldSatisfy` (not . null)
        absolute <- makeAbsolute (packagesRoot </> "payments")
        (code, out, err) <-
            readCreateProcessWithExitCode
                (shell ("cd '" <> absolute <> "' && (" <> unlines fenced <> ")"))
                ""
        (code, err) `shouldBe` (ExitSuccess, "")
        packageIdentity absolute >>= \case
            Right identity ->
                Text.strip (Text.pack out) `shouldBe` renderPackageIdentity identity
            Left _ -> expectationFailure "the fixture package has no identity"
