{- |
Module      : Cardano.Tx.RuleSetRefusalSpec
Description : Every refusal of a rule set package, one test per reason.
License     : Apache-2.0

Each test copies the @payments@ fixture package, breaks it in one way and
loads it. The package loads whole or is refused: the expected value is a
'PackageRefusal' naming the file and a reason, never a partial package. An
unbroken copy is loaded first, so a refusal below is caused by the break.
-}
module Cardano.Tx.RuleSetRefusalSpec (spec) where

import Control.Exception (IOException, try)
import Control.Monad (forM_, replicateM_, (>=>))
import Data.Aeson (Value (..))
import Data.Aeson qualified as Aeson
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BS8
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import System.Directory (
    createDirectoryIfMissing,
    createDirectoryLink,
    createFileLink,
    doesDirectoryExist,
    emptyPermissions,
    listDirectory,
    removeFile,
    setPermissions,
    withCurrentDirectory,
 )
import System.FilePath ((</>))
import System.IO (IOMode (AppendMode), withBinaryFile)
import System.IO.Temp (withSystemTempDirectory)
import System.Process (callProcess)
import System.Timeout (timeout)
import Test.Hspec (
    Expectation,
    Spec,
    describe,
    expectationFailure,
    it,
    pendingWith,
    runIO,
    shouldBe,
    shouldSatisfy,
 )
import Test.QuickCheck (
    Gen,
    elements,
    forAll,
    ioProperty,
    listOf1,
    property,
    (===),
 )

import Cardano.Tx.RuleSet (
    PackageRefusal (..),
    RefusalFile (..),
    RefusalReason (..),
    RuleSetPackage (..),
    loadRuleSetPackage,
    packageIdentity,
    renderPackageRefusal,
 )
import Cardano.Tx.Shacl qualified as Shacl

import Fixtures.RuleSet.Support (
    Step (..),
    deleteAt,
    manifestPath,
    mutateManifest,
    removeManifestField,
    setAt,
    setManifestField,
    shouldLoad,
    withPackageCopy,
 )

manifestFile :: RefusalFile
manifestFile = AtFile "rule-set.json"

-- | The result of loading a broken copy of a package.
loadBroken ::
    String ->
    (FilePath -> IO ()) ->
    IO (Either PackageRefusal RuleSetPackage)
loadBroken base breakIt =
    withPackageCopy base $ \root -> do
        breakIt root
        loadRuleSetPackage Nothing root

{- | One refusal: the file it names, a test of the reason, and what the
one-line rendering must show.
-}
refuses ::
    String ->
    (FilePath -> IO ()) ->
    RefusalFile ->
    (RefusalReason -> Bool) ->
    Spec
refuses label breakIt file reasonOk =
    it label $
        loadBroken "payments" breakIt >>= \case
            Right _ -> expectationFailure "the package was loaded"
            Left refusal -> do
                refusalFile refusal `shouldBe` file
                refusalReason refusal `shouldSatisfy` reasonOk
                oneLineNaming file refusal

oneLineNaming :: RefusalFile -> PackageRefusal -> Expectation
oneLineNaming file refusal = do
    let line = renderPackageRefusal refusal
    length (Text.lines line) `shouldBe` 1
    case file of
        AtFile path
            | '\n' `notElem` path ->
                line `shouldSatisfy` Text.isInfixOf (Text.pack path)
        AtFile _ -> pure ()
        AtRoot -> line `shouldSatisfy` Text.isInfixOf "package root"

{- | Endings a path can carry and still name the same thing, one of them
a mixed run.
-}
rootEndings :: [String]
rootEndings = ["/", "//", "/.", "/.//./"]

-- | Any run of those endings.
endingRunGen :: Gen String
endingRunGen = concat <$> listOf1 (elements ["/", "/."])

-- | The file and the reason of a refusal, or nothing for a result.
refusedAs ::
    Either PackageRefusal a -> Maybe (RefusalFile, RefusalReason)
refusedAs = \case
    Left (PackageRefusal file reason) -> Just (file, reason)
    Right _ -> Nothing

-- | The loader and the identity both refuse a root, this way.
refusesBoth :: FilePath -> (RefusalFile, RefusalReason) -> Expectation
refusesBoth root expected = do
    loaded <- loadRuleSetPackage Nothing root
    identity <- packageIdentity root
    (root, refusedAs loaded, refusedAs identity)
        `shouldBe` (root, Just expected, Just expected)

