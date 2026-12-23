{- |
Module      : Cardano.Tx.RuleSet.Examples
Description : Whether each rule fires on its examples.
License     : Apache-2.0

The example graph is the graph the emitter produces for the example
transaction with the package's blueprints and the outputs of its
producers as resolved inputs, joined with the statements of the
package's overlay. A rule fires on an example when its shapes give at
least one validation result.
-}
module Cardano.Tx.RuleSet.Examples (
    checkPackageExamples,
    emitForPackage,
) where

import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Api.Scripts.Data (Data, DataHash)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (
    collateralInputsTxBodyL,
    collateralReturnTxBodyL,
    inputsTxBodyL,
    outputsTxBodyL,
 )
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL)
import Cardano.Ledger.BaseTypes (StrictMaybe (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.TxIn (TxIn)
import Cardano.Tx.Decode (ConwayTx)
import Cardano.Tx.Graph.Emit (
    EmitError,
    EmitFormat (Turtle),
    EmittedGraph,
    ResolvedUTxO,
    emitVersion,
    renderEmitError,
    serialize,
 )
import Cardano.Tx.Graph.Emit.Vocab (typedPredicateSlug)
import Cardano.Tx.RuleSet.Types (
    ExampleOutcome (..),
    Expectation (..),
    Observation (..),
    PackageExample (..),
    PackageRule (..),
    RuleSetPackage (..),
 )
import Cardano.Tx.RuleSet.Validate (withOverlay)
import Cardano.Tx.Shacl (
    ShapeSet,
    defaultLimits,
    readTurtleGraph,
    renderRefusal,
    reportResults,
    validate,
 )
import Control.Monad (forM_, when)
import Data.Foldable (toList)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Text qualified as Text
import Lens.Micro ((^.))

-- | Every rule against every example of the package.
checkPackageExamples :: RuleSetPackage -> [ExampleOutcome]
checkPackageExamples package =
    [ ExampleOutcome
        { outcomeRule = ruleFile rule
        , outcomeExample = exampleFile example
        , outcomeExpected = expected
        , outcomeObserved = observe package (ruleShapes rule) example
        }
    | rule <- packageRules package
    , (expected, example) <-
        map (ExpectFires,) (ruleViolating rule)
            <> map (ExpectSilent,) (ruleSatisfying rule)
    ]

{- | The graph a package is judged on: of its vocabulary version, with its
blueprints, for a transaction given the datum bodies known besides its
witness set and its resolved inputs.

The graph holds no operator entity and not the package's overlay, which
'Cardano.Tx.RuleSet.validateWithPackage' joins to the graph it is given.

The namespace of the predicates made from blueprints is part of the graph a
package's rules read: a caller serialises it with 'typedPredicateSlug' before
judging it.
-}
emitForPackage ::
    RuleSetPackage ->
    Map DataHash (Data ConwayEra) ->
    ConwayTx ->
    ResolvedUTxO ->
    Either EmitError EmittedGraph
emitForPackage package datums tx inputs =
    emitVersion
        (packageGraphVersion package)
        datums
        tx
        inputs
        []
        (packageBlueprints package)

observe :: RuleSetPackage -> ShapeSet -> PackageExample -> Observation
observe package shapes example =
    either ObservedRefusal id $ do
        let tx = exampleTransaction example
        when (any isByron (paidOutputs tx)) $
            Left
                "an output is paid to a Byron address, which the transaction graph cannot hold"
        forM_ (spentWithByron tx (exampleInputs example)) $ \txIn ->
            Left
                ( "the input "
                    <> Text.pack (show txIn)
                    <> " resolves to an output paid to a Byron address, which the transaction graph cannot hold"
                )
        emitted <-
            either
                (Left . Text.pack . renderEmitError)
                Right
                (emitForPackage package (exampleDatums example) tx (exampleInputs example))
        graph <-
            either
                (Left . renderRefusal)
                Right
                ( readTurtleGraph
                    defaultLimits
                    "transaction.ttl"
                    (serialize Turtle (Text.unpack typedPredicateSlug) emitted)
                )
        report <-
            either
                (Left . renderRefusal)
                Right
                (validate defaultLimits shapes (withOverlay package graph))
        Right $
            if null (reportResults report)
                then ObservedSilent
                else ObservedFires
  where
    isByron = isByronOutput

{- | The inputs and collateral inputs of the transaction that the producers
resolve to an output paid to a Byron address.
-}
spentWithByron :: ConwayTx -> ResolvedUTxO -> [TxIn]
spentWithByron tx resolved =
    [ txIn
    | txIn <-
        toList (body ^. inputsTxBodyL)
            <> toList (body ^. collateralInputsTxBodyL)
    , Just out <- [Map.lookup txIn resolved]
    , isByronOutput out
    ]
  where
    body = tx ^. bodyTxL

isByronOutput :: TxOut ConwayEra -> Bool
isByronOutput out = case out ^. addrTxOutL of
    AddrBootstrap{} -> True
    Addr{} -> False

-- | Every output the body can pay: the outputs and the collateral return.
paidOutputs :: ConwayTx -> [TxOut ConwayEra]
paidOutputs tx =
    toList (body ^. outputsTxBodyL)
        <> case body ^. collateralReturnTxBodyL of
            SJust out -> [out]
            SNothing -> []
  where
    body = tx ^. bodyTxL
