{- |
Module      : Cardano.Tx.RuleSet.Validate
Description : A transaction graph against a compiled rule set package.
License     : Apache-2.0

The graph the rules of a package judge is the transaction graph joined
with the statements of the package's overlay. 'validateWithPackage'
checks it against the shapes of every rule; the examples discipline
("Cardano.Tx.RuleSet.Examples") uses the same join, so a rule fires on an
example exactly when the package validation reports it.
-}
module Cardano.Tx.RuleSet.Validate (
    validateWithPackage,
    withOverlay,
) where

import Cardano.Tx.RuleSet.Types (
    PackageOverlay (..),
    PackageRule (..),
    RuleSetPackage (..),
 )
import Cardano.Tx.Shacl (
    Graph,
    Limits,
    Refusal,
    Report,
    graphTriples,
    validate,
 )
import Cardano.Tx.Shacl.Rdf (graphFromList)
import Cardano.Tx.Shacl.Shapes (ShapeSet (..))

{- | Validates a graph against a package: the graph joined with the
statements of the package's overlay, against the shapes of every rule, in
the order of the manifest. The limits bound the whole validation. A limit
that is passed refuses it and reports nothing.
-}
validateWithPackage ::
    Limits ->
    RuleSetPackage ->
    Graph ->
    Either Refusal Report
validateWithPackage limits package graph =
    validate limits shapes (withOverlay package graph)
  where
    shapes =
        ShapeSet
            [ shape
            | rule <- packageRules package
            , let ShapeSet shapesOfRule = ruleShapes rule
            , shape <- shapesOfRule
            ]

-- | A graph joined with the statements of the package's overlay, if it has one.
withOverlay :: RuleSetPackage -> Graph -> Graph
withOverlay package graph =
    graphFromList $
        graphTriples graph
            <> maybe [] overlayTriples (packageOverlay package)
