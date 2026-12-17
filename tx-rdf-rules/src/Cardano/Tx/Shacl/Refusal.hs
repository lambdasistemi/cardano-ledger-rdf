{- | Why a rule set, a data graph or a validation was refused. A refusal
is the whole answer: there is no partial rule set or report beside it.
-}
module Cardano.Tx.Shacl.Refusal (
    Refusal (..),
    Reason (..),
    renderRefusal,
) where

import Cardano.Tx.Shacl.Bounds (Bound, boundName)
import Data.Text (Text)
import Data.Text qualified as Text

-- | A refusal and, where known, the place it arose.
data Refusal = Refusal
    { refusalReason :: Reason
    -- ^ why
    , refusalFile :: Maybe FilePath
    -- ^ the file or directory at fault
    , refusalLine :: Maybe Int
    -- ^ the line in that file, from 1
    }
    deriving stock (Eq, Show)

-- | The kind of a refusal.
data Reason
    = -- | A construct outside the supported subset, by name.
      Unsupported Text
    | -- | A document that is malformed, or a shape that is incomplete.
      Invalid Text
    | -- | A limit that was passed.
      LimitExceeded Bound
    | -- | A file or directory that could not be read.
      Unreadable Text
    deriving stock (Eq, Show)

-- | One line: @file:line: what@, without the parts that are unknown.
renderRefusal :: Refusal -> Text
renderRefusal (Refusal reason file line) =
    location <> case reason of
        Unsupported name -> "unsupported construct: " <> name
        Invalid what -> what
        LimitExceeded bound -> "limit exceeded: " <> boundName bound
        Unreadable why -> "cannot read: " <> why
  where
    location = case file of
        Nothing -> ""
        Just path ->
            Text.pack path
                <> maybe "" (\n -> ":" <> Text.pack (show n)) line
                <> ": "
