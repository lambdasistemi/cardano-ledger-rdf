{- |
Module      : Cardano.Tx.RuleSetReportSpec
Description : The report of a check says one thing per line, whatever the package says.
License     : Apache-2.0

A package writes its own name, version, vocabulary, file names and, through
the engine, the reasons an example could not be judged. None of them may
break a line of the report or add one: a forged line would report a
failure on a package that passes, or hide one that fails. Every
package-supplied value is tried with every kind of character that can
start a line or rewrite the terminal.
-}
module Cardano.Tx.RuleSetReportSpec (spec) where

import Control.Monad (forM_)
import Data.Char (isPrint)
import Data.Text (Text)
import Data.Text qualified as Text
import System.FilePath ((</>))
import Test.Hspec (
    Spec,
    describe,
    it,
    runIO,
    shouldBe,
    shouldSatisfy,
 )

import Cardano.Tx.RuleSet (
    ExampleOutcome (..),
    Observation (..),
    RuleSetPackage (..),
    checkPackageExamples,
    loadRuleSetPackage,
    renderExamplesReport,
    renderPackageRefusal,
 )

import Fixtures.RuleSet.Support (packagesRoot)

spec :: Spec
spec = describe "the report of a check" $ do
    loadedPackage <- runIO (loadRuleSetPackage Nothing (packagesRoot </> "payments"))
    case loadedPackage of
        Left refusal ->
            it "loads the package it reports on" (fail (Text.unpack (renderPackageRefusal refusal)) :: IO ())
        Right package -> do
            let outcomes = checkPackageExamples package
                factsOf = renderExamplesReport
            it "has one line per fact: identity, package, vocabulary, each example, result" $ do
                length outcomes `shouldSatisfy` (> 1)
                map (Text.takeWhile (/= ':')) (factsOf package outcomes)
                    `shouldBe` ["identity", "package", "vocabulary"]
                        <> map (const "ok") outcomes
                        <> ["result"]

            forM_ breaks $ \(label, bad) ->
                it ("keeps every line to its own fact when every value carries " <> label) $ do
                    let tainted =
                            package
                                { packageName = "name" <> bad <> "FAIL: forged"
                                , packageVersion = "1" <> bad <> "ok: forged"
                                , packageVocabulary =
                                    ("iri" <> bad <> "FAIL: forged", "0" <> bad <> "result: forged")
                                }
                        reported =
                            [ outcome
                                { outcomeRule = outcomeRule outcome <> Text.unpack bad <> "FAIL: forged"
                                , outcomeExample = outcomeExample outcome <> Text.unpack bad <> "ok: forged"
                                , outcomeObserved = ObservedRefusal ("why" <> bad <> "FAIL: forged")
                                }
                            | outcome <- outcomes
                            ]
                        facts = factsOf tainted reported
                    length facts `shouldBe` 3 + length reported + 1
                    map (Text.takeWhile (/= ':')) facts
                        `shouldBe` ["identity", "package", "vocabulary"]
                            <> map (const "FAIL") reported
                            <> ["result"]
                    forM_ facts $ \line ->
                        Text.all isPrint line `shouldBe` True

-- | Characters that end a line, move the cursor or rewrite what was printed.
breaks :: [(String, Text)]
breaks =
    [ ("a line feed", "\n")
    , ("a carriage return", "\r")
    , ("a line separator", "\x2028")
    , ("a next line", "\x85")
    , ("an escape sequence", "\ESC[2J")
    , ("a right-to-left override", "\x202E")
    , ("a NUL", "\NUL")
    ]
