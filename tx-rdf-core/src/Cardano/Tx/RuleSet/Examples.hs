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
) where

import Cardano.Ledger.Address (Addr (..))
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
    EmitFormat (Turtle),
    ResolvedUTxO,
    emit,
    renderEmitError,
    serialize,
 )
import Cardano.Tx.RuleSet.Types (
    ExampleOutcome (..),
    Expectation (..),
    Observation (..),
    PackageExample (..),
    PackageOverlay (..),
    PackageRule (..),
    RuleSetPackage (..),
 )
import Cardano.Tx.Shacl (
    ShapeSet,
    Triple,
    defaultLimits,
    graphTriples,
    readTurtleGraph,
    renderRefusal,
    reportResults,
    validate,
 )
import Cardano.Tx.Shacl.Rdf (graphFromList)
import Control.Monad (forM_, when)
import Data.Foldable (toList)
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
                (emit tx (exampleInputs example) [] (packageBlueprints package))
        graph <-
            either
                (Left . renderRefusal)
                Right
                ( readTurtleGraph
                    defaultLimits
                    "transaction.ttl"
                    (serialize Turtle "tx" emitted)
                )
        let joined =
                graphFromList
                    (graphTriples graph <> overlayStatements package)
        report <- either (Left . renderRefusal) Right (validate defaultLimits shapes joined)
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

overlayStatements :: RuleSetPackage -> [Triple]
overlayStatements = maybe [] overlayTriples . packageOverlay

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
