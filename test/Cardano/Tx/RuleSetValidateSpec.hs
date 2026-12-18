{- |
Module      : Cardano.Tx.RuleSetValidateSpec
Description : A graph against a package: the overlay joined, every rule judged.
License     : Apache-2.0

'validateWithPackage' is the one place where a graph meets a compiled
package. It is exercised on the @payments@ fixture package: a rule that
reads the overlay fires only because the overlay is joined; every rule
that fires is reported; and the verdict agrees, example by example, with
the examples discipline of the same library.
-}
module Cardano.Tx.RuleSetValidateSpec (spec) where

import Control.Monad (forM_)
import Data.Either (isLeft)
import Data.List (sort)
import Data.Text qualified as Text
import System.FilePath ((</>))
import Test.Hspec (
    Spec,
    describe,
    expectationFailure,
    it,
    runIO,
    shouldBe,
    shouldSatisfy,
 )

import Cardano.Tx.RuleSet (
    ExampleOutcome (..),
    Observation (..),
    PackageExample (..),
    PackageRule (..),
    RuleSetPackage (..),
    checkPackageExamples,
    loadRuleSetPackage,
    renderPackageRefusal,
    validateWithPackage,
 )
import Cardano.Tx.Shacl (
    Limits (..),
    Report (..),
    Result (..),
    Term (Iri),
    defaultLimits,
    reportConforms,
 )

import Fixtures.RuleSet.Graph (allExamples, exampleGraph, transactionGraph)
import Fixtures.RuleSet.Support (packagesRoot)
import Fixtures.RuleSet.Transactions (twoRulesViolated)

spec :: Spec
spec = describe "validate-with-package" $ do
    package <- runIO loadPayments
    let graphOf path =
            case [e | (_, _, e) <- allExamples package, exampleFile e == path] of
                example : _ ->
                    either (fail . Text.unpack) pure (exampleGraph package example)
                [] -> fail ("no example " <> path)
        shapesOf :: Either a Report -> [Term]
        shapesOf = either (const []) (sort . map resultShape . reportResults)
        frozen = Iri "https://example.test/rules/destination#frozen"
        minimum' = Iri "https://example.test/rules/payment#minimum"

    it "reports the rule that fires on a graph, and only that rule" $ do
        graph <- graphOf "examples/frozen-destination/to-order.hex"
        shapesOf (validateWithPackage defaultLimits package graph)
            `shouldBe` [frozen]

    it "conforms when no rule fires" $ do
        graph <- graphOf "examples/frozen-destination/to-key.hex"
        validateWithPackage defaultLimits package graph
            `shouldSatisfy` either (const False) reportConforms

    it "joins the overlay of the package to the graph" $ do
        graph <- graphOf "examples/frozen-destination/to-order.hex"
        -- the rule reads the overlay: without it nothing is reported
        validateWithPackage defaultLimits package{packageOverlay = Nothing} graph
            `shouldSatisfy` either (const False) reportConforms

    it "reports every rule that fires on one graph" $ do
        graph <-
            either (fail . Text.unpack) pure $
                transactionGraph package twoRulesViolated mempty
        shapesOf (validateWithPackage defaultLimits package graph)
            `shouldBe` sort [frozen, minimum']

    it "refuses when a limit is passed, reporting nothing" $ do
        graph <- graphOf "examples/frozen-destination/to-order.hex"
        validateWithPackage defaultLimits{maxResults = 0} package graph
            `shouldSatisfy` isLeft

    describe "agrees with the examples discipline of the library" $ do
        let outcomes = checkPackageExamples package
        it "is checked on at least one example of each kind" $ do
            length outcomes `shouldSatisfy` (> 6)
            [() | (_, True, _) <- allExamples package] `shouldSatisfy` (not . null)
            [() | (_, False, _) <- allExamples package] `shouldSatisfy` (not . null)
        forM_ (allExamples package) $ \(rule, _, example) ->
            it (ruleFile rule <> " on " <> exampleFile example) $ do
                graph <- either (fail . Text.unpack) pure (exampleGraph package example)
                -- a package of this rule alone is the rule alone
                let alone = package{packageRules = [rule]}
                    observed =
                        [ outcomeObserved outcome
                        | outcome <- outcomes
                        , outcomeRule outcome == ruleFile rule
                        , outcomeExample outcome == exampleFile example
                        ]
                    fires = either (const Nothing) (Just . not . reportConforms) (validateWithPackage defaultLimits alone graph)
                case observed of
                    [ObservedFires] -> fires `shouldBe` Just True
                    [ObservedSilent] -> fires `shouldBe` Just False
                    other -> expectationFailure ("unexpected outcomes " <> show other)

loadPayments :: IO RuleSetPackage
loadPayments =
    loadRuleSetPackage Nothing (packagesRoot </> "payments") >>= \case
        Right package -> pure package
        Left refusal -> fail (Text.unpack (renderPackageRefusal refusal))
