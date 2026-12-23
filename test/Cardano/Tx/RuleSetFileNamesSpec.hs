{- |
Module      : Cardano.Tx.RuleSetFileNamesSpec
Description : A package's names are UTF-8 bytes, whatever the reader's locale.
License     : Apache-2.0

A name of a package is the bytes the directory holds, read as UTF-8. The
loader is asked for names that are not UTF-8, and the built @cq-rdf@ is
started once in each locale of 'locales', on packages with names outside
ASCII, with every expectation stated independently of the locale.
-}
module Cardano.Tx.RuleSetFileNamesSpec (spec) where

import Control.Exception (IOException, try)
import Control.Monad (forM_, unless)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.List (isPrefixOf)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as Text
import Foreign.C.String (CString, withCString)
import Foreign.C.Types (CInt (..))
import Foreign.Ptr (Ptr, nullPtr)
import System.Directory (
    createDirectory,
    createFileLink,
    emptyPermissions,
    renameFile,
    setPermissions,
 )
import System.Environment (getEnvironment, lookupEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import System.Process (CreateProcess (..), proc)
import Test.Hspec (
    Spec,
    describe,
    expectationFailure,
    it,
    pendingWith,
    shouldBe,
    shouldSatisfy,
 )

import Cardano.Tx.Graph.Exe (runWithStdin, withCqRdf)
import Cardano.Tx.RuleSet (
    PackageIdentity,
    PackageRefusal (..),
    RefusalFile (..),
    RefusalReason (..),
    loadRuleSetPackage,
    packageIdentity,
    renderPackageIdentity,
    renderPackageRefusal,
    validateWithPackage,
 )
import Cardano.Tx.Shacl qualified as Shacl

import Fixtures.RuleSet.Support (
    copyTree,
    packagesRoot,
    shellIdentity,
    shouldLoad,
    withPackageCopy,
 )

spec :: Spec
spec = do
    describe "names-are-utf-8-bytes" bytesSpec
    describe "not-utf-8-is-refused-by-name" notUtf8Spec
    describe "same-answer-in-every-locale" localeSpec

-- * The names the loader reads

{- | A byte that is not UTF-8 is written in a 'FilePath' as the lone
surrogate @U+DC00 + byte@, so @"a\\xDCE9"@ is the two bytes @61 E9@.
-}
bytesSpec :: Spec
bytesSpec = do
    it "orders entries by their bytes, not by their characters" $
        -- the byte 80 comes before the bytes E2 80 8B of U+200B, though
        -- the character U+200B comes before the surrogate U+DC80
        withPackageCopy "minimal" $ \root -> do
            writeFile (root </> "x\x200B") ""
            writeFile (root </> "x\xDC80") ""
            loadRuleSetPackage Nothing root >>= \case
                Left refusal ->
                    refusalFile refusal `shouldBe` AtFile "x\xDC80"
                Right _ -> expectationFailure "the package loaded"

    it "opens a root whose name is not UTF-8" $
        withSystemTempDirectory "names" $ \tmp -> do
            let root = tmp </> "r\xDCE9gle"
            copyTree (packagesRoot </> "minimal") root
            loadRuleSetPackage Nothing root >>= shouldLoad
            committed <- identityOf (packagesRoot </> "minimal")
            identityOf root >>= (`shouldBe` committed)

notUtf8Spec :: Spec
notUtf8Spec = do
    forM_ notUtf8 $ \(what, name, shown) ->
        it ("shows the bytes of " <> what) $
            withPackageCopy "minimal" $ \root -> do
                writeFile (root </> name) ""
                printed root >>= (`shouldBe` refusedName shown)

    it "prints two names that differ in such a byte differently" $ do
        let refusalOf name =
                withPackageCopy "minimal" $ \root -> do
                    writeFile (root </> name) ""
                    printed root
        first <- refusalOf "a\xDCE8"
        second <- refusalOf "a\xDCE9"
        first `shouldSatisfy` (/= second)

    it "refuses an empty directory with such a name" $
        withPackageCopy "minimal" $ \root -> do
            createDirectory (root </> "d\xDCE9")
            printed root >>= (`shouldBe` refusedName "d\\x{dce9}")

    it "names the whole path, whose other parts are read as UTF-8" $
        withPackageCopy "minimal" $ \root -> do
            createDirectory (root </> "\233")
            writeFile (root </> "\233" </> "a\xDCFF") ""
            printed root >>= (`shouldBe` refusedName "\233/a\\x{dcff}")

    it "gives such a package no identity" $
        withPackageCopy "minimal" $ \root -> do
            writeFile (root </> "a\xDCE9") ""
            packageIdentity root >>= \case
                Left refusal ->
                    refusalReason refusal `shouldBe` UnrepresentablePath
                Right found -> expectationFailure (show found)
  where
    notUtf8 =
        [ ("a single byte", "a\xDCE9.txt", "a\\x{dce9}.txt")
        , ("a sequence cut short at the end", "a\xDCC3", "a\\x{dcc3}")
        , ("an overlong form", "\xDCC0\xDCAF", "\\x{dcc0}\\x{dcaf}")
        ,
            ( "an encoded surrogate"
            , "\xDCED\xDCA0\xDC80"
            , "\\x{dced}\\x{dca0}\\x{dc80}"
            )
        ]

printed :: FilePath -> IO Text
printed root =
    loadRuleSetPackage Nothing root >>= \case
        Left refusal -> pure (renderPackageRefusal refusal)
        Right _ -> fail "the package loaded"

refusedName :: Text -> Text
refusedName shown =
    "\"" <> shown <> "\": path with a newline or a byte outside printable UTF-8"

identityOf :: FilePath -> IO PackageIdentity
identityOf root =
    packageIdentity root
        >>= either (fail . Text.unpack . renderPackageRefusal) pure

-- * The program in every locale

-- | The locales the program is started in.
locales :: [String]
locales = ["C", "POSIX", "C.UTF-8", "en_US.ISO-8859-1"]

foreign import ccall unsafe "locale.h newlocale"
    c_newlocale :: CInt -> CString -> Ptr () -> IO (Ptr ())

foreign import ccall unsafe "locale.h freelocale"
    c_freelocale :: Ptr () -> IO ()

{- | Runs the example in a locale that is installed. A process asked for
one that is not falls back to @C@ without a word, so the example would
pass without saying anything. Inside a Nix build the locales are the
check's own inputs and a missing one is a failure; elsewhere it is
reported as pending.
-}
inLocale :: String -> IO () -> IO ()
inLocale locale example = do
    installed <- withCString locale $ \name -> do
        -- 1 is the mask of one locale category: any of them will do
        handle <- c_newlocale 1 name nullPtr
        if handle == nullPtr
            then pure False
            else True <$ c_freelocale handle
    home <- lookupEnv "HOME"
    if installed
        then example
        else do
            let why = "the locale " <> locale <> " is not installed"
            unless (home /= Just "/homeless-shelter") $
                expectationFailure why
            pendingWith why

-- | Runs @cq-rdf@ with every locale setting replaced by the given one.
runIn ::
    String ->
    FilePath ->
    [String] ->
    ByteString ->
    IO (ExitCode, ByteString, ByteString)
runIn locale cqRdf args input = do
    inherited <- getEnvironment
    let others =
            [ setting
            | setting@(key, _) <- inherited
            , not ("LC_" `isPrefixOf` key)
            , key `notElem` ["LANG", "LANGUAGE"]
            ]
    runWithStdin
        (proc cqRdf args){env = Just (("LC_ALL", locale) : others)}
        input

-- | The three commands that load a package.
commands :: FilePath -> [(String, [String])]
commands root =
    [ ("rules id", ["rules", "id", root])
    , ("rules check", ["rules", "check", root])
    , ("shacl --rules", ["shacl", "--rules", root])
    ]

{- | A copy of @minimal@ in a directory, a rule file, an example and a
message of it named outside ASCII, the directory too.
-}
withAccentedPackage :: (FilePath -> IO a) -> IO a
withAccentedPackage action =
    withSystemTempDirectory "names" $ \tmp -> do
        let root = tmp </> "r\232gles"
        copyTree (packagesRoot </> "minimal") root
        renameFile
            (root </> "rules/payment-minimum.shacl.ttl")
            (root </> "rules/r\232gle.shacl.ttl")
        renameFile
            (root </> "examples/small-payment.hex")
            (root </> "examples/d\233faut.hex")
        replaceIn
            (root </> "rule-set.json")
            "rules/payment-minimum"
            "rules/r\232gle"
        replaceIn
            (root </> "rule-set.json")
            "examples/small-payment"
            "examples/d\233faut"
        replaceIn
            (root </> "rules/r\232gle.shacl.ttl")
            "under 10 ada"
            "moins de 10 ada, trop d\233pouill\233"
        action root

replaceIn :: FilePath -> Text -> Text -> IO ()
replaceIn path old new = do
    text <- Text.decodeUtf8 <$> BS.readFile path
    unless (old `Text.isInfixOf` text) $
        fail (path <> " does not hold " <> Text.unpack old)
    BS.writeFile path (Text.encodeUtf8 (Text.replace old new text))

utf8Lines :: [Text] -> ByteString
utf8Lines = Text.encodeUtf8 . Text.unlines

localeSpec :: Spec
localeSpec = withCqRdf $ \cqRdf -> do
    forM_ locales $ \locale -> describe locale $ do
        it "gives the identity of the committed package that holds é" $
            inLocale locale $ do
                let root = packagesRoot </> "payments"
                expected <- shellIdentity root
                runIn locale cqRdf ["rules", "id", root] ""
                    >>= ( `shouldBe`
                            (ExitSuccess, utf8Lines [expected], "")
                        )

        it "checks a package whose rule and example names are not ASCII" $
            inLocale locale $
                withAccentedPackage $ \root -> do
                    identity <- renderPackageIdentity <$> identityOf root
                    let report =
                            utf8Lines
                                [ "identity: " <> identity
                                , "package: minimal 1.0.0"
                                , "vocabulary: https://lambdasistemi.github.io/\
                                  \cardano-ledger-rdf/vocab/cardano/\
                                  \transactions 0.1.0-phaseA"
                                , "ok: rules/r\232gle.shacl.ttl: \
                                  \examples/d\233faut.hex: fires"
                                , "ok: rules/r\232gle.shacl.ttl: \
                                  \examples/large-payment.hex: silent"
                                , "result: all 2 examples hold"
                                ]
                    runIn locale cqRdf ["rules", "id", root] ""
                        >>= ( `shouldBe`
                                (ExitSuccess, utf8Lines [identity], "")
                            )
                    runIn locale cqRdf ["rules", "check", root] ""
                        >>= (`shouldBe` (ExitSuccess, report, ""))

        it "judges a graph with that package" $
            inLocale locale $
                withAccentedPackage $ \root -> do
                    transaction <-
                        BS.readFile (root </> "examples/d\233faut.hex")
                    (ExitSuccess, graph, _) <-
                        runIn "C" cqRdf ["body", "-"] transaction
                    report <- libraryReport root graph
                    report `shouldSatisfy` BS.isInfixOf (Text.encodeUtf8 "d\233pouill\233")
                    runIn locale cqRdf ["shacl", "--rules", root] graph
                        >>= (`shouldBe` (ExitFailure 1, report, ""))

        forM_ refusals $ \(what, damage, line) ->
            it ("refuses " <> what) $
                inLocale locale $
                    withAccentedPackage $ \root -> do
                        damage root
                        forM_ (commands root) $ \(command, args) -> do
                            found <- runIn locale cqRdf args ""
                            (command, found)
                                `shouldBe` ( command
                                           ,
                                               ( ExitFailure 2
                                               , ""
                                               , utf8Lines [line]
                                               )
                                           )

        it "refuses a file it may not read, in the same words" $
            inLocale locale $
                withAccentedPackage $ \root -> do
                    let locked = root </> "rules/r\232gle.shacl.ttl"
                    setPermissions locked emptyPermissions
                    try (BS.readFile locked) >>= \case
                        Right _ ->
                            pendingWith "this user reads files without permission"
                        Left (_ :: IOException) ->
                            forM_ (commands root) $ \(_, args) -> do
                                reference <- runIn "C.UTF-8" cqRdf args ""
                                found@(code, out, err) <-
                                    runIn locale cqRdf args ""
                                found `shouldBe` reference
                                (code, out) `shouldBe` (ExitFailure 2, "")
                                err
                                    `shouldSatisfy` BS.isPrefixOf
                                        ( Text.encodeUtf8
                                            "\"rules/r\232gle.shacl.ttl\": \
                                            \unreadable file: "
                                        )
                                err
                                    `shouldSatisfy` BS.isInfixOf
                                        (Text.encodeUtf8 "/r\232gles/")
  where
    refusals =
        [
            ( "a link"
            , \root -> createFileLink "rule-set.json" (root </> "lien-\233")
            , "\"lien-\233\": symbolic link"
            )
        ,
            ( "a name that is not UTF-8"
            , \root -> writeFile (root </> "caf\xDCE9.txt") ""
            , refusedName "caf\\x{dce9}.txt"
            )
        ,
            ( "a character that cannot be listed"
            , \root -> writeFile (root </> "a\x200B\233") ""
            , refusedName "a\\x{200b}\233"
            )
        ,
            ( "a missing file"
            , \root ->
                replaceIn
                    (root </> "rule-set.json")
                    "rules/r\232gle"
                    "rules/absent\233e"
            , "\"rules/absent\233e.shacl.ttl\": missing file"
            )
        ]

-- | The report the library gives for a graph, as the program writes it.
libraryReport :: FilePath -> ByteString -> IO ByteString
libraryReport root graph = do
    package <-
        loadRuleSetPackage Nothing root
            >>= either (fail . Text.unpack . renderPackageRefusal) pure
    either (fail . Text.unpack . Shacl.renderRefusal) (pure . Shacl.renderReport) $
        Shacl.readTurtleGraph Shacl.defaultLimits "stdin" graph
            >>= validateWithPackage Shacl.defaultLimits package
