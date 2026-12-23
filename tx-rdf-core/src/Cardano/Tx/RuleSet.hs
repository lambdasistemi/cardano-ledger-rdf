{- |
Module      : Cardano.Tx.RuleSet
Description : Rule set packages, version 1: loading, identity, examples.
License     : Apache-2.0

A rule set package is a directory whose root holds the manifest
@rule-set.json@, the SHACL rule files it lists, an optional overlay,
optional CIP-57 blueprints, and for every rule the example transactions
that show when it fires. The format is specified in
@docs\/rule-set-package.md@.

'loadRuleSetPackage' turns such a directory into a compiled
'RuleSetPackage' or into one 'PackageRefusal' naming the file and the
reason. 'packageIdentity' names the package's content; 'checkPackageExamples'
reports, for every rule and every example, whether the rule fires;
'validateWithPackage' judges a transaction graph with every rule of a
package.
-}
module Cardano.Tx.RuleSet (
    -- * Loading
    loadRuleSetPackage,
    compileRuleSetPackage,
    compileRuleSetPackageWith,
    RuleSetPackage (..),
    PackageRule (..),
    PackageExample (..),
    PackageOverlay (..),
    EvidenceName (..),

    -- * Identity
    PackageIdentity,
    packageIdentity,
    identityOfListing,
    renderPackageIdentity,
    parsePackageIdentity,

    -- * Refusals
    PackageRefusal (..),
    RefusalFile (..),
    RefusalReason (..),
    renderPackageRefusal,

    -- * The graph a package is judged on
    emitForPackage,

    -- * Validation
    validateWithPackage,

    -- * Examples
    checkPackageExamples,
    ExampleOutcome (..),
    Expectation (..),
    Observation (..),
    examplesHold,
    renderExamplesReport,
) where

import Cardano.Tx.RuleSet.Compile (
    compileRuleSetPackage,
    compileRuleSetPackageWith,
 )
import Cardano.Tx.RuleSet.Examples (
    checkPackageExamples,
    emitForPackage,
 )
import Cardano.Tx.RuleSet.Identity (identityOfListing)
import Cardano.Tx.RuleSet.Load (loadRuleSetPackage, packageIdentity)
import Cardano.Tx.RuleSet.Types
import Cardano.Tx.RuleSet.Validate (validateWithPackage)
