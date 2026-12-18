{- |
Module      : Cardano.Tx.RuleSetWalletSpec
Description : The wallet's current rule set file is expressible as a version 1 package.
License     : Apache-2.0

The @wallet@ fixture package carries the wallet's rule (the payment
minimum, its overlay and its order blueprint, with the evidence names the
wallet's file uses) in the version 1 layout. The wallet's own manifest
keys are not accepted as they are: each one maps to a version 1 key, as
@docs\/rule-set-package.md@ states.
-}
module Cardano.Tx.RuleSetWalletSpec (spec) where

import Control.Monad ((>=>))
import Data.ByteString.Lazy qualified as LBS
import Data.Text qualified as Text
import System.Directory (makeAbsolute)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.Process (readCreateProcessWithExitCode, shell)
import Test.Hspec (
    Spec,
    describe,
    expectationFailure,
    it,
    shouldBe,
    shouldSatisfy,
 )

import Cardano.Tx.RuleSet (
    EvidenceName (..),
    PackageOverlay (..),
    PackageRefusal (..),
    PackageRule (..),
    RefusalFile (..),
    RefusalReason (..),
    RuleSetPackage (..),
    checkPackageExamples,
    examplesHold,
    loadRuleSetPackage,
    renderPackageRefusal,
 )

import Fixtures.RuleSet.Support (fixturesRoot, manifestPath, withPackageCopy)

-- | The wallet's rule set file, as its documentation shows it.
walletManifest :: LBS.ByteString
walletManifest =
    "{\"version\": 1, \"shapes\": \"shapes\", \"overlay\": \"operator.ttl\","
        <> " \"blueprints\": [{\"script\": \"07070707070707070707070707070707070707070707070707070707\","
        <> " \"file\": \"order.cip57.json\"}], \"evidence\": [\"overlay\", \"typed-datums\"]}"

spec :: Spec
spec = describe "wallet-migration" $ do
    it "a package carrying the wallet's rule loads" $
        withPackageCopy "wallet" $
            loadRuleSetPackage Nothing >=> \case
                Left refusal -> expectationFailure (Text.unpack (renderPackageRefusal refusal))
                Right package -> do
                    packageEvidence package `shouldBe` [OverlayEvidence, TypedDatums]
                    fmap overlayFile (packageOverlay package) `shouldBe` Just "overlay/operator.ttl"
                    [script | (script, _, _) <- packageBlueprints package]
                        `shouldSatisfy` ((== 1) . length)
                    map ruleFile (packageRules package)
                        `shouldBe` ["rules/payment-minimum.shacl.ttl"]

    it "its examples hold" $
        withPackageCopy "wallet" $
            loadRuleSetPackage Nothing >=> \case
                Left refusal -> expectationFailure (Text.unpack (renderPackageRefusal refusal))
                Right package -> do
                    let outcomes = checkPackageExamples package
                    outcomes `shouldSatisfy` (not . null)
                    outcomes `shouldSatisfy` examplesHold

    it "carries the wallet's rule file, overlay and blueprint byte for byte" $
        withPackageCopy "wallet" $ \root -> do
            -- the digests were printed by sha256sum over the wallet's own files
            -- (provenance: test/fixtures/rule-set-packages/WALLET-PROVENANCE.md)
            digestFile <- makeAbsolute (fixturesRoot </> "wallet-source.sha256")
            digests <- readFile digestFile
            lines digests `shouldSatisfy` ((== 3) . length)
            (code, out, err) <-
                readCreateProcessWithExitCode
                    (shell ("cd '" <> root <> "' && sha256sum -c '" <> digestFile <> "'"))
                    ""
            (code, out, err) `shouldBe` (ExitSuccess, out, "")
            length (lines out) `shouldBe` 3

    it "the wallet's own manifest is not a version 1 manifest: its keys are named" $
        withPackageCopy "wallet" $ \root -> do
            LBS.writeFile (manifestPath root) walletManifest
            loadRuleSetPackage Nothing root >>= \case
                Left (PackageRefusal found (MalformedManifest detail)) -> do
                    found `shouldBe` AtFile "rule-set.json"
                    -- version and shapes are keys of the old file
                    detail `shouldSatisfy` \d ->
                        any (`Text.isInfixOf` d) ["version", "shapes", "format", "rules"]
                other -> expectationFailure ("unexpected: " <> either show (const "a package") other)
