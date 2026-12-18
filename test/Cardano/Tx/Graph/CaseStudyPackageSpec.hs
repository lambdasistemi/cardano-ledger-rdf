{- |
Module      : Cardano.Tx.Graph.CaseStudyPackageSpec
Description : The Amaru treasury case study, published as a rule set package.
License     : Apache-2.0

The case study's rules are one version 1 package, checked here with the
loader, the examples discipline and the built executable (the command a
hosted job runs). The package replaces the shapes directory: no rule file
is published twice. Its overlay is what @cq-rdf overlay@ writes for the
case study's overlay file, and its blueprint is the one the case study's
pipeline already used.
-}
module Cardano.Tx.Graph.CaseStudyPackageSpec (spec) where

import Control.Monad (filterM, forM, forM_)
import Data.ByteString.Char8 qualified as BS8
import Data.List (group, isInfixOf, isSuffixOf, sort)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import System.Directory (doesDirectoryExist, doesFileExist, listDirectory)
import System.Exit (ExitCode (..))
import System.FilePath (takeFileName, (</>))
import Test.Hspec (
    Spec,
    describe,
    it,
    runIO,
    shouldBe,
    shouldContain,
    shouldNotBe,
    shouldSatisfy,
 )

import Cardano.Tx.Graph.Exe (runExe, withCqRdf)
import Cardano.Tx.RuleSet (
    PackageOverlay (..),
    PackageRule (..),
    RuleSetPackage (..),
    checkPackageExamples,
    examplesHold,
    loadRuleSetPackage,
    renderPackageRefusal,
 )
import Cardano.Tx.Shacl (
    Term (Blank, Iri),
    Triple (..),
    defaultLimits,
    graphTriples,
    readTurtleGraph,
 )

import Fixtures.RuleSet.Graph (allExamples, exampleGraph)
import Fixtures.RuleSet.Support (shellIdentity)
import Fixtures.RuleSet.Transactions (
    caseStudyPackage,
    caseStudyRoot,
    sundaeOrderScriptHashHex,
 )

