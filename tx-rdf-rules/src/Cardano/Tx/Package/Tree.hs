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

import Control.Exception (IOException, try)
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
import System.Directory (listDirectory)
import System.FilePath ((</>))
import System.IO (IOMode (ReadMode), withBinaryFile)
import System.Posix.Files (
    getSymbolicLinkStatus,
    isDirectory,
    isRegularFile,
    isSymbolicLink,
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
    try (getSymbolicLinkStatus root) >>= \case
        Right status
            | isSymbolicLink status ->
                pure (Left (TreeRefusal Nothing TreeSymbolicLink))
            | isDirectory status ->
                walk limit root "" (PackageTree Map.empty Set.empty)
            | otherwise -> pure (Left (TreeRefusal Nothing TreeNotADirectory))
        Left (_ :: IOException) ->
            pure (Left (TreeRefusal Nothing TreeNotADirectory))
  where
    root = namedEntry given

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

walk ::
    Int ->
    FilePath ->
    FilePath ->
    PackageTree ->
    IO (Either TreeRefusal PackageTree)
walk limit root relative found =
    try (listDirectory (root </> relative)) >>= \case
        Left problem -> pure (Left (unreadable (here relative) problem))
        Right names -> foldM entry (Right found) (sort names)
  where
    here "" = Nothing
    here path = Just path
    entry (Left refusal) _ = pure (Left refusal)
    entry (Right acc) name
        | not (representable path) =
            pure (Left (TreeRefusal (Just path) TreeUnrepresentablePath))
        | otherwise =
            try (getSymbolicLinkStatus full) >>= \case
                Left problem -> pure (Left (unreadable (Just path) problem))
                Right status
                    | isSymbolicLink status ->
                        pure (Left (TreeRefusal (Just path) TreeSymbolicLink))
                    | isDirectory status ->
                        walk
                            limit
                            root
                            path
                            acc{treeDirectories = Set.insert path (treeDirectories acc)}
                    | isRegularFile status ->
                        fmap
                            (\bytes -> acc{treeFiles = Map.insert path bytes (treeFiles acc)})
                            <$> readLimited limit path full
                    | otherwise ->
                        pure (Left (TreeRefusal (Just path) TreeSpecialFile))
      where
        path = if null relative then name else relative <> "/" <> name
        full = root </> path

readLimited ::
    Int -> FilePath -> FilePath -> IO (Either TreeRefusal ByteString)
readLimited limit path full =
    try (withBinaryFile full ReadMode (`BS.hGet` (limit + 1))) >>= \case
        Left problem -> pure (Left (unreadable (Just path) problem))
        Right bytes
            | BS.length bytes > limit ->
                pure (Left (TreeRefusal (Just path) (TreeOverLimit limit)))
            | otherwise -> pure (Right bytes)

unreadable :: Maybe FilePath -> IOException -> TreeRefusal
unreadable path problem =
    TreeRefusal path (TreeUnreadable (Text.pack (show problem)))
