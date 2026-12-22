{- |
Module      : Cardano.Tx.Package.Tree
Description : Reading a package directory into memory, refusing what is not plain files.
License     : Apache-2.0

A directory of files read once into memory: every regular file with its
path relative to the root, and every directory. Each entry is classified
by its file status without following links and without opening it: a
symbolic link (the root included), a named pipe, a socket or a device anywhere refuses the
read, and only regular files are opened. A file over the byte limit, a
path that cannot be listed, and an entry that cannot be read refuse it
as well, naming the path.

The root is the entry its path names. Trailing @\/@ and @\/.@ name no
other entry, but the system follows a link that carries one, so they are
dropped before the root is looked at: @link\/@ is refused as @link@ is.
A @..@ segment is kept as written.

A name is the bytes the directory holds, read as UTF-8: the locale of the
process has no part in it. A byte of a name that is not UTF-8 stands in
its path as the lone surrogate @U+DC00 + byte@, so such a path is refused
and can still be named exactly. Only the root comes from the caller, as a
'FilePath': it is turned back into bytes by the file system encoding the
process decodes paths with.

The reader assumes a POSIX filesystem. It knows nothing about what the
files mean.
-}
module Cardano.Tx.Package.Tree (
    PackageTree (..),
    TreeRefusal (..),
    TreeReason (..),
    readPackageTree,
    representable,
) where

import Control.Exception (IOException, bracket, onException, try)
import Control.Monad (foldM)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.Char (isPrint)
import Data.List (sort)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import GHC.Foreign qualified as Foreign
import GHC.IO.Encoding (getFileSystemEncoding)
import GHC.IO.Encoding.Failure (CodingFailureMode (RoundtripFailure))
import GHC.IO.Encoding.UTF8 (mkUTF8)
import System.IO (hClose)
import System.IO.Error (ioeSetFileName)
import System.Posix.ByteString (RawFilePath)
import System.Posix.Directory.ByteString (
    closeDirStream,
    openDirStream,
    readDirStream,
 )
import System.Posix.Files.ByteString (
    getSymbolicLinkStatus,
    isDirectory,
    isRegularFile,
    isSymbolicLink,
 )
import System.Posix.IO.ByteString (
    OpenFileFlags (noctty, nonBlock),
    OpenMode (ReadOnly),
    closeFd,
    defaultFileFlags,
    fdToHandle,
    openFd,
 )

-- | What a directory holds.
data PackageTree = PackageTree
    { treeFiles :: Map FilePath ByteString
    -- ^ every regular file, by path relative to the root
    , treeDirectories :: Set FilePath
    -- ^ every directory below the root, by path relative to the root
    }
    deriving stock (Eq, Show)

-- | A refused read: the path (the root itself when absent) and why.
data TreeRefusal = TreeRefusal
    { treeRefusalPath :: Maybe FilePath
    -- ^ path relative to the root; 'Nothing' for the root itself
    , treeRefusalReason :: TreeReason
    -- ^ why
    }
    deriving stock (Eq, Show)

-- | Why a directory was not read.
data TreeReason
    = -- | the root is not a directory that exists
      TreeNotADirectory
    | -- | a symbolic link
      TreeSymbolicLink
    | -- | a named pipe, socket, device or other entry that is neither a
      -- regular file nor a directory
      TreeSpecialFile
    | -- | a path with a newline or another non-printable character
      TreeUnrepresentablePath
    | -- | a file longer than the limit, in bytes
      TreeOverLimit Int
    | -- | an entry or directory that cannot be read, with the system's words
      TreeUnreadable Text
    deriving stock (Eq, Show)

{- | Whether a path can be listed: printable characters only, so no
newline, no control character and no byte that is not text.
-}
representable :: FilePath -> Bool
representable = all isPrint

{- | The regular files and the directories at a directory, refusing a file
longer than the given number of bytes. A root that is a symbolic link is
refused, also when its path ends in @\/@ or @\/.@.
-}
readPackageTree ::
    Int -> FilePath -> IO (Either TreeRefusal PackageTree)
readPackageTree limit given =
    try status >>= \case
        Right (root, found)
            | isSymbolicLink found ->
                pure (Left (TreeRefusal Nothing TreeSymbolicLink))
            | isDirectory found ->
                walk
                    limit
                    (Entry root "")
                    (PackageTree Map.empty Set.empty)
            | otherwise -> pure (Left (TreeRefusal Nothing TreeNotADirectory))
        Left (_ :: IOException) ->
            pure (Left (TreeRefusal Nothing TreeNotADirectory))
  where
    status = do
        root <- encodeRoot (namedEntry given)
        (,) root <$> getSymbolicLinkStatus root

