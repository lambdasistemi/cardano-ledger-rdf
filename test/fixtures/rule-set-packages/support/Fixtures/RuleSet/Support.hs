{- |
Module      : Fixtures.RuleSet.Support
Description : Helpers shared by the rule set package specs.
License     : Apache-2.0

Fixture packages are copied into a temporary directory before a spec
changes them, so the committed packages stay as they are.
-}
module Fixtures.RuleSet.Support (
    fixturesRoot,
    packagesRoot,
    releasedPackage,
    withPackageCopy,
    copyTree,
    readJson,
    writeJson,
    mutateManifest,
    setManifestField,
    removeManifestField,
    manifestPath,
    shellIdentity,
    Step (..),
    editAt,
    setAt,
    deleteAt,
    shouldLoad,
) where

import Control.Monad (forM_, unless)
import Data.Aeson (Value (..))
import Data.Aeson qualified as Aeson
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap (KeyMap)
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString.Lazy qualified as LBS
import Data.Foldable (toList)
import Data.Text (Text)
import Data.Text qualified as Text
import System.Directory (
    Permissions,
    copyFile,
    createDirectoryIfMissing,
    doesDirectoryExist,
    getPermissions,
    listDirectory,
    setOwnerReadable,
    setOwnerSearchable,
    setOwnerWritable,
    setPermissions,
 )
import System.Exit (ExitCode (..))
import System.FilePath (takeDirectory, (</>))
import System.IO.Temp (withSystemTempDirectory)
import System.Process (readCreateProcessWithExitCode, shell)
import Test.Hspec (Expectation, expectationFailure)

import Cardano.Tx.RuleSet (PackageRefusal, RuleSetPackage, renderPackageRefusal)

-- | The directory holding every rule set fixture.
fixturesRoot :: FilePath
fixturesRoot = "test/fixtures/rule-set-packages"

-- | The directory holding the fixture packages.
packagesRoot :: FilePath
packagesRoot = fixturesRoot </> "packages"

{- | A package as it was released before its examples were given producers for
all their inputs, kept byte for byte.
-}
releasedPackage :: FilePath -> FilePath
releasedPackage name = fixturesRoot </> "released-before-172" </> name

-- | The manifest of a package directory.
manifestPath :: FilePath -> FilePath
manifestPath root = root </> "rule-set.json"

{- | Runs an action over a temporary copy of a fixture package. The copy
is a directory called @package@ inside a fresh temporary directory.
-}
withPackageCopy :: String -> (FilePath -> IO a) -> IO a
withPackageCopy name action =
    withSystemTempDirectory "rule-set-package" $ \tmp -> do
        let root = tmp </> "package"
        copyTree (packagesRoot </> name) root
        action root

{- | Copies a directory tree of regular files.

Every copied file and directory is left readable and writable by its owner,
whatever the mode of the source. In the build sandbox the sources are
read-only store files and @copyFile@ keeps their mode, so without this a
spec that rewrites a copy is refused. A spec that wants a file unreadable
sets that itself, after the copy.
-}
copyTree :: FilePath -> FilePath -> IO ()
copyTree from to = do
    createDirectoryIfMissing True to
    ownerAccess (setOwnerSearchable True) to
    entries <- listDirectory from
    forM_ entries $ \entry -> do
        let source = from </> entry
        isDirectory <- doesDirectoryExist source
        if isDirectory
            then copyTree source (to </> entry)
            else do
                createDirectoryIfMissing True (takeDirectory (to </> entry))
                copyFile source (to </> entry)
                ownerAccess id (to </> entry)

-- | Gives the owner read and write access, keeping every other bit.
ownerAccess :: (Permissions -> Permissions) -> FilePath -> IO ()
ownerAccess extra path = do
    permissions <- getPermissions path
    setPermissions path
        . extra
        . setOwnerReadable True
        . setOwnerWritable True
        $ permissions

-- | Reads a JSON file.
readJson :: FilePath -> IO Value
readJson path =
    Aeson.eitherDecodeFileStrict' path >>= either fail pure

