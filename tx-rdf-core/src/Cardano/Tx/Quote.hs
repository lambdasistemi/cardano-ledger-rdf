{- |
Module      : Cardano.Tx.Quote
Description : How a refusal writes a name.
License     : Apache-2.0

A refusal names things the reader of the package wrote: a path, a key, a
keyword, a node. Each is written so that it can be read back, and two
different names never print alike.
-}
module Cardano.Tx.Quote (
    quoteText,
    quoteString,
    hexEscape,
) where

import Data.Char (isPrint)
import Data.Text (Text)
import Data.Text qualified as Text
import Numeric (showHex)

{- | A name, key or value between double quotes, readable back exactly.
Spaces and printable non-ASCII letters stay as they are.
-}
quoteText :: Text -> Text
quoteText = quoteString . Text.unpack

-- | 'quoteText', of a string that may hold a lone surrogate.
quoteString :: String -> Text
quoteString text = "\"" <> foldMap escape text <> "\""
  where
    escape c
        | c == '"' = "\\\""
        | c == '\\' = "\\\\"
        | isPrint c = Text.singleton c
        | otherwise = hexEscape c

-- | A character as @\\x{hex}@.
hexEscape :: Char -> Text
hexEscape c = "\\x{" <> Text.pack (showHex (fromEnum c) "") <> "}"
