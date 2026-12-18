{- |
Module      : Cardano.Tx.Graph.RulesCliSpec
Description : What an operator sees from @cq-rdf shacl --rules@, @rules check@ and @rules id@.
License     : Apache-2.0

Drives the built executable over the rule set package surface, on the
fixture packages of the loader's specifications:

* @shacl --rules@ judges the graph on stdin with the package's rules and
  its overlay, pinned or not;
* @rules check@ prints what a publisher must read and fails naming each
  example that behaves wrongly;
* @rules id@ prints the identity and nothing else.

Every expected identity is taken from the independent shell recipe of the
reference page, never typed here. Every refusal is the library's own
rendering of the refusal.
-}
module Cardano.Tx.Graph.RulesCliSpec (spec) where

import Control.Monad (forM_)
import Data.Aeson (Value (..))
import Data.Aeson qualified as Aeson
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BS8
import Data.List (isInfixOf, isPrefixOf)
import Data.Maybe (fromMaybe)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import System.Directory (removeFile)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec (
    Spec,
    describe,
    it,
    shouldBe,
    shouldContain,
    shouldNotContain,
    shouldSatisfy,
 )

import Cardano.Tx.Graph.Exe (runExe, runExeWithStdin, withCqRdf)
import Cardano.Tx.RuleSet (
    ExampleOutcome (..),
    Expectation (..),
    Observation (..),
    RuleSetPackage (..),
    checkPackageExamples,
    loadRuleSetPackage,
    renderPackageRefusal,
 )
import Cardano.Tx.Shacl (
    Term (Iri),
    Triple (..),
    defaultLimits,
    graphTriples,
    readTurtleGraph,
    renderRefusal,
 )

import Fixtures.RuleSet.Support (
    Step (..),
    editAt,
    mutateManifest,
    packagesRoot,
    shellIdentity,
    withPackageCopy,
 )
import Fixtures.RuleSet.Transactions (
    Encoding (..),
    byronProducer,
    byronSpender,
    encodeExample,
 )

