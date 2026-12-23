{- |
Module      : Cardano.Tx.RuleSetExamplesSpec
Description : The examples discipline: every rule fires on its violating examples and is silent on its satisfying ones.
License     : Apache-2.0

The positive case is the @payments@ fixture package: four rules, each with
more than one example in at least one kind, and rules that fire only when
the package's overlay, blueprints or producers are used. The negative
cases break a copy of it in one way each and show that the discipline
notices.
-}
module Cardano.Tx.RuleSetExamplesSpec (spec) where

import Cardano.Crypto.Hash (hashToTextAsHex)
import Cardano.Ledger.Api.Tx (txIdTx)
import Cardano.Ledger.Hashes (extractHash)
import Cardano.Ledger.TxIn (TxId (..))
import Cardano.Tx.Decode (ConwayTx, decodeConwayTxInput)
import Control.Monad (forM_)
import Data.Aeson (Value (..))
import Data.Aeson qualified as Aeson
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString qualified as BS
import Data.Foldable (toList)
import Data.List (sort)
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Numeric (showHex)
import System.Directory (createDirectoryIfMissing)
import System.FilePath ((</>))
import Test.Hspec (
    Spec,
    describe,
    it,
    shouldBe,
    shouldSatisfy,
 )

import Cardano.Tx.RuleSet (
    ExampleOutcome (..),
    Expectation (..),
    Observation (..),
    RuleSetPackage (..),
    checkPackageExamples,
    examplesHold,
    loadRuleSetPackage,
    renderPackageIdentity,
    renderPackageRefusal,
 )

import Fixtures.RuleSet.Support (
    Step (..),
    deleteAt,
    editAt,
    manifestPath,
    mutateManifest,
    packagesRoot,
    readJson,
    releasedPackage,
    removeManifestField,
    setAt,
    withPackageCopy,
 )
import Fixtures.RuleSet.Transactions (
    Encoding (..),
    byronCollateralSpender,
    byronPayer,
    byronProducer,
    byronReferencer,
    byronSpender,
    encodeExample,
    unresolvedCollateral,
 )

-- | Loads a package, failing the test with the refusal if it is refused.
loaded :: FilePath -> IO RuleSetPackage
loaded root =
    loadRuleSetPackage Nothing root >>= \case
        Right package -> pure package
        Left refusal -> fail (Text.unpack (renderPackageRefusal refusal))

{- | The examples of @payments@ as released that spend an input no producer
resolves, each with the number of its placeholder.
-}
releasedPayments :: [(FilePath, Int)]
releasedPayments =
    [ ("payment-minimum/one-small.hex", 1)
    , ("payment-minimum/two-small.cbor", 2)
    , ("payment-minimum/two-large.json", 3)
    , ("payment-minimum/one-large.hex", 4)
    , ("frozen-destination/to-order.hex", 5)
    , ("frozen-destination/to-key.hex", 6)
    , ("order-amount/small-order.hex", 7)
    , ("order-amount/large-order.hex", 8)
    ]

-- | The same for @register-advance@, whose advances all spend one wallet input.
releasedAdvance :: [(FilePath, Int)]
releasedAdvance =
    map
        (,44)
        [ "keep-names-the-successor.hex"
        , "keep-names-a-missing-index.hex"
        , "keep-pays-less-than-the-premium.hex"
        , "keep-pays-the-payee.hex"
        , "deposit-needs-no-payee.hex"
        , "convict-is-not-an-advance.hex"
        ]

-- | The examples that could not be evaluated, each with why.
refusals :: [ExampleOutcome] -> [(FilePath, Text)]
refusals outcomes =
    [ (outcomeExample o, why)
    | o <- outcomes
    , ObservedRefusal why <- [outcomeObserved o]
    ]

-- | Why an example with these inputs unresolved is not evaluated.
unresolved :: [Text] -> Text
unresolved inputs =
    "no producer of the example resolves " <> Text.intercalate ", " inputs

-- | The first output of a transaction, as a report names it.
firstOutput :: ConwayTx -> Text
firstOutput = outputAt 0

-- | An output of a transaction by its index, as a report names it.
outputAt :: Int -> ConwayTx -> Text
outputAt index tx =
    let TxId hash = txIdTx tx
     in hashToTextAsHex (extractHash hash) <> "#" <> Text.pack (show index)

