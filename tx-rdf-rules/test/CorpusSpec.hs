module CorpusSpec (spec) where

import Cardano.Tx.Shacl
import Control.Monad (forM, forM_)
import Data.ByteString qualified as BS
import Data.List (isPrefixOf, isSuffixOf, nub, sort)
import Data.Text qualified as Text
import Data.Text.IO qualified as TextIO
import System.Directory (listDirectory)
import System.FilePath ((</>))
import Test.Hspec

corpus :: FilePath
corpus = "test/corpus"

data Row = Row
    { rowShapes :: FilePath
    , rowShape :: Term
    , rowFires :: FilePath
    , rowPasses :: FilePath
    }
    deriving (Show)

manifest :: IO [Row]
manifest = do
    text <- TextIO.readFile (corpus </> "manifest.tsv")
    forM
        [ Text.splitOn "\t" line
        | line <- Text.lines text
        , not ("#" `Text.isPrefixOf` line)
        , not (Text.null line)
        ]
        $ \case
            [shapes, shape, fires, passes] ->
                pure
                    Row
                        { rowShapes = Text.unpack shapes
                        , rowShape = Iri shape
                        , rowFires = Text.unpack fires
                        , rowPasses = Text.unpack passes
                        }
            other -> fail ("bad manifest line: " <> show other)

readCorpus :: FilePath -> FilePath -> IO Graph
readCorpus kind name = do
    let path = corpus </> kind </> name
    bytes <- BS.readFile path
    either (fail . show) pure (readTurtleGraph defaultLimits path bytes)

-- | What a shape targets.
data Target = SubjectsOf Term | InstancesOf Term
    deriving (Eq, Show)

-- | Targets per shape, read from the shape file itself.
targetsIn :: FilePath -> IO [(Term, Target)]
targetsIn name = do
    graph <- readCorpus "shapes" name
    pure
        [ (shape, target p object)
        | Triple shape p object <- graphTriples graph
        , p `elem` [sh "targetSubjectsOf", sh "targetClass"]
        ]
  where
    sh = Iri . ("http://www.w3.org/ns/shacl#" <>)
    target p
        | p == sh "targetClass" = InstancesOf
        | otherwise = SubjectsOf

{- | The nodes of a graph that a target selects: the subjects of a
predicate, or the nodes typed with a class or one of its subclasses.
-}
selectedBy :: Graph -> Target -> [Term]
selectedBy graph = \case
    SubjectsOf predicate ->
        [s | Triple s p _ <- triples, p == predicate]
    InstancesOf class' ->
        [ s
        | Triple s p c <- triples
        , p == Iri rdfType
        , c `elem` subclasses [class'] [class']
        ]
  where
    triples = graphTriples graph
    rdfType = "http://www.w3.org/1999/02/22-rdf-syntax-ns#type"
    subClassOf = Iri "http://www.w3.org/2000/01/rdf-schema#subClassOf"
    subclasses seen = \case
        [] -> seen
        c : more ->
            let below =
                    nub
                        [ s
                        | Triple s p o <- triples
                        , p == subClassOf
                        , o == c
                        , s `notElem` seen
                        ]
             in subclasses (seen <> below) (more <> below)

resultsFor :: Row -> FilePath -> IO [Result]
resultsFor row graphName = do
    let path = corpus </> "shapes" </> rowShapes row
    bytes <- BS.readFile path
    shapes <- either (fail . show) pure (loadShapes defaultLimits [(path, bytes)])
    graph <- readCorpus "graphs" graphName
    report <-
        either (fail . show) pure (validate defaultLimits shapes graph)
    pure [r | r <- reportResults report, resultShape r == rowShape row]

{- | The corpus copy is the whole shipped file, or the beginning of it: a
shipped rule may grow after the shape the corpus pins, never change it.
-}
beginningOf :: FilePath -> FilePath -> Spec
beginningOf copy original =
    it (copy <> " is the beginning of " <> original) $ do
        a <- BS.readFile (corpus </> copy)
        b <- BS.readFile original
        BS.take (BS.length a) b `shouldBe` a

