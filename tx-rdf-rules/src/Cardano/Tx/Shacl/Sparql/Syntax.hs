-- | The abstract syntax of the SELECT subset.
module Cardano.Tx.Shacl.Sparql.Syntax (
    Var,
    Query (..),
    Total (..),
    Group (..),
    Pattern (..),
    PTerm (..),
    Filter (..),
    Expr (..),
    Arithmetic (..),
    Comparison (..),
) where

import Cardano.Tx.Shacl.Rdf (Term)
import Data.Text (Text)

-- | A variable name, without @?@ or @$@.
type Var = Text

-- | A parsed query.
data Query = Query
    { queryDistinct :: Bool
    -- ^ whether duplicate rows are removed, after projection
    , queryProjection :: [Var]
    -- ^ the projected variables, the names of the totals included
    , queryTotals :: [Total]
    -- ^ the totals the query computes for each group
    , queryGrouping :: [Var]
    -- ^ the variables of @GROUP BY@; empty for a query that is not grouped
    , queryWhere :: Group
    -- ^ the @WHERE@ group
    }
    deriving stock (Show)

{- | A total: @(SUM(expression) AS ?name)@, the sum over the solutions of a
group of the integer the expression is worth.
-}
data Total = Total
    { totalOf :: Expr
    -- ^ the expression summed
    , totalAs :: Var
    -- ^ the variable the sum is bound to
    }
    deriving stock (Show)

-- | A group graph pattern: subqueries, a basic graph pattern and its filters.
data Group = Group
    { groupSubqueries :: [Query]
    -- ^ subqueries, joined on the variables they project
    , groupPatterns :: [Pattern]
    -- ^ joined triple patterns
    , groupFilters :: [Filter]
    -- ^ filters over the whole group
    }
    deriving stock (Show)

-- | A triple pattern.
data Pattern = Pattern PTerm PTerm PTerm
    deriving stock (Show)

-- | A position of a triple pattern, or an operand of an expression.
data PTerm
    = -- | A term written in the query.
      Fixed Term
    | -- | A variable.
      Variable Var
    deriving stock (Show)

-- | A filter.
data Filter
    = -- | A comparison of two expressions.
      Compare Comparison Expr Expr
    | -- | @NOT EXISTS@ over a group.
      NotExists Group
    | -- | The disjunction of two filters, with SPARQL 1.1 section 17.2
      -- semantics: an operand that is an error is false unless the
      -- other operand is true.
      Or Filter Filter
    deriving stock (Show)

-- | An expression: an operand, or arithmetic over expressions.
data Expr
    = -- | A term or a variable.
      Operand PTerm
    | -- | The sum, difference or product of two expressions.
      Binary Arithmetic Expr Expr
    deriving stock (Show)

-- | An arithmetic operator.
data Arithmetic
    = Add
    | Subtract
    | Multiply
    deriving stock (Eq, Show)

-- | A comparison operator.
data Comparison
    = Equal
    | NotEqual
    | Less
    | LessOrEqual
    | Greater
    | GreaterOrEqual
    deriving stock (Eq, Show)
