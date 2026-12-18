module CorpusSpec (spec) where

import Cardano.Tx.Shacl
import Control.Monad (forM, forM_)
import Data.ByteString qualified as BS
import Data.List (nub, sort)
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

-- | Target predicates per shape, read from the shape file itself.
targetsIn :: FilePath -> IO [(Term, Term)]
targetsIn name = do
    graph <- readCorpus "shapes" name
    pure
        [ (shape, predicate)
        | Triple shape p predicate <- graphTriples graph
        , p == Iri "http://www.w3.org/ns/shacl#targetSubjectsOf"
        ]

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
            [ s
                | Triple s p _ <- graphTriples graph
                , (rowShape row, p) `elem` targets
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
  where
    defaulted = Iri "https://example.test/rules/severity#defaulted"