{- | The first output of a placeholder input of the builders, numbered below
256, as a report names it.
-}
placeholder :: Int -> Text
placeholder n =
    Text.justifyRight 64 '0' (Text.pack (showHex n "")) <> "#0"

-- | A producer of the payments package.
producer :: FilePath -> IO ConwayTx
producer path = do
    bytes <- BS.readFile (packagesRoot </> "payments/examples" </> path)
    either (fail . show) pure (decodeConwayTxInput bytes)

{- | Adds a transaction to the violating examples of the resolved-input rule,
with the producers listed.
-}
addExample :: FilePath -> String -> ConwayTx -> [Text] -> IO ()
addExample root name tx producers = do
    let path = "examples/added/" <> name <> ".hex"
    createDirectoryIfMissing True (root </> "examples/added")
    BS.writeFile (root </> path) (encodeExample CborHex tx)
    editAt root [K "rules", I 2, K "examples", K "violating"] $ \case
        Just (Array examples) ->
            Just . Array $
                examples
                    <> pure
                        ( Aeson.object
                            [ "transaction" Aeson..= path
                            , "producers" Aeson..= producers
                            ]
                        )
        other -> other

-- | The outcomes of a copy of the payments package changed in one way.
outcomesAfter :: (FilePath -> IO ()) -> IO [ExampleOutcome]
outcomesAfter change =
    withPackageCopy "payments" $ \root -> do
        change root
        checkPackageExamples <$> loaded root

{- | (rule, example, expected) for every example of the manifest, in
manifest order: the oracle for what the report must list.
-}
manifestEntries :: FilePath -> IO [(FilePath, FilePath, Expectation)]
manifestEntries root = do
    manifest <- readJson (manifestPath root)
    pure
        [ (rule, example, expected)
        | Object top <- [manifest]
        , Just (Array rules) <- [KeyMap.lookup "rules" top]
        , Object entry <- toList rules
        , Just (String ruleText) <- [KeyMap.lookup "file" entry]
        , Just (Object examples) <- [KeyMap.lookup "examples" entry]
        , (kind, expected) <- [("violating", ExpectFires), ("satisfying", ExpectSilent)]
        , Just (Array list) <- [KeyMap.lookup (Key.fromText kind) examples]
        , Object item <- toList list
        , Just (String exampleText) <- [KeyMap.lookup "transaction" item]
        , let rule = Text.unpack ruleText
              example = Text.unpack exampleText
        ]