identical :: FilePath -> FilePath -> Spec
identical copy original =
    it (copy <> " is byte-identical to " <> original) $ do
        a <- BS.readFile (corpus </> copy)
        b <- BS.readFile original
        a `shouldBe` b

spec :: Spec
spec = describe "corpus" $ do
    it "lists every shape of every shape file" $ do
        rows <- manifest
        files <- sort <$> listDirectory (corpus </> "shapes")
        files `shouldSatisfy` (not . null)
        declared <- forM files $ \file -> do
            shapes <- nub . map fst <$> targetsIn file
            shapes `shouldSatisfy` (not . null)
            pure [(file, shape) | shape <- shapes]
        sort [(rowShapes r, rowShape r) | r <- rows]
            `shouldBe` sort (concat declared)

    it "fires and passes every shape, on a graph the shape targets" $ do
        rows <- manifest
        rows `shouldSatisfy` (not . null)
        forM_ rows $ \row -> do
            fired <- resultsFor row (rowFires row)
            (rowShape row, length fired) `shouldSatisfy` ((> 0) . snd)
            passed <- resultsFor row (rowPasses row)
            (rowShape row, passed) `shouldBe` (rowShape row, [])
            targets <- targetsIn (rowShapes row)
            graph <- readCorpus "graphs" (rowPasses row)
            concat
                [ selectedBy graph target
                | (shape, target) <- targets
                , shape == rowShape row
                ]
                `shouldSatisfy` (not . null)

    it "covers every severity and a blank focus node" $ do
        rows <- manifest
        fired <- concat <$> forM rows (\row -> resultsFor row (rowFires row))
        sort (nub (map resultSeverity fired))
            `shouldBe` [Info, Warning, Violation]
        [resultSeverity r | r <- fired, resultShape r == defaulted]
            `shouldSatisfy` (\s -> not (null s) && all (== Violation) s)
        [() | Result{resultFocus = Blank _} <- fired]
            `shouldSatisfy` (not . null)

    let study = "../docs/case-studies/2026-05-amaru-treasury"
        docs = study </> "shapes"
        package = study </> "rule-set"
    beginningOf
        "shapes/case-self-swap.shacl.ttl"
        (package </> "rules" </> "self-swap.shacl.ttl")
    identical
        "shapes/case-attested-disbursement.shacl.ttl"
        (docs </> "attested-disbursement.shacl.ttl")

    let golden name =
            "../test/fixtures/tx-graph" </> name </> "expected.ttl"
    identical "graphs/body-alice-bob.ttl" (golden "02-alice-bob-ada")
    identical "graphs/body-multi-asset.ttl" (golden "03-multi-asset-transfer")
    identical "graphs/body-contingency.ttl" (golden "08-contingency-disburse")
    identical "graphs/body-timelock.ttl" (golden "19-native-script-timelock")
    ckeriSpec
  where
    defaulted = Iri "https://example.test/rules/severity#defaulted"

-- | The results of rule files of the corpus over one graph of it.
verdictOf :: [FilePath] -> FilePath -> IO [Result]
verdictOf rules graphName = do
    sources <-
        forM rules $ \name -> do
            let path = corpus </> "shapes" </> name
            bytes <- BS.readFile path
            pure (path, bytes)
    shapes <- either (fail . show) pure (loadShapes defaultLimits sources)
    graph <- readCorpus "graphs" graphName
    report <-
        either (fail . show) pure (validate defaultLimits shapes graph)
    pure (reportResults report)

-- | The rules of cardano-keri the corpus copies.
ckeriRules :: IO [FilePath]
ckeriRules =
    sort
        . filter ("ckeri-" `isPrefixOf`)
        <$> listDirectory (corpus </> "shapes")

ruleNamed :: String -> FilePath
ruleNamed name = "ckeri-" <> name <> ".shacl.ttl"

shapeIn :: [Result] -> String -> [Result]
shapeIn results name =
    [ r
    | r <- results
    , resultShape r == Iri ("urn:ckeri:rule#" <> Text.pack name)
    ]

