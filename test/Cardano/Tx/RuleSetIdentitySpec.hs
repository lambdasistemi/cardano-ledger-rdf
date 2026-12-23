{- |
Module      : Cardano.Tx.RuleSetIdentitySpec
Description : The identity of a rule set package, against the documented shell pipeline.
License     : Apache-2.0

The identities of the fixture packages are those of the conformance
index. Every run asks the documented shell pipeline (@find@, @sort@,
@sha256sum@) again for three of them, so what the index records is not
only what the library says. The properties say what the identity does
and does not depend on.
-}
module Cardano.Tx.RuleSetIdentitySpec (spec) where

import Control.Monad (forM, forM_)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BS8
import Data.List (isPrefixOf, sort, stripPrefix)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Time.Calendar (fromGregorian)
import Data.Time.Clock (UTCTime (..))
import System.Directory (
    createDirectoryIfMissing,
    createDirectoryLink,
    doesDirectoryExist,
    getPermissions,
    listDirectory,
    removeFile,
    renameFile,
    setModificationTime,
    setOwnerExecutable,
    setPermissions,
    withCurrentDirectory,
 )
import System.Exit (ExitCode (..))
import System.FilePath (takeDirectory, (</>))
import System.IO.Temp (withSystemTempDirectory)
import System.Process (readCreateProcessWithExitCode, shell)
import Test.Hspec (
    Expectation,
    Spec,
    describe,
    it,
    shouldBe,
    shouldNotBe,
    shouldSatisfy,
 )
import Test.Hspec.QuickCheck (modifyMaxSuccess)
import Test.QuickCheck (
    Gen,
    elements,
    forAll,
    ioProperty,
    listOf,
    listOf1,
    property,
    shuffle,
    vectorOf,
    (===),
 )

import Cardano.Tx.RuleSet (
    PackageIdentity,
    PackageRefusal (..),
    RefusalFile (..),
    RefusalReason (..),
    RuleSetPackage (..),
    identityOfListing,
    loadRuleSetPackage,
    packageIdentity,
    parsePackageIdentity,
    renderPackageIdentity,
    renderPackageRefusal,
 )

import Fixtures.RuleSet.Conformance (
    ConformanceCase (..),
    ConformanceIndex (..),
    Outcome (..),
    readIndex,
 )
import Fixtures.RuleSet.Support (
    packagesRoot,
    shellIdentity,
    shouldLoad,
    withPackageCopy,
 )

fixturePackages :: [String]
fixturePackages = ["minimal", "payments", "wallet"]

-- | The identities the conformance index records, by package name.
recorded :: IO [(String, Text)]
recorded = do
    index <- readIndex >>= either (fail . Text.unpack) pure
    pure
        [ (name, renderPackageIdentity identity)
        | ConformanceCase
            { casePackage = (stripPrefix "packages/" -> Just name)
            , caseOutcome = Loads identity
            } <-
            indexCases index
        ]

-- | The identity recorded for one fixture package.
recordedFor :: String -> IO Text
recordedFor name =
    recorded
        >>= maybe (fail ("no recorded identity for " <> name)) pure
            . lookup name

{- | Endings a path can carry and still name the same thing, one of them
a mixed run.
-}
rootEndings :: [String]
rootEndings = ["/", "//", "/.", "/.//./"]

{- | A directory given this way is a package that loads and has this
identity.
-}
isPackage :: FilePath -> Text -> Expectation
isPackage root expected = do
    identity <- rendered root
    (root, identity) `shouldBe` (root, expected)
    loadRuleSetPackage Nothing root >>= shouldLoad

-- | Every regular file of a directory, package-relative.
filesOf :: FilePath -> IO [FilePath]
filesOf root = go ""
  where
    go prefix = do
        entries <- sort <$> listDirectory (root </> prefix)
        fmap concat . forM entries $ \entry -> do
            let relative = if null prefix then entry else prefix </> entry
            isDirectory <- doesDirectoryExist (root </> relative)
            if isDirectory then go relative else pure [relative]

rendered :: FilePath -> IO Text
rendered root =
    packageIdentity root >>= \case
        Right identity -> pure (renderPackageIdentity identity)
        Left refusal -> fail (Text.unpack (renderPackageRefusal refusal))