spec :: Spec
spec = describe "Amaru treasury case study package" $ do
    let root = caseStudyRoot </> caseStudyPackage
    loaded <- runIO (loadRuleSetPackage Nothing root)

    describe "case-study-package" $ do
        it "loads as a version 1 package" $
            either (Left . Text.unpack . renderPackageRefusal) (const (Right ())) loaded
                `shouldBe` Right ()

        case loaded of
            Left _ -> pure ()
            Right package -> do
                it "has the self-swap rule" $
                    map ruleFile (packageRules package)
                        `shouldContain` ["rules/self-swap.shacl.ttl"]

                it "has, for every rule, a violating and a satisfying example" $ do
                    length (packageRules package) `shouldSatisfy` (> 0)
                    forM_ (packageRules package) $ \rule -> do
                        length (ruleViolating rule) `shouldSatisfy` (> 0)
                        length (ruleSatisfying rule) `shouldSatisfy` (> 0)

                it "has more than one example of each kind for every rule" $
                    forM_ (packageRules package) $ \rule -> do
                        length (ruleViolating rule) `shouldSatisfy` (> 1)
                        length (ruleSatisfying rule) `shouldSatisfy` (> 1)

                it "holds: every violating example fires and every satisfying one is silent" $
                    checkPackageExamples package `shouldSatisfy` examplesHold

                it "is bound to the Sundae order script and its overlay" $ do
                    map (\(hash, _, _) -> show hash) (packageBlueprints package)
                        `shouldSatisfy` (\hashes -> length hashes == 1 && all (sundaeOrderScriptHashHex `isInfixOf`) hashes)
                    packageOverlay package `shouldSatisfy` (/= Nothing)

                -- silence on a graph that lacks the evidence proves nothing:
                -- every example graph must carry the typed order datum, and
                -- the examples that spend must carry resolved inputs
                it "judges graphs that carry the typed order datum" $
                    forM_ (allExamples package) $ \(_, _, example) ->
                        case exampleGraph package example of
                            Left reason -> fail (Text.unpack reason)
                            Right graph ->
                                [ ()
                                | Triple _ (Iri predicate) _ <- graphTriples graph
                                , "OrderDatum_destination" `Text.isSuffixOf` predicate
                                ]
                                    `shouldSatisfy` (not . null)

                it "judges graphs that carry the resolved inputs" $
                    forM_ (allExamples package) $ \(_, _, example) ->
                        case exampleGraph package example of
                            Left reason -> fail (Text.unpack reason)
                            Right graph ->
                                [ ()
                                | Triple _ (Iri predicate) _ <- graphTriples graph
                                , "#resolvedTo" `Text.isSuffixOf` predicate
                                ]
                                    `shouldSatisfy` (not . null)

    describe "one copy of each rule file" $ do
        it "publishes no rule file twice under docs" $ do
            files <- rulesUnder "docs"
            let names = map takeFileName files
            names `shouldSatisfy` (not . null)
            filter ((> 1) . length) (group (sort names)) `shouldBe` []
            files `shouldContain` [root </> "rules" </> "self-swap.shacl.ttl"]

        it "keeps no copy of the rule in the old shapes directory" $
            doesFileExist (caseStudyRoot </> "shapes" </> "self-swap.shacl.ttl")
                >>= (`shouldBe` False)

    describe "case-study-in-ci" $ withCqRdf $ \cqRdf -> do
        it "passes `cq-rdf rules check` on the package" $ do
            (code, out, err) <- runExe cqRdf ["rules", "check", root]
            (code, BS8.unpack err) `shouldBe` (ExitSuccess, "")
            BS8.unpack out `shouldContain` "package: amaru-treasury-may-2026 "

        it "gives the identity the documented recipe gives" $ do
            expected <- shellIdentity root
            (code, out, _) <- runExe cqRdf ["rules", "id", root]
            code `shouldBe` ExitSuccess
            TextEncoding.decodeUtf8 out `shouldBe` expected <> "\n"

        it "carries the statements that `cq-rdf overlay` writes for the case study's overlay file" $ do
            (code, out, _) <-
                runExe cqRdf ["overlay", "--in", caseStudyRoot </> "overlay.yaml"]
            code `shouldBe` ExitSuccess
            written <-
                either (fail . show) (pure . graphTriples) $
                    readTurtleGraph defaultLimits "overlay.yaml" out
            case loaded of
                Left _ -> fail "the package does not load"
                Right package -> case packageOverlay package of
                    Nothing -> fail "the package has no overlay"
                    Just overlay -> do
                        -- a package does not follow imports, so the ontology
                        -- header is the one thing it leaves out; a node
                        -- without a name is known by its own statements, so
                        -- the two are the same graph up to the names of
                        -- blank nodes and nothing else
                        length written `shouldSatisfy` (> 50)
                        canonical (filter (not . ontologyHeader) written)
                            `shouldBe` canonical (overlayTriples overlay)
                        -- the comparison tells apart a graph that gives two
                        -- nodes each other's object
                        canonical (swapAttested (overlayTriples overlay))
                            `shouldNotBe` canonical (overlayTriples overlay)

-- | The statements about the ontology the overlay file declares.
ontologyHeader :: Triple -> Bool
ontologyHeader (Triple subject _ _) =
    subject == Iri "https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/manifest/2026-05-amaru-treasury#"

{- | The statements of a graph, sorted, with every blank node renamed after
its own statements: two graphs that differ only in the names of their blank
nodes have the same form, and a graph that moves a statement from one node
to another does not. A graph with a blank node as an object is refused:
the form would not tell nodes apart by their place in it.
-}
canonical :: [Triple] -> Either String [Triple]
canonical triples
    | not (null [() | Triple _ _ (Blank _) <- triples]) =
        Left "a blank node is an object"
    | otherwise = Right (sort (map rename triples))
  where
    rename (Triple s p o) = Triple (name s) p o
    name = \case
        Blank label ->
            Blank (Text.pack (show (sort [(p, o) | Triple (Blank l) p o <- triples, l == label])))
        term -> term

-- | The graph with two attestations exchanging what they attest.
swapAttested :: [Triple] -> [Triple]
swapAttested triples =
    case [o | Triple (Blank _) p o <- triples, isAttests p] of
        first : second : _ | first /= second -> map swap triples
          where
            swap (Triple s@(Blank _) p o)
                | isAttests p, o == first = Triple s p second
                | isAttests p, o == second = Triple s p first
            swap triple = triple
        _ -> triples
  where
    isAttests = (== Iri "https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/treasury#attests")

-- | Every rule file under a directory.
rulesUnder :: FilePath -> IO [FilePath]
rulesUnder directory = do
    entries <- map (directory </>) <$> listDirectory directory
    directories <- filterM doesDirectoryExist entries
    nested <- forM directories rulesUnder
    pure (filter (".shacl.ttl" `isSuffixOf`) entries <> concat nested)
