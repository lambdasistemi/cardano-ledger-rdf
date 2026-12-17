{- |
Module      : Cardano.Tx.Shacl.Bounds
Description : Named limits on the work a rules check may do
License     : Apache-2.0

Every limit refuses when it is passed. Nothing is ever truncated, so a
report that comes back is complete.
-}
module Cardano.Tx.Shacl.Bounds (
    Limits (..),
    defaultLimits,
    Bound (..),
    boundName,
) where

import Data.Text (Text)

-- | The limits of one rules check.
data Limits = Limits
    { maxInputBytes :: Int
    -- ^ bytes of all the shape files of a rule set together, and of a
    --     data graph
    , maxNestingDepth :: Int
    -- ^ property lists nested in Turtle, and groups nested in a query,
    --     the @WHERE@ group being the first
    , maxResults :: Int
    -- ^ results of one validation
    , maxEvaluationSteps :: Int
    -- ^ work of one validation: a step for each target looked up and each
    --     statement it matches, each focus node's turn at a constraint, each
    --     triple pattern looked up, each statement a lookup yields and each
    --     filter evaluated
    }
    deriving stock (Eq, Show)

{- | 16 MiB of input, a nesting depth of 64, 10 000 results and
10 000 000 steps.
-}
defaultLimits :: Limits
defaultLimits =
    Limits
        { maxInputBytes = 16 * 1024 * 1024
        , maxNestingDepth = 64
        , maxResults = 10000
        , maxEvaluationSteps = 10000000
        }

-- | Which limit was passed.
data Bound
    = -- | 'maxInputBytes'
      InputBytes
    | -- | 'maxNestingDepth'
      NestingDepth
    | -- | 'maxResults'
      Results
    | -- | 'maxEvaluationSteps'
      EvaluationSteps
    deriving stock (Eq, Show)

-- | The name a refusal gives the limit.
boundName :: Bound -> Text
boundName = \case
    InputBytes -> "input size"
    NestingDepth -> "nesting depth"
    Results -> "result count"
    EvaluationSteps -> "evaluation steps"