spec :: Spec
spec = describe "cq-rdf rule set packages" $ withCqRdf $ \cqRdf -> do
    let payments = packagesRoot </> "payments"
        example name = payments </> "examples" </> name
        bodyOf path = do
            (code, out, _) <- runExe cqRdf ["body", path]
            code `shouldBe` ExitSuccess
            pure out
        shacl arguments = runExeWithStdin cqRdf ("shacl" : arguments)
        rules arguments = runExe cqRdf ("rules" : arguments)
        frozenShape = Iri "https://example.test/rules/destination#frozen"

    describe "shacl-rules-option" $ do
        it "exits 1 and names the rule that fires, through the overlay of the package" $ do
            graph <- bodyOf (example "frozen-destination/to-order.hex")
            (code, out, _) <- shacl ["--rules", payments] graph
            code `shouldBe` ExitFailure 1
            sourceShapes out >>= (`shouldBe` [frozenShape])

        it "exits 0 with no output when no rule fires" $ do
            graph <- bodyOf (example "frozen-destination/to-key.hex")
            (code, out, _) <- shacl ["--rules", payments] graph
            code `shouldBe` ExitSuccess
            out `shouldBe` BS.empty

        it "writes the report to --out and nothing to stdout" $
            withSystemTempDirectory "rules-out" $ \dir -> do
                graph <- bodyOf (example "frozen-destination/to-order.hex")
                let target = dir </> "report.ttl"
                (code, out, _) <-
                    shacl ["--rules", payments, "--out", target] graph
                code `shouldBe` ExitFailure 1
                out `shouldBe` BS.empty
                BS.readFile target >>= sourceShapes >>= (`shouldBe` [frozenShape])

        it "honours --severity as the shapes option does" $ do
            graph <- bodyOf (example "frozen-destination/to-order.hex")
            (code, out, _) <-
                shacl ["--rules", payments, "--severity", "warning"] graph
            code `shouldBe` ExitFailure 1
            sourceShapes out >>= (`shouldBe` [frozenShape])

        it "refuses a package it cannot load: refusal on stderr, no report, exit 2" $
            withPackageCopy "payments" $ \copy -> do
                removeFile (copy </> "rules" </> "payment-minimum.shacl.ttl")
                expected <- refusalOf copy
                graph <- bodyOf (example "frozen-destination/to-key.hex")
                (code, out, err) <- shacl ["--rules", copy] graph
                code `shouldBe` ExitFailure 2
                out `shouldBe` BS.empty
                err `shouldBe` expected <> "\n"

        it "refuses a graph it cannot read, exit 2, no report" $ do
            (code, out, err) <-
                shacl ["--rules", payments] "@prefix ex: <https://example.test/> .\nex:a ex:b\n"
            code `shouldBe` ExitFailure 2
            out `shouldBe` BS.empty
            BS8.unpack err `shouldContain` "stdin:"

    describe "identity-pin-option" $ do
        it "accepts the package whose identity is pinned" $ do
            pinned <- shellIdentity payments
            graph <- bodyOf (example "frozen-destination/to-order.hex")
            (code, out, _) <-
                shacl ["--rules", payments, "--identity", Text.unpack pinned] graph
            code `shouldBe` ExitFailure 1
            sourceShapes out >>= (`shouldBe` [frozenShape])

        it "refuses a package that differs from the pin, naming both identities" $ do
            found <- shellIdentity payments
            other <- shellIdentity (packagesRoot </> "minimal")
            graph <- bodyOf (example "frozen-destination/to-key.hex")
            (code, out, err) <-
                shacl ["--rules", payments, "--identity", Text.unpack other] graph
            code `shouldBe` ExitFailure 2
            out `shouldBe` BS.empty
            let message = BS8.unpack err
            message `shouldContain` Text.unpack other
            message `shouldContain` Text.unpack found

        it "rejects --identity without --rules" $ do
            other <- shellIdentity payments
            usageFails "identity without rules" $
                shacl ["--shapes", payments, "--identity", Text.unpack other] BS.empty

        it "rejects a malformed identity" $
            forM_ ["sha256:xyz", "md5:00", "", "sha256:" <> replicate 64 'A'] $ \bad ->
                usageFails ("identity " <> show bad) $
                    shacl ["--rules", payments, "--identity", bad] BS.empty

    describe "shapes-deprecated-one-release" $ do
        it "requires exactly one of --shapes and --rules" $ do
            usageFails "neither" (shacl [] BS.empty)
            usageFails "both" $
                shacl ["--shapes", payments, "--rules", payments] BS.empty

        it "marks --shapes deprecated and names --rules in its help" $ do
            (code, out, _) <- runExe cqRdf ["shacl", "--help"]
            code `shouldBe` ExitSuccess
            let help = BS8.unpack out
            help `shouldContain` "--rules"
            help `shouldContain` "--identity"
            optionBlock "--shapes" help `shouldSatisfy` isInfixOf "deprecated"
            optionBlock "--shapes" help `shouldSatisfy` isInfixOf "--rules"

        it "still judges with a directory of shape files, as before" $ do
            graph <- bodyOf (example "payment-minimum/one-small.hex")
            (code, out, _) <- shacl ["--shapes", payments </> "rules"] graph
            code `shouldBe` ExitFailure 1
            sourceShapes out
                >>= (`shouldBe` [Iri "https://example.test/rules/payment#minimum"])

    describe "rules-id-command" $ do
        forM_ ["minimal", "payments", "wallet"] $ \name ->
            it ("prints exactly the identity of " <> name <> " and a newline") $ do
                let root = packagesRoot </> name
                expected <- shellIdentity root
                (code, out, err) <- rules ["id", root]
                code `shouldBe` ExitSuccess
                out `shouldBe` TextEncoding.encodeUtf8 expected <> "\n"
                err `shouldBe` BS.empty

        it "refuses with the refusal on stderr, nothing on stdout, exit 2" $
            withPackageCopy "payments" $ \copy -> do
                removeFile (copy </> "rule-set.json")
                expected <- refusalOf copy
                (code, out, err) <- rules ["id", copy]
                code `shouldBe` ExitFailure 2
                out `shouldBe` BS.empty
                err `shouldBe` expected <> "\n"

        it "needs a package directory" $
            usageFails "no directory" (rules ["id"])

    describe "rules-check-command" $ do
        it "prints the identity, name, version and vocabulary, then one line per example" $ do
            Right package <- loadRuleSetPackage Nothing payments
            identity <- shellIdentity payments
            (code, out, err) <- rules ["check", payments]
            code `shouldBe` ExitSuccess
            err `shouldBe` BS.empty
            let outcomes = checkPackageExamples package
                shown = lines (BS8.unpack out)
                (iri, version) = packageVocabulary package
            length outcomes `shouldSatisfy` (> 6)
            shown `shouldContain` ["identity: " <> Text.unpack identity]
            shown `shouldContain` ["package: payments 1.0.0"]
            shown `shouldContain` ["vocabulary: " <> Text.unpack iri <> " " <> Text.unpack version]
            forM_ outcomes $ \outcome ->
                shown `shouldContain` [outcomeLine outcome]
            shown `shouldSatisfy` (not . any ("FAIL" `isInfixOf`))
            last shown
                `shouldBe` ("result: all " <> show (length outcomes) <> " examples hold")

        it "pins the identity when asked" $ do
            identity <- shellIdentity payments
            (code, _, _) <-
                rules ["check", payments, "--identity", Text.unpack identity]
            code `shouldBe` ExitSuccess
            other <- shellIdentity (packagesRoot </> "minimal")
            (code', out, err) <-
                rules ["check", payments, "--identity", Text.unpack other]
            code' `shouldBe` ExitFailure 2
            out `shouldBe` BS.empty
            BS8.unpack err `shouldContain` Text.unpack other
            BS8.unpack err `shouldContain` Text.unpack identity

        it "cannot be made to print a line the package did not earn" $
            withPackageCopy "payments" $ \copy -> do
                -- a version that carries a line break and a forged failure
                mutateManifest copy . KeyMap.insert "version" . String $
                    "1\nFAIL: rules/order-amount.shacl.ttl: examples/order-amount/large-order.hex: expected silent, observed fires"
                Right package <- loadRuleSetPackage Nothing copy
                (code, out, err) <- rules ["check", copy]
                code `shouldBe` ExitSuccess
                err `shouldBe` BS.empty
                let shown = lines (BS8.unpack out)
                    examples = length (checkPackageExamples package)
                length shown `shouldBe` 3 + examples + 1
                filter ("FAIL: " `isPrefixOf`) shown `shouldBe` []
                last shown `shouldBe` ("result: all " <> show examples <> " examples hold")

        it "exits 1 naming the rule and each example that behaves wrongly" $
            withPackageCopy "payments" $ \copy -> do
                -- the examples of one rule swap kinds: every one of them is wrong
                swapExamples copy "rules/order-amount.shacl.ttl"
                Right package <- loadRuleSetPackage Nothing copy
                (code, out, err) <- rules ["check", copy]
                code `shouldBe` ExitFailure 1
                err `shouldBe` BS.empty
                let outcomes = checkPackageExamples package
                    wrong =
                        [ o
                        | o <- outcomes
                        , outcomeRule o == "rules/order-amount.shacl.ttl"
                        ]
                    shown = lines (BS8.unpack out)
                length wrong `shouldBe` 2
                forM_ wrong $ \outcome ->
                    shown `shouldContain` [outcomeLine outcome]
                length [l | l <- shown, "FAIL: " `isInfixOf` l] `shouldBe` 2
                forM_ [o | o <- outcomes, outcomeRule o /= "rules/order-amount.shacl.ttl"] $ \outcome ->
                    shown `shouldContain` [outcomeLine outcome]
                last shown `shouldBe` ("result: 2 of " <> show (length outcomes) <> " examples fail")

        it "fails an example that cannot be evaluated, with its reason" $
            withPackageCopy "payments" $ \copy -> do
                BS.writeFile (copy </> "examples" </> "byron-producer.hex") (encodeExample CborHex byronProducer)
                BS.writeFile (copy </> "examples" </> "byron-spender.hex") (encodeExample CborHex byronSpender)
                editAt
                    copy
                    [K "rules", I 0, K "examples", K "satisfying"]
                    ( \case
                        Just (Aeson.Array items) ->
                            Just . Aeson.Array $
                                items
                                    <> pure
                                        ( Aeson.object
                                            [ "transaction" Aeson..= ("examples/byron-spender.hex" :: String)
                                            , "producers" Aeson..= (["examples/byron-producer.hex"] :: [String])
                                            ]
                                        )
                        other -> other
                    )
                (code, out, _) <- rules ["check", copy]
                code `shouldBe` ExitFailure 1
                let shown = lines (BS8.unpack out)
                    failures = [l | l <- shown, "FAIL: " `isInfixOf` l]
                length failures `shouldBe` 1
                concat failures `shouldContain` "rules/payment-minimum.shacl.ttl: examples/byron-spender.hex: expected silent, observed could not be evaluated: "
                concat failures `shouldContain` "Byron"

        it "refuses a package it cannot load, exit 2, refusal on stderr" $
            withPackageCopy "payments" $ \copy -> do
                removeFile (copy </> "rule-set.json")
                expected <- refusalOf copy
                (code, out, err) <- rules ["check", copy]
                code `shouldBe` ExitFailure 2
                out `shouldBe` BS.empty
                err `shouldBe` expected <> "\n"

    describe "help" $ do
        it "lists the rules commands in the overview and in their own help" $ do
            (_, overview, _) <- runExe cqRdf ["--help"]
            BS8.unpack overview `shouldContain` "rules"
            (code, out, _) <- runExe cqRdf ["rules", "--help"]
            code `shouldBe` ExitSuccess
            let help = BS8.unpack out
            help `shouldContain` "check"
            help `shouldContain` "id"
            (checkCode, checkHelp, _) <- runExe cqRdf ["rules", "check", "--help"]
            checkCode `shouldBe` ExitSuccess
            BS8.unpack checkHelp `shouldContain` "--identity"
            BS8.unpack checkHelp `shouldContain` "Exit status"
            (idCode, idHelp, _) <- runExe cqRdf ["rules", "id", "--help"]
            idCode `shouldBe` ExitSuccess
            BS8.unpack idHelp `shouldContain` "Exit status"
            BS8.unpack idHelp `shouldNotContain` "--identity"
  where
    -- the lines that document one option, up to the next option
    optionBlock option text =
        case dropWhile (not . (("  " <> option) `isPrefixOf`)) (lines text) of
            [] -> ""
            first : rest -> unwords (first : takeWhile (not . isOption) rest)
      where
        isOption l = "  -" `isPrefixOf` l

    usageFails :: String -> IO (ExitCode, ByteString, ByteString) -> IO ()
    usageFails label action = do
        (code, out, err) <- action
        (label, code) `shouldBe` (label, ExitFailure 2)
        out `shouldBe` BS.empty
        (label, BS.null err) `shouldBe` (label, False)

-- | Swaps the violating and the satisfying examples of one rule of a package.
swapExamples :: FilePath -> FilePath -> IO ()
swapExamples root file =
    mutateManifest root $ adjustKey "rules" swapRules
  where
    swapRules (Array items) = Array (fmap swapRule items)
    swapRules other = other
    swapRule (Object rule)
        | KeyMap.lookup "file" rule == Just (String (Text.pack file)) =
            Object (adjustKey "examples" swapKinds rule)
    swapRule other = other
    swapKinds (Object kinds) =
        Object . KeyMap.fromList $
            [ ("violating", fromMaybe Null (KeyMap.lookup "satisfying" kinds))
            , ("satisfying", fromMaybe Null (KeyMap.lookup "violating" kinds))
            ]
    swapKinds other = other

-- | Rewrites the value at a key, if there is one.
adjustKey :: Key.Key -> (Value -> Value) -> KeyMap.KeyMap Value -> KeyMap.KeyMap Value
adjustKey key change object =
    maybe object (\value -> KeyMap.insert key (change value) object) (KeyMap.lookup key object)

-- | The line @rules check@ prints for an outcome.
outcomeLine :: ExampleOutcome -> String
outcomeLine outcome =
    case (outcomeExpected outcome, outcomeObserved outcome) of
        (ExpectFires, ObservedFires) -> "ok: " <> place <> ": fires"
        (ExpectSilent, ObservedSilent) -> "ok: " <> place <> ": silent"
        (expected, observed) ->
            "FAIL: "
                <> place
                <> ": expected "
                <> word expected
                <> ", observed "
                <> saw observed
  where
    place = outcomeRule outcome <> ": " <> outcomeExample outcome
    word ExpectFires = "fires"
    word ExpectSilent = "silent"
    saw ObservedFires = "fires"
    saw ObservedSilent = "silent"
    saw (ObservedRefusal why) = "could not be evaluated: " <> Text.unpack why

-- | The rendered refusal the library gives for a directory.
refusalOf :: FilePath -> IO ByteString
refusalOf root =
    loadRuleSetPackage Nothing root >>= \case
        Left refusal -> pure (TextEncoding.encodeUtf8 (renderPackageRefusal refusal))
        Right _ -> fail "the package was expected to be refused"

-- | The objects of @sh:sourceShape@ in a report.
sourceShapes :: ByteString -> IO [Term]
sourceShapes report =
    case readTurtleGraph defaultLimits "report" report of
        Left refusal -> fail (show (renderRefusal refusal))
        Right graph ->
            pure
                [ object
                | Triple _ predicate object <- graphTriples graph
                , predicate == Iri "http://www.w3.org/ns/shacl#sourceShape"
                ]