{- | A path without the trailing @\/@ and @\/.@ that leave it naming the
same entry. @\/@ stays @\/@ and the empty path stays empty.
-}
namedEntry :: FilePath -> FilePath
namedEntry = reverse . trim . reverse
  where
    -- over the reversed path, so the end comes first
    trim ('/' : before@(_ : _)) = trim before
    trim ('.' : before@('/' : _)) = trim before
    trim path = path

-- | The bytes of a path as the caller's process wrote it down.
encodeRoot :: FilePath -> IO RawFilePath
encodeRoot path = do
    encoding <- getFileSystemEncoding
    Foreign.withCStringLen encoding path BS.packCStringLen

{- | The bytes of a name read as UTF-8, each byte that is not part of it
kept as the lone surrogate @U+DC00 + byte@.
-}
decodeName :: ByteString -> IO FilePath
decodeName name =
    BS.useAsCStringLen name (Foreign.peekCStringLen (mkUTF8 RoundtripFailure))

{- | An entry of the tree: where it is on disk, and its path relative to
the root, empty for the root itself.
-}
data Entry = Entry
    { entryRaw :: RawFilePath
    , entryPath :: FilePath
    }

-- | A name under a directory, as bytes.
under :: RawFilePath -> ByteString -> RawFilePath
under directory name
    | "/" `BS.isSuffixOf` directory = directory <> name
    | otherwise = directory <> "/" <> name

-- | The names of a directory, in the order of their bytes.
listNames :: RawFilePath -> IO [ByteString]
listNames directory =
    bracket (openDirStream directory) closeDirStream (collect [])
  where
    collect names stream = do
        name <- readDirStream stream
        if BS.null name
            then pure (sort names)
            else
                collect
                    (if name == "." || name == ".." then names else name : names)
                    stream

walk ::
    Int ->
    Entry ->
    PackageTree ->
    IO (Either TreeRefusal PackageTree)
walk limit directory found =
    try (listNames (entryRaw directory)) >>= \case
        Left problem ->
            Left <$> unreadable (here (entryPath directory)) directory problem
        Right names -> foldM entry (Right found) names
  where
    here "" = Nothing
    here path = Just path
    entry (Left refusal) _ = pure (Left refusal)
    entry (Right acc) name = do
        decoded <- decodeName name
        let relative = entryPath directory
            path
                | null relative = decoded
                | otherwise = relative <> "/" <> decoded
            child = Entry (entryRaw directory `under` name) path
        if not (representable path)
            then pure (Left (TreeRefusal (Just path) TreeUnrepresentablePath))
            else
                try (getSymbolicLinkStatus (entryRaw child)) >>= \case
                    Left problem ->
                        Left <$> unreadable (Just path) child problem
                    Right status
                        | isSymbolicLink status ->
                            pure (Left (TreeRefusal (Just path) TreeSymbolicLink))
                        | isDirectory status ->
                            walk
                                limit
                                child
                                acc{treeDirectories = Set.insert path (treeDirectories acc)}
                        | isRegularFile status ->
                            fmap
                                (\bytes -> acc{treeFiles = Map.insert path bytes (treeFiles acc)})
                                <$> readLimited limit child
                        | otherwise ->
                            pure (Left (TreeRefusal (Just path) TreeSpecialFile))

readLimited :: Int -> Entry -> IO (Either TreeRefusal ByteString)
readLimited limit file =
    try (bracket open hClose (`BS.hGet` (limit + 1))) >>= \case
        Left problem -> Left <$> unreadable (Just path) file problem
        Right bytes
            | BS.length bytes > limit ->
                pure (Left (TreeRefusal (Just path) (TreeOverLimit limit)))
            | otherwise -> pure (Right bytes)
  where
    path = entryPath file
    -- non-blocking: an entry that became a pipe does not hold the reader
    open = do
        descriptor <-
            openFd
                (entryRaw file)
                ReadOnly
                defaultFileFlags{nonBlock = True, noctty = True}
        -- until the handle exists, nothing else closes the descriptor
        fdToHandle descriptor `onException` closeFd descriptor

{- | The refusal of an entry the system would not give. Its words name the
entry by its bytes read as UTF-8, so they are the same in every locale.
-}
unreadable :: Maybe FilePath -> Entry -> IOException -> IO TreeRefusal
unreadable path entry problem = do
    place <- decodeName (entryRaw entry)
    pure $
        TreeRefusal
            path
            (TreeUnreadable (Text.pack (show (ioeSetFileName problem place))))