{- | The fixtures of cardano-keri's signer rules: the names of the graphs
the corpus holds as @ckeri-NAME-unaltered.ttl@, each with its altered
twin, and the ones a @ckeri-NAME.held@ file marks.
-}
signerFixtures :: IO ([String], [String])
signerFixtures = do
    files <- listDirectory (corpus </> "graphs")
    let stems suffix =
            sort
                [ take (length f - length suffix - 6) (drop 6 f)
                | f <- files
                , "ckeri-" `isPrefixOf` f
                , suffix `isSuffixOf` f
                ]
    pure
        ( stems "-unaltered.ttl"
            `intersectingWith` stems "-altered.ttl"
        , stems ".held"
        )
  where
    intersectingWith a b
        | a == b = a
        | otherwise = error ("unaltered and altered fixtures differ: " <> show (a, b))

ckeriSpec :: Spec
ckeriSpec = do
    describe "ckeri-rules-load" $ do
        it "loads the three signer rules, each alone and together" $ do
            rules <- ckeriRules
            rules
                `shouldBe` [ ruleNamed "attestation-burn-only-chosen"
                           , ruleNamed "no-foreign-script-carried"
                           , ruleNamed "nothing-but-payments"
                           ]
            forM_ ([rules] <> map pure rules) $ \group -> do
                sources <-
                    forM group $ \name -> do
                        let path = corpus </> "shapes" </> name
                        bytes <- BS.readFile path
                        pure (path, bytes)
                either
                    (expectationFailure . Text.unpack . renderRefusal)
                    (const (pure ()))
                    (loadShapes defaultLimits sources)

    describe "jena-agreement: the verdict on each fixture" $ do
        let payments = [ruleNamed "nothing-but-payments"]
            scripts = [ruleNamed "no-foreign-script-carried"]
        it "has the thirteen signer fixtures, two of them held" $ do
            (names, held) <- signerFixtures
            length names `shouldBe` 13
            held `shouldBe` ["checkpoint-convict", "sweep"]
            held `shouldSatisfy` all (`elem` names)
        it "passes every transaction as built, and reports the altered one, under each signer rule" $ do
            (names, held) <- signerFixtures
            forM_ names $ \name -> do
                let graph part = "ckeri-" <> name <> "-" <> part <> ".ttl"
                    built = graph "unaltered"
                    altered = graph "altered"
                reports name "no-foreign-script-carried" "as built" False
                    =<< verdictOf scripts built
                reports name "no-foreign-script-carried" "altered" True
                    =<< verdictOf scripts altered
                reports name "nothing-but-payments" "altered" True
                    =<< verdictOf payments altered
                -- a held step pays a payee the signer cannot name
                reports name "nothing-but-payments" "as built" (name `elem` held)
                    =<< verdictOf payments built
        it "reports a burn of an attestation other than the chosen one, of two, and passes the chosen one and no choice" $ do
            let burn = [ruleNamed "attestation-burn-only-chosen"]
                reported graph = length <$> verdictOf burn graph
            reported "ckeri-burn-rule-chosen.ttl" `shouldReturn` 0
            reported "ckeri-burn-rule-no-choice.ttl" `shouldReturn` 0
            reported "ckeri-burn-rule-another.ttl" `shouldReturn` 2
            reported "ckeri-burn-rule-two.ttl" `shouldReturn` 1
        it "judges a rule by its own shape when the three are loaded together" $ do
            rules <- ckeriRules
            results <- verdictOf rules "ckeri-burn-altered.ttl"
            (not (null (shapeIn results "NoForeignScriptCarried")), not (null (shapeIn results "NothingButPayments")))
                `shouldBe` (True, True)
            shapeIn results "AttestationBurnOnlyChosen" `shouldSatisfy` null

-- | Whether a rule reported on a fixture, with the fixture in the failure.
reports :: String -> String -> String -> Bool -> [Result] -> Expectation
reports name rule part wanted results =
    (name, rule, part, not (null results))
        `shouldBe` (name, rule, part, wanted)