-- | Writes a JSON value.
writeJson :: FilePath -> Value -> IO ()
writeJson path = LBS.writeFile path . Aeson.encode

-- | Rewrites the manifest of a package directory.
mutateManifest :: FilePath -> (KeyMap Value -> KeyMap Value) -> IO ()
mutateManifest root change = do
    value <- readJson (manifestPath root)
    case value of
        Object object -> writeJson (manifestPath root) (Object (change object))
        _ -> fail "the fixture manifest is not an object"

-- | Sets one key of the manifest.
setManifestField :: Text -> Value -> KeyMap Value -> KeyMap Value
setManifestField key = KeyMap.insert (Key.fromText key)

-- | Removes one key of the manifest.
removeManifestField :: Text -> KeyMap Value -> KeyMap Value
removeManifestField = KeyMap.delete . Key.fromText

{- | The identity of a package directory as the documented shell pipeline
gives it: one @sha256sum@ line per regular file, sorted by path bytes,
hashed again. This is the independent oracle: it shares no code with
the library.
-}
shellIdentity :: FilePath -> IO Text
shellIdentity root = do
    (code, out, err) <-
        readCreateProcessWithExitCode
            (shell (identityPipeline root))
            ""
    unless (code == ExitSuccess) $ fail ("identity pipeline failed: " <> err)
    pure ("sha256:" <> Text.strip (Text.pack out))

{- | The pipeline of the reference page, run in a package directory. No
file name is handed to sha256sum: each file is hashed through standard
input and the listing line is written from the raw relative path, so
there is nothing to escape or to mistake for an option.
-}
identityPipeline :: FilePath -> String
identityPipeline root =
    "cd '"
        <> root
        <> "' && "
        <> "find . -type f -print0 | LC_ALL=C sort -z"
        <> " | xargs -0 -n1 sh -c"
        <> " 'h=$(sha256sum < \"$1\" | cut -d\" \" -f1);"
        <> " printf \"%s  %s\\n\" \"$h\" \"${1#./}\"' sh"
        <> " | sha256sum | cut -d\" \" -f1"

-- | A step into a JSON value: an object key or an array index.
data Step = K Text | I Int

{- | Rewrites the manifest at a path of steps. The function gets the
value there, if any, and answers the value to put, or nothing to delete.
-}
editAt ::
    FilePath -> [Step] -> (Maybe Value -> Maybe Value) -> IO ()
editAt root path change = do
    value <- readJson (manifestPath root)
    case update path change (Just value) of
        Just edited -> writeJson (manifestPath root) edited
        Nothing -> fail "the edit deleted the whole manifest"

update ::
    [Step] -> (Maybe Value -> Maybe Value) -> Maybe Value -> Maybe Value
update [] change value = change value
update (K key : rest) change (Just (Object object)) =
    Just . Object $
        case update rest change (KeyMap.lookup (Key.fromText key) object) of
            Nothing -> KeyMap.delete (Key.fromText key) object
            Just inner -> KeyMap.insert (Key.fromText key) inner object
update (I index : rest) change (Just (Array items)) =
    Just . Aeson.toJSON . concat $
        [ if position == index
            then maybe [] pure (update rest change (Just item))
            else [item]
        | (position, item) <- zip [0 ..] (toList items)
        ]
update (K key : rest) change Nothing =
    case update rest change Nothing of
        Nothing -> Nothing
        Just inner -> Just (Aeson.object [Key.fromText key Aeson..= inner])
update _ _ other = other

-- | Puts a value at a path of the manifest.
setAt :: FilePath -> [Step] -> Value -> IO ()
setAt root path value = editAt root path (const (Just value))

-- | Deletes the value at a path of the manifest.
deleteAt :: FilePath -> [Step] -> IO ()
deleteAt root path = editAt root path (const Nothing)

-- | Fails the test with the refusal if a package was refused.
shouldLoad :: Either PackageRefusal RuleSetPackage -> Expectation
shouldLoad = \case
    Right _ -> pure ()
    Left refusal -> expectationFailure (Text.unpack (renderPackageRefusal refusal))