spec :: Spec
spec = describe "rule set package identity" $ do
    describe "identity-listing" $ do
        forM_ fixturePackages $ \name -> do
            it (name <> " has the identity recorded from the documented pipeline") $ do
                golden <- lookup name <$> recorded
                identity <- rendered (packagesRoot </> name)
                golden `shouldBe` Just identity

            it (name <> " has the identity the documented pipeline gives now") $ do
                expected <- shellIdentity (packagesRoot </> name)
                identity <- rendered (packagesRoot </> name)
                identity `shouldBe` expected

        it "sorts by the bytes of the whole path, not directory by directory" $ do
            -- notes.txt and notes/readme.txt: '.' sorts before '/'
            files <- filesOf (packagesRoot </> "payments")
            let bytesOrder = sort (map BS8.pack files)
            map BS8.pack files `shouldNotBe` bytesOrder
            expected <- shellIdentity (packagesRoot </> "payments")
            identity <- rendered (packagesRoot </> "payments")
            identity `shouldBe` expected

        it "counts every regular file, referenced or not" $
            withPackageCopy "payments" $ \root -> do
                before <- rendered root
                removeFile (root </> "notes.txt")
                after <- rendered root
                after `shouldNotBe` before

        modifyMaxSuccess (const 25) $
            it "is what the pipeline gives for any listing" $
                forAll listingGen $ \listing ->
                    ioProperty . withSystemTempDirectory "identity" $ \dir -> do
                        forM_ listing $ \(path, bytes) -> do
                            createDirectoryIfMissing True (takeDirectory (dir </> path))
                            BS.writeFile (dir </> path) bytes
                        fromFiles <- rendered dir
                        expected <- shellIdentity dir
                        pure (fromFiles === expected)

        forM_
            [ ("a leading dash", "-b")
            , ("a dash alone", "-")
            , ("two dashes", "--")
            , ("a space", "a b/c d")
            , ("a backslash", "back\\slash/x")
            , ("a quote and a star", "it's/*")
            , ("non-ASCII letters", "caf\233/\955.txt")
            ]
            $ \(what, path) ->
                it ("is what the pipeline gives for a name with " <> what) $
                    withSystemTempDirectory "identity" $ \dir -> do
                        createDirectoryIfMissing True (takeDirectory (dir </> path))
                        BS.writeFile (dir </> path) "x"
                        BS.writeFile (dir </> "plain") "y"
                        fromFiles <- rendered dir
                        expected <- shellIdentity dir
                        fromFiles `shouldBe` expected

    describe "real-root-unchanged" $
        forM_ fixturePackages $ \name ->
            it (name <> " keeps its identity, bare and with each ending") $ do
                golden <- recordedFor name
                forM_ ("" : rootEndings) $ \ending ->
                    ((packagesRoot </> name) <> ending) `isPackage` golden

    describe "parent-link-unchanged" $
        it "a package below a linked directory keeps its identity" $ do
            golden <- recordedFor "payments"
            withPackageCopy "payments" $ \root ->
                withSystemTempDirectory "parent-link" $ \dir -> do
                    createDirectoryLink (takeDirectory root) (dir </> "above")
                    forM_ ("" : rootEndings) $ \ending ->
                        ((dir </> "above" </> "package") <> ending)
                            `isPackage` golden

    describe "root-spelling-kept" $
        forM_ [".", "./", "./."] $ \spelling ->
            it (spelling <> " inside a package directory is that package") $ do
                golden <- recordedFor "payments"
                withPackageCopy "payments" $ \root ->
                    withCurrentDirectory root $
                        spelling `isPackage` golden

    describe "identity-stable" $ do
        it "does not depend on the order of the listing" $
            property . forAll listingGen $ \listing ->
                forAll (shuffle listing) $ \shuffled ->
                    (identityOfListing shuffled, identityOfListing listing /= identityOfListing [])
                        === (identityOfListing listing, True)

        it "does not change when an empty directory is added" $
            withPackageCopy "minimal" $ \root -> do
                before <- rendered root
                createDirectoryIfMissing True (root </> "empty/nested")
                rendered root >>= (`shouldBe` before)

        it "does not depend on file creation order, timestamps or permissions" $
            withPackageCopy "payments" $ \root ->
                withSystemTempDirectory "recreated" $ \tmp -> do
                    original <- rendered root
                    expected <- shellIdentity root
                    original `shouldBe` expected
                    files <- filesOf root
                    let recreated = tmp </> "package"
                    forM_ (reverse files) $ \file -> do
                        createDirectoryIfMissing True (takeDirectory (recreated </> file))
                        BS.readFile (root </> file) >>= BS.writeFile (recreated </> file)
                    forM_ (zip files [1 :: Integer ..]) $ \(file, n) -> do
                        setModificationTime
                            (recreated </> file)
                            (UTCTime (fromGregorian (2001 + fromIntegral n) 1 1) 0)
                        permissions <- getPermissions (recreated </> file)
                        setPermissions
                            (recreated </> file)
                            (setOwnerExecutable (even n) permissions)
                    rendered recreated >>= (`shouldBe` original)

        it "changes with any byte of any file" $
            withPackageCopy "payments" $ \root -> do
                original <- rendered root
                files <- filesOf root
                forM_ files $ \file -> do
                    bytes <- BS.readFile (root </> file)
                    BS.writeFile (root </> file) (flipLastByte bytes)
                    changed <- rendered root
                    (file, changed == original) `shouldBe` (file, False)
                    BS.writeFile (root </> file) bytes
                rendered root >>= (`shouldBe` original)

        it "changes with any path" $
            withPackageCopy "payments" $ \root -> do
                original <- rendered root
                files <- filesOf root
                forM_ files $ \file -> do
                    renameFile (root </> file) (root </> (file <> "x"))
                    changed <- rendered root
                    (file, changed == original) `shouldBe` (file, False)
                    renameFile (root </> (file <> "x")) (root </> file)
                rendered root >>= (`shouldBe` original)

        it "changes when two files swap their bytes" $
            withPackageCopy "payments" $ \root -> do
                original <- rendered root
                a <- BS.readFile (root </> "notes.txt")
                b <- BS.readFile (root </> "README.md")
                BS.writeFile (root </> "notes.txt") b
                BS.writeFile (root </> "README.md") a
                rendered root >>= (`shouldNotBe` original)

        it "changes when an empty file is added" $
            withPackageCopy "payments" $ \root -> do
                original <- rendered root
                BS.writeFile (root </> "empty") BS.empty
                rendered root >>= (`shouldNotBe` original)

        it "refuses a path with a newline" $
            withPackageCopy "payments" $ \root -> do
                BS.writeFile (root </> "two\nlines") "x"
                packageIdentity root
                    >>= (`shouldSatisfy` refusedFor (AtFile "two\nlines"))

        it "refuses a path with a control character" $
            withPackageCopy "payments" $ \root -> do
                BS.writeFile (root </> "bell\a") "x"
                packageIdentity root
                    >>= (`shouldSatisfy` refusedFor (AtFile "bell\a"))

    describe "identity-pin" $ do
        it "refuses a different identity, naming both" $
            withPackageCopy "payments" $ \root -> do
                actual <- either (fail . show) pure =<< packageIdentity root
                wrong <- minimalIdentity
                wrong `shouldNotBe` actual
                result <- loadRuleSetPackage (Just wrong) root
                case result of
                    Left refusal@(PackageRefusal AtRoot (IdentityMismatch expected found)) -> do
                        (expected, found) `shouldBe` (wrong, actual)
                        let line = renderPackageRefusal refusal
                        line `shouldSatisfy` Text.isInfixOf (renderPackageIdentity wrong)
                        line `shouldSatisfy` Text.isInfixOf (renderPackageIdentity actual)
                    other -> fail ("expected an identity mismatch, got " <> either show (const "a package") other)

        it "loads the package when the identity is right" $
            withPackageCopy "payments" $ \root -> do
                actual <- either (fail . show) pure =<< packageIdentity root
                result <- loadRuleSetPackage (Just actual) root
                fmap packageId result `shouldBe` Right actual

        it "loads the package when no identity is pinned" $
            withPackageCopy "payments" $ \root -> do
                actual <- either (fail . show) pure =<< packageIdentity root
                result <- loadRuleSetPackage Nothing root
                fmap packageId result `shouldBe` Right actual

    describe "publication" $
        it "a package published as an archive unpacks to the same identity, which pins it" $
            withPackageCopy "payments" $ \root ->
                withSystemTempDirectory "archive" $ \tmp -> do
                    original <- rendered root
                    let archive = tmp </> "package.tar.gz"
                        unpacked = tmp </> "unpacked"
                    createDirectoryIfMissing True unpacked
                    (packed, _, packErr) <-
                        readCreateProcessWithExitCode
                            (shell ("tar -czf '" <> archive <> "' -C '" <> takeDirectory root <> "' package"))
                            ""
                    (packed, packErr) `shouldBe` (ExitSuccess, "")
                    (unpackedCode, _, unpackErr) <-
                        readCreateProcessWithExitCode
                            (shell ("tar -xzf '" <> archive <> "' -C '" <> unpacked <> "'"))
                            ""
                    (unpackedCode, unpackErr) `shouldBe` (ExitSuccess, "")
                    rendered (unpacked </> "package") >>= (`shouldBe` original)
                    pinned <- either (fail . show) pure =<< packageIdentity root
                    loadRuleSetPackage (Just pinned) (unpacked </> "package")
                        >>= shouldLoad

    describe "identity text" $ do
        it "renders as sha256: and 64 lowercase hex digits" $
            withPackageCopy "minimal" $ \root -> do
                text <- rendered root
                text `shouldSatisfy` Text.isPrefixOf "sha256:"
                Text.length text `shouldBe` 71
                Text.unpack (Text.drop 7 text)
                    `shouldSatisfy` all (`elem` ("0123456789abcdef" :: String))

        it "parses what it renders" $
            property . forAll listingGen $ \listing ->
                let identity = identityOfListing listing
                 in parsePackageIdentity (renderPackageIdentity identity)
                        === Right identity

        forM_
            [ ("without the prefix", Text.replicate 64 "a")
            , ("with another algorithm", "sha512:" <> Text.replicate 64 "a")
            , ("with uppercase digits", "sha256:" <> Text.replicate 64 "A")
            , ("too short", "sha256:" <> Text.replicate 63 "a")
            , ("too long", "sha256:" <> Text.replicate 65 "a")
            , ("with a non-hex digit", "sha256:" <> Text.replicate 63 "a" <> "g")
            , ("with trailing space", "sha256:" <> Text.replicate 64 "a" <> " ")
            ]
            $ \(what, text) ->
                it ("refuses text " <> what) $
                    parsePackageIdentity text `shouldSatisfy` isLeft'
  where
    isLeft' = either (const True) (const False)
    refusedFor file = \case
        Left (PackageRefusal found _) -> found == file
        Right _ -> False
    flipLastByte bytes
        | BS.null bytes = BS.singleton 1
        | otherwise = BS.init bytes <> BS.singleton (BS.last bytes + 1)
    minimalIdentity :: IO PackageIdentity
    minimalIdentity =
        either (fail . show) pure =<< packageIdentity (packagesRoot </> "minimal")

-- | Listings with names that tell byte order from directory order.
listingGen :: Gen [(FilePath, ByteString)]
listingGen = do
    names <- listOf1 nameGen
    let distinct = uniqueByPrefix (dedupe names)
    forM distinct $ \name -> do
        bytes <- BS.pack <$> listOf (elements [0, 1, 10, 32, 65, 255])
        pure (name, bytes)
  where
    dedupe = foldr (\x acc -> if x `elem` acc then acc else x : acc) []
    -- a name may not be a directory of another
    uniqueByPrefix names =
        [n | n <- names, not (any (\m -> m /= n && (n <> "/") `isPrefixOf` m) names)]
    nameGen = do
        parts <- listOf1 partGen
        pure (foldr1 (</>) (take 3 parts))
    partGen = do
        n <- elements [1 .. 3]
        vectorOf n (elements ("ab-._é \\*'$" :: String))
            >>= \cs -> pure (if cs `elem` [".", ".."] then "a" <> cs else cs)