spec :: Spec
spec = describe "examples-discipline" $ do
    describe "a package whose rules behave as its examples say" $ do
        it "holds" $
            withPackageCopy "payments" $ \root -> do
                package <- loaded root
                let outcomes = checkPackageExamples package
                outcomes `shouldSatisfy` examplesHold

        it "reports one entry per rule and example, as the manifest lists them" $
            withPackageCopy "payments" $ \root -> do
                package <- loaded root
                entries <- manifestEntries root
                length entries `shouldBe` 11
                [ (outcomeRule o, outcomeExample o, outcomeExpected o)
                    | o <- checkPackageExamples package
                    ]
                    `shouldBe` entries

        it "has more than one rule, and more than one example of a kind" $
            withPackageCopy "payments" $ \root -> do
                entries <- manifestEntries root
                length (distinct [rule | (rule, _, _) <- entries]) `shouldSatisfy` (> 1)
                let perRuleAndKind =
                        [ length [() | (r, _, k') <- entries, r == rule, k' == kind]
                        | rule <- distinct [r | (r, _, _) <- entries]
                        , kind <- [ExpectFires, ExpectSilent]
                        ]
                maximum perRuleAndKind `shouldSatisfy` (> 1)

        it "observes a rule firing on each violating example and silent on each satisfying one" $
            withPackageCopy "payments" $ \root -> do
                package <- loaded root
                forM_ (checkPackageExamples package) $ \outcome ->
                    ( outcomeExample outcome
                    , outcomeObserved outcome
                    )
                        `shouldBe` ( outcomeExample outcome
                                   , case outcomeExpected outcome of
                                        ExpectFires -> ObservedFires
                                        ExpectSilent -> ObservedSilent
                                   )

        it "holds for the minimal and the wallet fixture packages" $
            forM_ ["minimal", "wallet"] $ \name ->
                withPackageCopy name $ \root -> do
                    package <- loaded root
                    checkPackageExamples package `shouldSatisfy` examplesHold
                    checkPackageExamples package `shouldSatisfy` (not . null)

    describe "a rule that never fires" $ do
        it "does not hold, and the violating examples are silent" $ do
            outcomes <- outcomesAfter $ \root -> do
                source <- BS.readFile (root <> "/rules/payment-minimum.shacl.ttl")
                BS.writeFile (root <> "/rules/payment-minimum.shacl.ttl") . TextEncoding.encodeUtf8 $
                    Text.replace
                        "FILTER (?lovelace < 10000000)"
                        "FILTER (?lovelace < 0)"
                        (TextEncoding.decodeUtf8 source)
            outcomes `shouldSatisfy` (not . examplesHold)
            [ outcomeObserved o
                | o <- outcomes
                , outcomeRule o == "rules/payment-minimum.shacl.ttl"
                , outcomeExpected o == ExpectFires
                ]
                `shouldBe` [ObservedSilent, ObservedSilent]
            -- the other rules are unaffected
            [ o
                | o <- outcomes
                , outcomeRule o /= "rules/payment-minimum.shacl.ttl"
                , outcomeObserved o /= expectedObservation (outcomeExpected o)
                ]
                `shouldBe` []

    describe "a rule that fires on a satisfying example" $
        it "does not hold, and the satisfying examples fire" $ do
            outcomes <- outcomesAfter $ \root ->
                -- the same transactions, with the two kinds exchanged
                editAt root [K "rules", I 0, K "examples"] $ \case
                    Just (Object examples) ->
                        Just . Object $
                            KeyMap.fromList
                                [ ("violating", fromMaybe Null (KeyMap.lookup "satisfying" examples))
                                , ("satisfying", fromMaybe Null (KeyMap.lookup "violating" examples))
                                ]
                    other -> other
            outcomes `shouldSatisfy` (not . examplesHold)
            [ outcomeObserved o
                | o <- outcomes
                , outcomeRule o == "rules/payment-minimum.shacl.ttl"
                , outcomeExpected o == ExpectSilent
                ]
                `shouldBe` [ObservedFires, ObservedFires]

    describe "the example graph is the package's, with its overlay, blueprints and producers" $ do
        it "uses the overlay: without it the overlay rule is silent on its violating example" $ do
            outcomes <- outcomesAfter $ \root -> do
                mutateManifest root (removeManifestField "overlay")
                setAt root [K "evidence"] (Aeson.toJSON ["resolved-inputs", "typed-datums" :: Text])
            silentOnViolating "rules/frozen-destination.shacl.ttl" outcomes
            outcomes `shouldSatisfy` (not . examplesHold)

        it "uses the blueprints: without them the typed-datum rule is silent on its violating example" $ do
            outcomes <- outcomesAfter $ \root -> do
                mutateManifest root (removeManifestField "blueprints")
                setAt root [K "evidence"] (Aeson.toJSON ["resolved-inputs", "overlay" :: Text])
            silentOnViolating "rules/order-amount.shacl.ttl" outcomes
            outcomes `shouldSatisfy` (not . examplesHold)

        it "uses the producers: without them the resolved-input rule is silent on its violating examples" $ do
            outcomes <- outcomesAfter $ \root -> do
                -- where the outputs are not evidence, an unresolved input is judged
                setAt root [K "evidence"] (Aeson.toJSON ["overlay", "typed-datums" :: Text])
                deleteAt root [K "rules", I 2, K "examples", K "violating", I 0, K "producers"]
                deleteAt root [K "rules", I 2, K "examples", K "violating", I 1, K "producers"]
            silentOnViolating "rules/spent-input-minimum.shacl.ttl" outcomes
            outcomes `shouldSatisfy` (not . examplesHold)

        it "resolves the inputs it has a producer for, and leaves the others unresolved" $ do
            outcomes <- outcomesAfter $ \root -> do
                setAt root [K "evidence"] (Aeson.toJSON ["overlay", "typed-datums" :: Text])
                -- spends-both with only the small producer: the large input
                -- stays unresolved, the small one still decides
                setAt
                    root
                    [K "rules", I 2, K "examples", K "violating", I 1, K "producers"]
                    (Aeson.toJSON ["examples/spent-input-minimum/producer-small.hex" :: Text])
            outcomes `shouldSatisfy` examplesHold

    describe "an example whose producer pays a Byron address"
        $ forM_
            [ ("an input", byronSpender)
            , ("a collateral input", byronCollateralSpender)
            ]
        $ \(what, spender) ->
            it ("is reported as a refusal when it is used as " <> what) $ do
                outcomes <- outcomesAfter $ \root -> do
                    createDirectoryIfMissing True (root </> "examples/byron")
                    BS.writeFile
                        (root </> "examples/byron/producer.hex")
                        (encodeExample CborHex byronProducer)
                    BS.writeFile
                        (root </> "examples/byron/spender.hex")
                        (encodeExample CborHex spender)
                    editAt root [K "rules", I 2, K "examples", K "violating"] $ \case
                        Just (Array examples) ->
                            Just . Array $
                                examples
                                    <> pure
                                        ( Aeson.object
                                            [ "transaction" Aeson..= ("examples/byron/spender.hex" :: Text)
                                            , "producers" Aeson..= (["examples/byron/producer.hex"] :: [Text])
                                            ]
                                        )
                        other -> other
                let byron =
                        [ outcomeObserved o
                        | o <- outcomes
                        , outcomeExample o == "examples/byron/spender.hex"
                        ]
                byron `shouldSatisfy` \case
                    [ObservedRefusal reason] -> "Byron" `Text.isInfixOf` reason
                    _ -> False
                outcomes `shouldSatisfy` (not . examplesHold)
                -- the other entries are still evaluated
                length outcomes `shouldSatisfy` (> 1)

    describe "an example that reads, as a reference input, an output paid to a Byron address" $
        it "is judged as it is when the producer is not supplied: not a refusal, not an exception" $ do
            let outcomesWith producers = outcomesAfter $ \root -> do
                    setAt root [K "evidence"] (Aeson.toJSON ["overlay", "typed-datums" :: Text])
                    createDirectoryIfMissing True (root </> "examples/byron")
                    BS.writeFile
                        (root </> "examples/byron/producer.hex")
                        (encodeExample CborHex byronProducer)
                    BS.writeFile
                        (root </> "examples/byron/referencer.hex")
                        (encodeExample CborHex byronReferencer)
                    editAt root [K "rules", I 2, K "examples", K "violating"] $ \case
                        Just (Array examples) ->
                            Just . Array $
                                examples
                                    <> pure
                                        ( Aeson.object
                                            [ "transaction" Aeson..= ("examples/byron/referencer.hex" :: Text)
                                            , "producers" Aeson..= producers
                                            ]
                                        )
                        other -> other
                observedAt outcomes =
                    [ outcomeObserved o
                    | o <- outcomes
                    , outcomeExample o == "examples/byron/referencer.hex"
                    ]
            supplied <- outcomesWith ["examples/byron/producer.hex" :: Text]
            unsupplied <- outcomesWith ([] :: [Text])
            length (observedAt supplied) `shouldBe` 1
            observedAt supplied `shouldBe` observedAt unsupplied
            observedAt supplied `shouldSatisfy` all (\case ObservedRefusal _ -> False; _ -> True)

    describe "an example with an input no listed producer resolves" $ do
        it "does not hold, violating or satisfying, though the rule would fire" $ do
            outcomes <- outcomesAfter $ \root -> do
                -- spends-both keeps the small producer, on whose output
                -- the rule still fires
                setAt
                    root
                    [K "rules", I 2, K "examples", K "violating", I 1, K "producers"]
                    (Aeson.toJSON ["examples/spent-input-minimum/producer-small.hex" :: Text])
                deleteAt root [K "rules", I 2, K "examples", K "satisfying", I 0, K "producers"]
            large <- firstOutput <$> producer "spent-input-minimum/producer-large.hex"
            refusals outcomes
                `shouldBe` [ ("examples/spent-input-minimum/spends-both.hex", unresolved [large])
                           , ("examples/spent-input-minimum/spends-large.hex", unresolved [large])
                           ]
            outcomes `shouldSatisfy` (not . examplesHold)

        it "names the index of each input" $ do
            outcomes <- outcomesAfter $ \root ->
                deleteAt
                    root
                    [K "rules", I 0, K "examples", K "satisfying", I 1, K "producers"]
            funding <- producer "payment-minimum/funding.hex"
            refusals outcomes
                `shouldBe` [ ("examples/payment-minimum/one-large.hex", unresolved [outputAt 3 funding])
                           ]

        it "names them before a Byron output of a producer" $ do
            outcomes <- outcomesAfter $ \root -> do
                createDirectoryIfMissing True (root </> "examples/byron")
                BS.writeFile
                    (root </> "examples/byron/producer.hex")
                    (encodeExample CborHex byronProducer)
                addExample
                    root
                    "collateral"
                    byronCollateralSpender
                    ["examples/byron/producer.hex"]
            refusals outcomes
                `shouldSatisfy` \case
                    [("examples/added/collateral.hex", why)] ->
                        (unresolved [placeholder 22] <> "; the input ") `Text.isPrefixOf` why
                            && "Byron" `Text.isInfixOf` why
                    _ -> False

        it "names them before a Byron payment by the example itself" $ do
            outcomes <- outcomesAfter $ \root ->
                addExample root "payer" byronPayer []
            refusals outcomes
                `shouldBe` [
                               ( "examples/added/payer.hex"
                               , unresolved [placeholder 24]
                                    <> "; an output is paid to a Byron address, which the transaction graph cannot hold"
                               )
                           ]

        it "names a reference input as it names a spent one" $ do
            outcomes <- outcomesAfter $ \root ->
                addExample root "referencer" byronReferencer []
            refusals outcomes
                `shouldBe` [
                               ( "examples/added/referencer.hex"
                               , unresolved
                                    [ placeholder 23
                                    , firstOutput byronProducer
                                    ]
                               )
                           ]

        it "does not name a collateral input" $ do
            outcomes <- outcomesAfter $ \root ->
                addExample
                    root
                    "collateral"
                    unresolvedCollateral
                    ["examples/spent-input-minimum/producer-large.hex"]
            refusals outcomes `shouldBe` []
            length outcomes `shouldBe` 12

    describe "the packages as released before their examples were repaired"
        $ forM_
            [ ("payments", "sha256:14b286c7d634649939392963b1f62772a9200d9f55bf2c502946825d47139da9", releasedPayments)
            , ("register-advance", "sha256:78cac9abc47e4f8e9ab0a14126cbe2e01e1e1147353856965e41ac38e9176d52", releasedAdvance)
            ]
        $ \(name, identity, inputs) ->
            it (name <> " keeps its identity and names what each example leaves unresolved") $ do
                package <- loaded (releasedPackage name)
                renderPackageIdentity (packageId package) `shouldBe` identity
                refusals (checkPackageExamples package)
                    `shouldBe` [ ("examples/" <> example, unresolved [placeholder n])
                               | (example, n) <- inputs
                               ]

    describe "examplesHold" $ do
        let outcome = ExampleOutcome "r" "e"
        it "is true for an empty report and for entries as expected" $ do
            examplesHold [] `shouldBe` True
            examplesHold
                [ outcome ExpectFires ObservedFires
                , outcome ExpectSilent ObservedSilent
                ]
                `shouldBe` True
        it "is false when a rule is silent on a violating example" $
            examplesHold [outcome ExpectFires ObservedSilent] `shouldBe` False
        it "is false when a rule fires on a satisfying example" $
            examplesHold [outcome ExpectSilent ObservedFires] `shouldBe` False
        it "is false when an example could not be evaluated" $ do
            examplesHold [outcome ExpectFires (ObservedRefusal "x")] `shouldBe` False
            examplesHold [outcome ExpectSilent (ObservedRefusal "x")] `shouldBe` False
        it "is false when any one entry is not as expected" $
            examplesHold
                ( replicate 5 (outcome ExpectFires ObservedFires)
                    <> [outcome ExpectSilent ObservedFires]
                    <> replicate 5 (outcome ExpectSilent ObservedSilent)
                )
                `shouldBe` False
  where
    distinct = foldr (\x acc -> if x `elem` acc then acc else x : acc) [] . sort
    expectedObservation = \case
        ExpectFires -> ObservedFires
        ExpectSilent -> ObservedSilent
    silentOnViolating rule outcomes =
        [ outcomeObserved o
        | o <- outcomes
        , outcomeRule o == Text.unpack (Text.pack rule)
        , outcomeExpected o == ExpectFires
        ]
            `shouldSatisfy` (\observed -> not (null observed) && all (== ObservedSilent) observed)
