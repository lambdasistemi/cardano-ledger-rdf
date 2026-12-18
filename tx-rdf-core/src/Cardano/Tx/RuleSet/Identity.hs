{- |
Module      : Cardano.Tx.RuleSet.Identity
Description : The identity of a rule set package: the digest of its file listing.
License     : Apache-2.0

The identity is @sha256:@ followed by the lowercase hex SHA-256 of the
listing: one line per regular file of the package,
@\<lowercase hex sha256 of its bytes\>  \<relative path\>\\n@ (two spaces),
sorted by the path's UTF-8 bytes. It is what
the pipeline of @docs/rule-set-package.md@ gives: each file is hashed through
standard input and the listing line is written from the raw relative path.
-}
module Cardano.Tx.RuleSet.Identity (
    identityOfListing,
) where

import Cardano.Crypto.Hash (Hash, SHA256, hashToBytes, hashWith)
import Cardano.Tx.RuleSet.Types (PackageIdentity (..))
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Base16 qualified as Base16
import Data.List (sortOn)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding

-- | The identity of a listing of files, given as path and bytes.
identityOfListing :: [(FilePath, ByteString)] -> PackageIdentity
identityOfListing files =
    PackageIdentity . digest . BS.concat $
        [ Base16.encode (digest bytes)
            <> "  "
            <> pathBytes path
            <> "\n"
        | (path, bytes) <- sortOn (pathBytes . fst) files
        ]
  where
    digest :: ByteString -> ByteString
    digest = hashToBytes . (hashWith id :: ByteString -> Hash SHA256 ByteString)

-- | A path as the listing writes it: UTF-8.
pathBytes :: FilePath -> ByteString
pathBytes = TextEncoding.encodeUtf8 . Text.pack
