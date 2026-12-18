{- |
Module      : Fixtures.RuleSet.Graph
Description : The graph a rule set package's rules are judged on.
License     : Apache-2.0

The transaction graph of an example: what the emitter writes for the
transaction, with the package's blueprints and the outputs of the
example's producers as resolved inputs. The package's overlay is not in
it; joining the overlay is the validation's job.
-}
module Fixtures.RuleSet.Graph (
    exampleGraph,
    transactionGraph,
    allExamples,
) where

import Data.Text (Text)
import Data.Text qualified as Text

import Cardano.Tx.Decode (ConwayTx)
import Cardano.Tx.Graph.Emit (
    EmitFormat (Turtle),
    ResolvedUTxO,
    emit,
    renderEmitError,
    serialize,
 )
import Cardano.Tx.RuleSet (
    PackageExample (..),
    PackageRule (..),
    RuleSetPackage (..),
 )
import Cardano.Tx.Shacl (
    Graph,
    defaultLimits,
    readTurtleGraph,
    renderRefusal,
 )

-- | The graph of a transaction under a package's blueprints.
transactionGraph ::
    RuleSetPackage -> ConwayTx -> ResolvedUTxO -> Either Text Graph
transactionGraph package tx inputs = do
    emitted <-
        either
            (Left . Text.pack . renderEmitError)
            Right
            (emit tx inputs [] (packageBlueprints package))
    either
        (Left . renderRefusal)
        Right
        (readTurtleGraph defaultLimits "transaction.ttl" (serialize Turtle "tx" emitted))

-- | The graph of one example of a package.
exampleGraph :: RuleSetPackage -> PackageExample -> Either Text Graph
exampleGraph package example =
    transactionGraph
        package
        (exampleTransaction example)
        (exampleInputs example)

-- | Every example of every rule: the rule, whether it must fire, the example.
allExamples :: RuleSetPackage -> [(PackageRule, Bool, PackageExample)]
allExamples package =
    [ (rule, fires, example)
    | rule <- packageRules package
    , (fires, example) <-
        map (True,) (ruleViolating rule)
            <> map (False,) (ruleSatisfying rule)
    ]