-- | Runs an action over a symbolic link to a copy of a valid package.
withRootLink :: (FilePath -> IO a) -> IO a
withRootLink action =
    withPackageCopy "minimal" $ \root ->
        withSystemTempDirectory "root-link" $ \dir -> do
            createDirectoryLink root (dir </> "link")
            action (dir </> "link")

-- | Runs an action over a symbolic link that points nowhere.
withDanglingLink :: (FilePath -> IO a) -> IO a
withDanglingLink action =
    withSystemTempDirectory "root-link" $ \dir -> do
        createDirectoryLink (dir </> "nowhere") (dir </> "link")
        action (dir </> "link")

-- | A malformed manifest whose detail names the key.
malformed :: String -> (FilePath -> IO ()) -> Text -> Spec
malformed label breakIt key =
    refuses
        label
        breakIt
        manifestFile
        ( \case
            MalformedManifest detail -> key `Text.isInfixOf` detail
            _ -> False
        )

-- | A path in the manifest that leaves the package, naming the path.
escapes :: String -> (FilePath -> IO ()) -> Text -> Spec
escapes label breakIt path =
    refuses
        label
        breakIt
        manifestFile
        ( \case
            PathEscapesPackage found -> found == path
            _ -> False
        )

spec :: Spec
spec = describe "rule set package refusals" $ do
    describe "control" $ do
        it "loads the unbroken fixture packages" $
            forM_ ["minimal", "payments", "wallet"] $ \name ->
                withPackageCopy name $
                    loadRuleSetPackage Nothing >=> shouldLoad

    describe "manifest-at-root" $ do
        refuses
            "a directory without the manifest is refused naming it"
            (removeFile . manifestPath)
            manifestFile
            (== MissingFile)
        it "a package root that is a regular file is refused as not a directory" $
            withPackageCopy "minimal" $ \root ->
                loadRuleSetPackage Nothing (root </> "rule-set.json") >>= \case
                    Left refusal -> do
                        refusalFile refusal `shouldBe` AtRoot
                        refusalReason refusal `shouldBe` MissingFile
                    Right _ -> expectationFailure "the package was loaded"
        it "a package root that is a symbolic link is refused by name" $
            withPackageCopy "minimal" $ \root ->
                withSystemTempDirectory "root-link" $ \dir -> do
                    createDirectoryLink root (dir </> "link")
                    loadRuleSetPackage Nothing (dir </> "link") >>= \case
                        Left refusal -> do
                            refusalFile refusal `shouldBe` AtRoot
                            refusalReason refusal `shouldBe` SymbolicLink
                            renderPackageRefusal refusal
                                `shouldSatisfy` Text.isInfixOf "symbolic link"
                        Right _ -> expectationFailure "the package was loaded"
        it "a package identity is refused for a root that is a symbolic link" $
            withPackageCopy "minimal" $ \root ->
                withSystemTempDirectory "root-link" $ \dir -> do
                    createDirectoryLink root (dir </> "link")
                    packageIdentity (dir </> "link") >>= \case
                        Left refusal -> refusalReason refusal `shouldBe` SymbolicLink
                        Right _ -> expectationFailure "an identity was given"
        forM_ rootEndings $ \ending -> do
            it ("the loader refuses a linked root given as link" <> ending) $
                withRootLink $ \link ->
                    loadRuleSetPackage Nothing (link <> ending)
                        >>= (`shouldBe` Just (AtRoot, SymbolicLink))
                            . refusedAs
            it ("no identity is given for a root given as link" <> ending) $
                withRootLink $ \link ->
                    packageIdentity (link <> ending)
                        >>= (`shouldBe` Just (AtRoot, SymbolicLink))
                            . refusedAs
        it "a linked root is refused after any run of those endings" $
            property . forAll endingRunGen $ \ending ->
                ioProperty . withRootLink $ \link -> do
                    let root = link <> ending
                        linked = Just (AtRoot, SymbolicLink)
                    loaded <- loadRuleSetPackage Nothing root
                    identity <- packageIdentity root
                    pure $
                        (refusedAs loaded, refusedAs identity)
                            === (linked, linked)
        forM_ ("" : rootEndings) $ \ending ->
            it ("a link that points nowhere is refused as link" <> ending) $
                withDanglingLink $ \link ->
                    (link <> ending) `refusesBoth` (AtRoot, SymbolicLink)
        forM_ rootEndings $ \ending ->
            it ("a regular file as file" <> ending <> " is not a directory") $
                withPackageCopy "minimal" $ \root ->
                    (manifestPath root <> ending)
                        `refusesBoth` (AtRoot, MissingFile)
        it "the empty path does not exist, even inside a package" $
            withPackageCopy "minimal" $ \root ->
                withCurrentDirectory root $
                    "" `refusesBoth` (AtRoot, MissingFile)
        -- each ending alone is a spelling of the filesystem root
        forM_ rootEndings $ \spelling ->
            it (spelling <> " is the filesystem root, refused at an entry") $
                -- inside a package, so reading "." instead would load it
                withPackageCopy "minimal" $ \root ->
                    withCurrentDirectory root $ do
                        -- reading "/" stops at its first link or special file
                        outcome <-
                            timeout (60 * 1000000) $
                                (,)
                                    <$> loadRuleSetPackage Nothing spelling
                                    <*> packageIdentity spelling
                        case outcome of
                            Nothing ->
                                expectationFailure "the read did not finish"
                            Just (loaded, identity) -> do
                                refusedAs loaded `shouldSatisfy` atAnEntry
                                refusedAs identity `shouldSatisfy` atAnEntry
        it "a package root that does not exist is refused" $
            loadRuleSetPackage Nothing "test/fixtures/no-such-package"
                >>= \case
                    Left (PackageRefusal found reason) -> do
                        found `shouldSatisfy` (`elem` [AtRoot, manifestFile])
                        reason `shouldBe` MissingFile
                    Right _ -> expectationFailure "the package was loaded"

    describe "manifest-json" $ do
        refuses
            "text that is not JSON"
            (\root -> BS.writeFile (manifestPath root) "not json")
            manifestFile
            isMalformed
        refuses
            "JSON that is not an object"
            (\root -> BS.writeFile (manifestPath root) "[]")
            manifestFile
            isMalformed
        refuses
            "bytes that are not UTF-8"
            (\root -> BS.writeFile (manifestPath root) (BS.pack [0x7b, 0xff, 0xfe, 0x7d]))
            manifestFile
            isMalformed
        malformed
            "an unknown key"
            (\root -> mutateManifest root (setManifestField "extra" (Bool True)))
            "extra"
        malformed
            "a repeated key"
            ( \root -> do
                text <- TextEncoding.decodeUtf8 <$> BS.readFile (manifestPath root)
                BS.writeFile (manifestPath root) . TextEncoding.encodeUtf8 $
                    Text.replace
                        "\"name\": \"payments\","
                        "\"name\": \"payments\", \"name\": \"payments\","
                        text
            )
            "name"
        forM_ ["format", "name", "version", "vocabulary", "evidence", "rules"] $ \key ->
            malformed
                ("a missing key: " <> Text.unpack key)
                (\root -> mutateManifest root (removeManifestField key))
                key

    describe "format-version"
        $ forM_
            [ ("the number 2", Aeson.toJSON (2 :: Int), "2")
            , ("the number 0", Aeson.toJSON (0 :: Int), "0")
            , ("the text \"1\"", String "1", "1")
            , ("the number 1.5", Aeson.toJSON (1.5 :: Double), "1.5")
            ]
        $ \(what, value, shown) ->
            refuses
                ("format is " <> what)
                (\root -> setAt root [K "format"] value)
                manifestFile
                ( \case
                    UnknownFormatVersion found -> shown `Text.isInfixOf` found
                    _ -> False
                )

    describe "package-name-version" $ do
        forM_
            [ ("uppercase letters", String "Payments")
            , ("an underscore", String "pay_ments")
            , ("a space", String "pay ments")
            , ("an empty text", String "")
            , ("a number", Aeson.toJSON (7 :: Int))
            ]
            $ \(what, value) ->
                malformed
                    ("a name with " <> what)
                    (\root -> setAt root [K "name"] value)
                    "name"
        forM_
            [("an empty text", String ""), ("a number", Aeson.toJSON (3 :: Int))]
            $ \(what, value) ->
                malformed
                    ("a version that is " <> what)
                    (\root -> setAt root [K "version"] value)
                    "version"

    describe "vocabulary-binding" $ do
        forM_
            [ ("an unknown version", "https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano/transactions", "9.9.9")
            , ("an unknown ontology", "https://example.test/other", "0.1.0-phaseA")
            ]
            $ \(what, iri, version) ->
                refuses
                    ("a vocabulary with " <> what)
                    ( \root ->
                        setAt
                            root
                            [K "vocabulary"]
                            (Aeson.object ["iri" Aeson..= iri, "version" Aeson..= version])
                    )
                    manifestFile
                    ( \case
                        UnsupportedVocabulary foundIri foundVersion ->
                            (foundIri, foundVersion) == (iri, version)
                        _ -> False
                    )
        it "names both values of an unsupported pair on one line" $
            loadBroken
                "payments"
                ( \root ->
                    setAt
                        root
                        [K "vocabulary"]
                        (Aeson.object ["iri" Aeson..= ("https://example.test/other" :: Text), "version" Aeson..= ("3" :: Text)])
                )
                >>= \case
                    Left refusal -> do
                        let line = renderPackageRefusal refusal
                        line `shouldSatisfy` Text.isInfixOf "https://example.test/other"
                        line `shouldSatisfy` Text.isInfixOf "3"
                    Right _ -> expectationFailure "the package was loaded"
        forM_
            [ ("not an object", String "x", "vocabulary")
            , ("an empty object", Aeson.object [], "iri")
            , ("without a version", Aeson.object ["iri" Aeson..= ("x" :: Text)], "version")
            , ("without an iri", Aeson.object ["version" Aeson..= ("x" :: Text)], "iri")
            , ("with an unknown key", Aeson.object ["iri" Aeson..= ("x" :: Text), "version" Aeson..= ("y" :: Text), "extra" Aeson..= True], "extra")
            ]
            $ \(what, value, key) ->
                malformed
                    ("a vocabulary " <> what)
                    (\root -> setAt root [K "vocabulary"] value)
                    key

    describe "evidence-profile" $ do
        malformed
            "evidence that is not a list"
            (\root -> setAt root [K "evidence"] (String "overlay"))
            "evidence"
        malformed
            "an unknown evidence name"
            (\root -> setAt root [K "evidence"] (Aeson.toJSON ["bogus" :: Text]))
            "bogus"
        malformed
            "a repeated evidence name"
            (\root -> setAt root [K "evidence"] (Aeson.toJSON ["overlay", "overlay" :: Text]))
            "overlay"
        malformed
            "an evidence name that is not text"
            (\root -> setAt root [K "evidence"] (Aeson.toJSON [3 :: Int]))
            "evidence"
        malformed
            "overlay evidence without an overlay key"
            (\root -> mutateManifest root (removeManifestField "overlay"))
            "overlay"
        it "accepts an empty evidence list and every evidence name" $
            forM_ [[], ["resolved-inputs", "overlay", "typed-datums"]] $ \names ->
                withPackageCopy "payments" $ \root -> do
                    setAt root [K "evidence"] (Aeson.toJSON (names :: [Text]))
                    loadRuleSetPackage Nothing root
                        >>= shouldLoad

    describe "overlay-file" $ do
        malformed
            "an overlay that is not text"
            (\root -> setAt root [K "overlay"] (Aeson.toJSON (3 :: Int)))
            "overlay"
        refuses
            "an overlay with owl:imports"
            ( \root ->
                BS.appendFile
                    (root </> "overlay/operator.ttl")
                    "@prefix owl: <http://www.w3.org/2002/07/owl#> .\n<https://example.test/o> owl:imports <https://example.test/other> .\n"
            )
            (AtFile "overlay/operator.ttl")
            isInvalid
        refuses
            "an overlay that is not Turtle"
            (\root -> BS.writeFile (root </> "overlay/operator.ttl") "this is not turtle")
            (AtFile "overlay/operator.ttl")
            isInvalid

    describe "blueprints-by-script" $ do
        forM_
            [ ("uppercase digits", String (Text.replicate 56 "A"))
            , ("55 digits", String (Text.replicate 55 "a"))
            , ("57 digits", String (Text.replicate 57 "a"))
            , ("a non-hex digit", String (Text.replicate 55 "a" <> "g"))
            ]
            $ \(what, value) ->
                malformed
                    ("a script of " <> what)
                    (\root -> setAt root [K "blueprints", I 0, K "script"] value)
                    "script"
        malformed
            "the same script twice"
            ( \root ->
                let entry = Aeson.object ["script" Aeson..= Text.replicate 28 "07", "file" Aeson..= ("blueprints/order.cip57.json" :: Text)]
                 in setAt root [K "blueprints"] (Aeson.toJSON [entry, entry])
            )
            "script"
        malformed
            "blueprints that are not a list"
            (\root -> setAt root [K "blueprints"] (String "x"))
            "blueprints"
        malformed
            "a blueprint entry without a file"
            (\root -> deleteAt root [K "blueprints", I 0, K "file"])
            "file"
        malformed
            "a blueprint entry without a script"
            (\root -> deleteAt root [K "blueprints", I 0, K "script"])
            "script"
        malformed
            "a blueprint entry with an unknown key"
            (\root -> setAt root [K "blueprints", I 0, K "title"] (String "x"))
            "title"
        refuses
            "a blueprint that is not CIP-57"
            (\root -> BS.writeFile (root </> "blueprints/order.cip57.json") "{}")
            (AtFile "blueprints/order.cip57.json")
            isInvalid

    describe "rules-listed" $ do
        malformed
            "no rules"
            (\root -> setAt root [K "rules"] (Aeson.toJSON ([] :: [Value])))
            "rules"
        malformed
            "rules that are not a list"
            (\root -> setAt root [K "rules"] (String "x"))
            "rules"
        malformed
            "a rule without a file"
            (\root -> deleteAt root [K "rules", I 0, K "file"])
            "file"
        malformed
            "a rule without examples"
            (\root -> deleteAt root [K "rules", I 0, K "examples"])
            "examples"
        malformed
            "a rule with an unknown key"
            (\root -> setAt root [K "rules", I 0, K "title"] (String "x"))
            "title"
        malformed
            "a rule file that does not end in .shacl.ttl"
            (\root -> setAt root [K "rules", I 0, K "file"] (String "rules/payment-minimum.ttl"))
            "file"
        malformed
            "the same rule file twice"
            ( \root ->
                setAt
                    root
                    [K "rules", I 1, K "file"]
                    (String "rules/payment-minimum.shacl.ttl")
            )
            "rules/payment-minimum.shacl.ttl"
        refuses
            "a construct outside the supported SHACL subset"
            ( \root ->
                BS.readFile "tx-rdf-rules/test/corpus/refusals/sh-property.shacl.ttl"
                    >>= BS.writeFile (root </> "rules/payment-minimum.shacl.ttl")
            )
            (AtFile "rules/payment-minimum.shacl.ttl")
            ( \case
                UnsupportedConstruct _ -> True
                _ -> False
            )
        it "names the construct by the subset's own name" $ do
            source <- BS.readFile "tx-rdf-rules/test/corpus/refusals/sh-property.shacl.ttl"
            construct <- case Shacl.loadShapes Shacl.defaultLimits [("x.shacl.ttl", source)] of
                Left (Shacl.Refusal (Shacl.Unsupported name) _ _) -> pure name
                other -> fail ("the subset accepted the construct: " <> either show (const "a rule set") other)
            loadBroken
                "payments"
                (\root -> BS.writeFile (root </> "rules/payment-minimum.shacl.ttl") source)
                >>= \case
                    Left (PackageRefusal _ (UnsupportedConstruct found)) ->
                        found `shouldBe` construct
                    other -> fail ("unexpected: " <> either show (const "a package") other)
        refuses
            "a rule file that is not Turtle"
            (\root -> BS.writeFile (root </> "rules/payment-minimum.shacl.ttl") "this is not turtle")
            (AtFile "rules/payment-minimum.shacl.ttl")
            isInvalid

    describe "examples-both-kinds" $ do
        malformed
            "a rule without violating examples"
            (\root -> deleteAt root [K "rules", I 0, K "examples", K "violating"])
            "violating"
        malformed
            "a rule without satisfying examples"
            (\root -> deleteAt root [K "rules", I 0, K "examples", K "satisfying"])
            "satisfying"
        malformed
            "an empty violating list"
            (\root -> setAt root [K "rules", I 0, K "examples", K "violating"] (Aeson.toJSON ([] :: [Value])))
            "violating"
        malformed
            "an empty satisfying list"
            (\root -> setAt root [K "rules", I 0, K "examples", K "satisfying"] (Aeson.toJSON ([] :: [Value])))
            "satisfying"
        malformed
            "an example without a transaction"
            (\root -> deleteAt root [K "rules", I 0, K "examples", K "violating", I 0, K "transaction"])
            "transaction"
        malformed
            "producers that are not a list"
            (\root -> setAt root [K "rules", I 2, K "examples", K "violating", I 0, K "producers"] (String "x"))
            "producers"
        malformed
            "an example with an unknown key"
            (\root -> setAt root [K "rules", I 0, K "examples", K "violating", I 0, K "title"] (String "x"))
            "title"
        malformed
            "examples with an unknown key"
            (\root -> setAt root [K "rules", I 0, K "examples", K "neutral"] (Aeson.toJSON ([] :: [Value])))
            "neutral"

    describe "relative-paths" $ do
        forM_
            [ ("leaves by ..", "../outside.shacl.ttl")
            , ("is absolute", "/etc/outside.shacl.ttl")
            , ("has an empty segment", "rules//payment-minimum.shacl.ttl")
            , ("has a . segment", "rules/./payment-minimum.shacl.ttl")
            , ("starts with ./", "./rules/payment-minimum.shacl.ttl")
            , ("has a backslash", "rules\\payment-minimum.shacl.ttl")
            , ("ends with a separator", "rules/payment-minimum.shacl.ttl/")
            , ("steps out and back in", "rules/../rules/payment-minimum.shacl.ttl")
            ]
            $ \(what, path) ->
                escapes
                    ("a rule file path that " <> what)
                    (\root -> setAt root [K "rules", I 0, K "file"] (String path))
                    path
        forM_
            [ ("overlay", [K "overlay"])
            , ("blueprint file", [K "blueprints", I 0, K "file"])
            , ("example transaction", [K "rules", I 0, K "examples", K "violating", I 0, K "transaction"])
            , ("example producer", [K "rules", I 2, K "examples", K "violating", I 0, K "producers", I 0])
            ]
            $ \(what, path) ->
                escapes
                    ("a " <> what <> " path that leaves the package")
                    (\root -> setAt root path (String "../outside"))
                    "../outside"
        refuses
            "a symbolic link in place of a referenced file"
            ( \root -> do
                removeFile (root </> "overlay/operator.ttl")
                createFileLink "../rules/payment-minimum.shacl.ttl" (root </> "overlay/operator.ttl")
            )
            (AtFile "overlay/operator.ttl")
            (== SymbolicLink)

    describe "relative-paths, files that are not regular files" $ do
        escapes
            "an overlay that names a directory"
            (\root -> setAt root [K "overlay"] (String "rules"))
            "rules"
        escapes
            "a rule file that names a directory"
            ( \root -> do
                createDirectoryIfMissing True (root </> "rules/dir.shacl.ttl")
                setAt root [K "rules", I 0, K "file"] (String "rules/dir.shacl.ttl")
            )
            "rules/dir.shacl.ttl"
        escapes
            "an example transaction that names a directory"
            (\root -> setAt root [K "rules", I 0, K "examples", K "violating", I 0, K "transaction"] (String "examples"))
            "examples"
        it "a named pipe in place of a referenced file is refused, never opened" $ do
            finished <-
                timeout 20_000_000 $
                    loadBroken
                        "payments"
                        ( \root -> do
                            let pipe = root </> "examples/payment-minimum/one-small.hex"
                            removeFile pipe
                            callProcess "mkfifo" [pipe]
                        )
            case finished of
                Nothing -> expectationFailure "loading blocked on a named pipe"
                Just (Right _) -> expectationFailure "the package was loaded"
                Just (Left refusal) -> do
                    refusalFile refusal
                        `shouldBe` AtFile "examples/payment-minimum/one-small.hex"
                    refusalReason refusal `shouldBe` SpecialFile
        it "a named pipe that nothing references is refused as well" $ do
            finished <-
                timeout 20_000_000 $
                    loadBroken "payments" (\root -> callProcess "mkfifo" [root </> "spare"])
            case finished of
                Nothing -> expectationFailure "loading blocked on a named pipe"
                Just (Right _) -> expectationFailure "the package was loaded"
                Just (Left refusal) -> do
                    refusalFile refusal `shouldBe` AtFile "spare"
                    refusalReason refusal `shouldBe` SpecialFile

    describe "missing-file"
        $ forM_
            [ ("a rule file", "rules/frozen-destination.shacl.ttl")
            , ("the overlay", "overlay/operator.ttl")
            , ("a blueprint", "blueprints/order.cip57.json")
            , ("an example transaction", "examples/payment-minimum/one-small.hex")
            , ("an example producer", "examples/spent-input-minimum/producer-small.hex")
            ]
        $ \(what, path) ->
            refuses
                ("a missing " <> what)
                (\root -> removeFile (root </> path))
                (AtFile path)
                (== MissingFile)

    describe "symbolic links" $ do
        refuses
            "a link to a file inside the package, in place of a rule"
            ( \root -> do
                removeFile (root </> "rules/frozen-destination.shacl.ttl")
                createFileLink "payment-minimum.shacl.ttl" (root </> "rules/frozen-destination.shacl.ttl")
            )
            (AtFile "rules/frozen-destination.shacl.ttl")
            (== SymbolicLink)
        refuses
            "a link to a file outside the package, in place of a rule"
            ( \root -> do
                removeFile (root </> "rules/frozen-destination.shacl.ttl")
                createFileLink "/etc/hostname" (root </> "rules/frozen-destination.shacl.ttl")
            )
            (AtFile "rules/frozen-destination.shacl.ttl")
            (== SymbolicLink)
        refuses
            "a link that points nowhere, unreferenced"
            (\root -> createFileLink "nowhere" (root </> "dangling"))
            (AtFile "dangling")
            (== SymbolicLink)
        refuses
            "a link to a directory, unreferenced"
            (\root -> createFileLink "rules" (root </> "notes/linked-rules"))
            (AtFile "notes/linked-rules")
            (== SymbolicLink)

    describe "identity-pin" $
        it "an identity that is not the package's is refused at the root" $
            withPackageCopy "payments" $ \root -> do
                other <- packageIdentity "test/fixtures/rule-set-packages/packages/minimal"
                wrong <- either (fail . show) pure other
                loadRuleSetPackage (Just wrong) root >>= \case
                    Left refusal -> do
                        refusalFile refusal `shouldBe` AtRoot
                        refusalReason refusal `shouldSatisfy` \case
                            IdentityMismatch expected _ -> expected == wrong
                            _ -> False
                        oneLineNaming AtRoot refusal
                    Right _ -> expectationFailure "the package was loaded"

    describe "undecodable-example" $ do
        refuses
            "an example transaction that is not a transaction"
            (\root -> BS.writeFile (root </> "examples/payment-minimum/one-small.hex") "not a transaction")
            (AtFile "examples/payment-minimum/one-small.hex")
            isUndecodable
        refuses
            "an empty example transaction"
            (\root -> BS.writeFile (root </> "examples/payment-minimum/one-small.hex") BS.empty)
            (AtFile "examples/payment-minimum/one-small.hex")
            isUndecodable
        refuses
            "a producer that is not a transaction"
            (\root -> BS.writeFile (root </> "examples/spent-input-minimum/producer-small.hex") "not a transaction")
            (AtFile "examples/spent-input-minimum/producer-small.hex")
            isUndecodable
        refuses
            "a text envelope with no cborHex"
            (\root -> BS.writeFile (root </> "examples/payment-minimum/two-large.json") "{\"type\": \"Tx ConwayEra\"}")
            (AtFile "examples/payment-minimum/two-large.json")
            isUndecodable

    describe "unreadable-file" $ do
        unreadable <- runIO readsWithoutPermission
        let denied label path file =
                it label $
                    if unreadable
                        then pendingWith "this user reads files without permission"
                        else
                            loadBroken
                                "payments"
                                (\root -> setPermissions (root </> path) emptyPermissions)
                                >>= \case
                                    Left refusal -> do
                                        refusalFile refusal `shouldBe` file
                                        refusalReason refusal `shouldSatisfy` isUnreadable
                                        oneLineNaming file refusal
                                    Right _ -> expectationFailure "the package was loaded"
        denied "a rule file the user may not read" "rules/payment-minimum.shacl.ttl" (AtFile "rules/payment-minimum.shacl.ttl")
        denied "the manifest the user may not read" "rule-set.json" manifestFile
        denied "an example transaction the user may not read" "examples/payment-minimum/one-small.hex" (AtFile "examples/payment-minimum/one-small.hex")

        it "keeps no descriptor of a file it then cannot read" $
            withPackageCopy "minimal" $ \root -> do
                counted <- doesDirectoryExist "/proc/self/fd"
                if not counted
                    then pendingWith "no /proc/self/fd to count descriptors in"
                    else do
                        let held = "rules/payment-minimum.shacl.ttl"
                            descriptors =
                                length <$> listDirectory "/proc/self/fd"
                            refuse =
                                loadRuleSetPackage Nothing root >>= \case
                                    Left refusal -> do
                                        refusalFile refusal `shouldBe` AtFile held
                                        refusalReason refusal
                                            `shouldSatisfy` isUnreadable
                                    Right _ ->
                                        expectationFailure "the package was loaded"
                        -- a file this process holds open for writing
                        -- opens, and then cannot be read
                        withBinaryFile (root </> held) AppendMode $ \_ -> do
                            before <- descriptors
                            replicateM_ 50 refuse
                            -- a finalizer may close one meanwhile, so
                            -- only a count that grew says anything
                            descriptors >>= (`shouldSatisfy` (< before + 10))
                        loadRuleSetPackage Nothing root >>= shouldLoad

    describe "limit-exceeded" $ do
        refuses
            "a rule file over the input limit"
            ( \root ->
                BS.writeFile
                    (root </> "rules/payment-minimum.shacl.ttl")
                    (BS8.replicate (Shacl.maxInputBytes Shacl.defaultLimits + 1) '#')
            )
            (AtFile "rules/payment-minimum.shacl.ttl")
            isLimit
        refuses
            "a manifest over the input limit"
            ( \root ->
                BS.writeFile
                    (manifestPath root)
                    (BS8.replicate (Shacl.maxInputBytes Shacl.defaultLimits + 1) ' ')
            )
            manifestFile
            isLimit
        refuses
            "an example transaction over the input limit"
            ( \root ->
                BS.writeFile
                    (root </> "examples/payment-minimum/one-small.hex")
                    (BS8.replicate (Shacl.maxInputBytes Shacl.defaultLimits + 1) '0')
            )
            (AtFile "examples/payment-minimum/one-small.hex")
            isLimit

    describe "refusal-names-file" $ do
        refuses
            "a path with a newline in the package"
            (\root -> BS.writeFile (root </> "two\nlines") "x")
            (AtFile "two\nlines")
            (== UnrepresentablePath)
        it "a refusal leaves no partial package" $
            -- a late failure (the last example) still refuses the whole package
            loadBroken
                "payments"
                (\root -> BS.writeFile (root </> "examples/order-amount/large-order.hex") "broken")
                >>= \case
                    Left (PackageRefusal (AtFile path) _) ->
                        path `shouldBe` "examples/order-amount/large-order.hex"
                    Left _ -> expectationFailure "the refusal does not name the file"
                    Right _ -> expectationFailure "the package was loaded"
        it "a refusal writes a name with repeated spaces exactly" $
            loadBroken
                "payments"
                (\root -> setAt root [K "overlay"] (String "overlay/a  b.ttl"))
                >>= \case
                    Left refusal -> do
                        refusalFile refusal `shouldBe` AtFile "overlay/a  b.ttl"
                        renderPackageRefusal refusal
                            `shouldSatisfy` Text.isInfixOf "\"overlay/a  b.ttl\""
                    Right _ -> expectationFailure "the package was loaded"
        it "a refusal writes a key with repeated spaces exactly" $
            loadBroken
                "payments"
                (\root -> mutateManifest root (setManifestField "x  y" (Number 1)))
                >>= \case
                    Left refusal ->
                        renderPackageRefusal refusal
                            `shouldSatisfy` Text.isInfixOf "\"x  y\""
                    Right _ -> expectationFailure "the package was loaded"
        it "a refusal writes a vocabulary value with repeated spaces exactly" $
            loadBroken
                "payments"
                (\root -> setAt root [K "vocabulary", K "version"] (String "0.1.0  x"))
                >>= \case
                    Left refusal ->
                        renderPackageRefusal refusal
                            `shouldSatisfy` Text.isInfixOf "\"0.1.0  x\""
                    Right _ -> expectationFailure "the package was loaded"
        it "a refusal of a name with a control character stays on one line" $
            loadBroken "payments" (\root -> BS.writeFile (root </> "tab\there") "x")
                >>= \case
                    Left refusal -> do
                        let line = renderPackageRefusal refusal
                        length (Text.lines line) `shouldBe` 1
                        line `shouldSatisfy` Text.isInfixOf "tab\\x{9}here"
                    Right _ -> expectationFailure "the package was loaded"
        it "a refusal renders on one line naming the reason" $
            loadBroken "payments" (\root -> removeFile (root </> "overlay/operator.ttl"))
                >>= \case
                    Left refusal ->
                        Text.toLower (renderPackageRefusal refusal)
                            `shouldSatisfy` Text.isInfixOf "missing"
                    Right _ -> expectationFailure "the package was loaded"
  where
    isMalformed = \case MalformedManifest _ -> True; _ -> False
    isInvalid = \case InvalidContent _ -> True; _ -> False
    isUndecodable = \case UndecodableExample _ -> True; _ -> False
    isUnreadable = \case UnreadableFile _ -> True; _ -> False
    isLimit = \case LimitExceeded _ -> True; _ -> False
    atAnEntry = \case Just (AtFile _, _) -> True; _ -> False

-- | Whether a file with no permission can still be read here.
readsWithoutPermission :: IO Bool
readsWithoutPermission =
    withPackageCopy "minimal" $ \root -> do
        let path = root </> "rule-set.json"
        setPermissions path emptyPermissions
        result <- try (BS.readFile path)
        pure (either (\(_ :: IOException) -> False) (const True) result)
