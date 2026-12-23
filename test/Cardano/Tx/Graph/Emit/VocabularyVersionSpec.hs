{- |
Module      : Cardano.Tx.Graph.Emit.VocabularyVersionSpec
Description : One vocabulary version always gives the same graph.
License     : Apache-2.0

The emitter takes the vocabulary version whose graph it writes; a rule set
package is judged on the graph of the version it names; each supported
version has recorded graphs it must still make, which reach every term of
the vocabulary but for a listed few.
-}
module Cardano.Tx.Graph.Emit.VocabularyVersionSpec (spec) where

import Control.Exception (evaluate)
import Control.Monad (forM_, when)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BS8
import Data.List (isInfixOf, sort)
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import System.Directory (
    createDirectoryLink,
    createFileLink,
    doesFileExist,
    removeFile,
 )
import System.Environment (lookupEnv)
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import System.Timeout (timeout)

import Cardano.Ledger.Api.Scripts.Data (hashData)

import Cardano.Tx.Graph.Emit (
    EmitFormat (Turtle),
    emitWithDatums,
    serialize,
 )
import Cardano.Tx.Graph.Emit.Lookup (BnodeName (..))
import Cardano.Tx.Graph.Emit.Monad (tellTriple)
import Cardano.Tx.Graph.Emit.Project (clusterBlocks, leafTypeText)
import Cardano.Tx.Graph.Emit.Triple qualified as Emitted
import Cardano.Tx.Graph.Emit.Version (
    VocabularyVersion (..),
    emitVersion,
    firstVersion,
    supportedVersions,
    supportedVocabularies,
    versionVocabulary,
 )
import Cardano.Tx.Graph.Emit.Vocab (
    allVocabTerms,
    typedPredicateNamespace,
    vocabIri,
 )
import Cardano.Tx.Graph.Rules.Load (loadRulesFile, rulesEntities)
import Cardano.Tx.Graph.Rules.Load.Types (LeafType)
import Cardano.Tx.Package.Tree (PackageTree (..))
import Cardano.Tx.RuleSet (
    ExampleOutcome (..),
    Observation (..),
    PackageRefusal (..),
    RefusalReason (..),
    RuleSetPackage,
    checkPackageExamples,
    compileRuleSetPackage,
    compileRuleSetPackageWith,
    emitForPackage,
    renderPackageRefusal,
 )
import Cardano.Tx.Shacl (
    Graph,
    Literal (..),
    Term (..),
    Triple (..),
    graphTriples,
 )

import Fixtures.VocabularyGraphs (
    CaseInputs (..),
    caseEmitted,
    checkVersion,
    emitterInput,
    graphFromLines,
    graphLines,
    graphOfEmitted,
    readCase,
    readRecordedGraph,
    recordMissing,
    recordedNames,
    recordingsRoot,
    sameGraph,
    versionDirectory,
    versionFile,
 )
import Fixtures.VocabularyGraphs.Cases (recordedCaseNames, recordedCases)

import Test.Hspec (
    Spec,
    anyIOException,
    beforeAll_,
    describe,
    expectationFailure,
    it,
    shouldBe,
    shouldNotBe,
    shouldReturn,
    shouldSatisfy,
    shouldThrow,
 )

spec :: Spec
spec = describe "vocabulary versions" . beforeAll_ recordWhenAsked $ do
    recordedSpec
    coverageSpec
    comparisonSpec
    recorderSpec
    versionSpec

{- | With @VOCABULARY_GRAPHS_RECORD=1@, records the cases each supported
version has no recording of. A recording that is there is never written
again, whatever is asked.
-}
recordWhenAsked :: IO ()
recordWhenAsked = do
    asked <- lookupEnv "VOCABULARY_GRAPHS_RECORD"
    when (asked == Just "1") $ do
        cases <- recordedCases
        mapM_
            (\version -> recordMissing recordingsRoot version cases)
            supportedVersions

----------------------------------------------------------------------
-- Recorded graphs
----------------------------------------------------------------------

recordedSpec :: Spec
recordedSpec = describe "recorded graphs" $ do
    it "0.1.0-phaseA is a supported version" $ do
        versionVocabulary firstVersion
            `shouldBe` (ontology, "0.1.0-phaseA")
        supportedVocabularies `shouldSatisfy` elem (ontology, "0.1.0-phaseA")

    it "each supported version still makes its recorded graphs" $ do
        names <- recordedCaseNames
        found <-
            concat
                <$> mapM
                    (\version -> checkVersion recordingsRoot version names)
                    supportedVersions
        case found of
            [] -> pure ()
            _ -> expectationFailure (unlines found)

    it "operator entities do not change the statements" $ do
        inputs <-
            readCase
                (versionDirectory recordingsRoot firstVersion </> case01)
        rules <-
            loadRulesFile
                ("test/fixtures/tx-graph" </> case01 </> "rules.yaml")
        entities <- either (fail . show) (pure . rulesEntities) rules
        bare <- orFail (caseEmitted firstVersion inputs)
        named <- orFail (emitterInput firstVersion entities inputs)
        bareGraph <- orFail (graphOfEmitted bare)
        namedGraph <- orFail (graphOfEmitted named)
        -- the fixture declares entities, so there is something to ignore
        length entities `shouldSatisfy` (> 0)
        graphLines namedGraph `shouldBe` graphLines bareGraph
  where
    case01 = "01-amaru-treasury-swap"

----------------------------------------------------------------------
-- Coverage of the vocabulary
----------------------------------------------------------------------

{- | The terms and identifier kinds no recorded graph holds, each with why.
A term that a transaction can reach belongs in a case, not here.
-}
unreached :: [(Text, Text)]
unreached =
    [
        ( cardano "GovAction"
        , "no writer of this class: five of the seven actions are written with a class of their own, a no-confidence and an information action with none"
        )
    ,
        ( cardano "MetadatumElement"
        , "no writer: an element of a metadata list has its properties and no class"
        )
    ,
        ( cardano "MetadatumEntry"
        , "no writer: a labelled metadata entry has its properties and no class"
        )
    ,
        ( cardano "MetadatumMapEntry"
        , "no writer: a pair of a metadata map has its properties and no class"
        )
    ,
        ( cardano "Policy"
        , "no writer of the class: a policy is an identifier of leaf type Policy"
        )
    ]

coverageSpec :: Spec
coverageSpec = describe "what the recorded graphs reach" $ do
    it "every term and identifier kind of the vocabulary but the listed ones" $
        forM_ supportedVersions $ \version -> do
            missed <- notReached recordingsRoot version
            (versionName version, missed)
                `shouldBe` (versionName version, sort (map fst unreached))

    it "is read from each version's own recordings" $
        withSystemTempDirectory "vocabulary-versions" $ \root -> do
            inputs <- inputsNamed "body-fields"
            recordMissing root testVersion [("body-fields", inputs)]
                `shouldReturn` ["body-fields"]
            notReached root testVersion
                >>= (`shouldSatisfy` elem (cardano "VoterCommitteeHot"))

    it "asks for what the emitter writes outside the vocabulary's terms" $
        withSystemTempDirectory "vocabulary-versions" $ \root -> do
            inputs <- inputsNamed "body-fields"
            recordMissing root firstVersion [("body-fields", inputs)]
                `shouldReturn` ["body-fields"]
            missed <- notReached root firstVersion
            filter (`elem` missed) ["leaf type Bytes", "map :key", "map :value"]
                `shouldBe` ["leaf type Bytes", "map :key", "map :value"]

    it "a predicate made from a blueprint" $ do
        graphs <- recordedGraphs
        [ p
            | Triple _ (Iri p) _ <- concatMap graphTriples graphs
            , p == typedPredicateNamespace <> "Order_amount"
            ]
            `shouldSatisfy` (not . null)

    it "every listed term has its reason" $
        [name | (name, reason) <- unreached, Text.null reason]
            `shouldBe` []

{- | What a version's recordings do not reach, of the terms of the
vocabulary, the identifier kinds and the other names the emitter writes.
-}
notReached :: FilePath -> VocabularyVersion -> IO [Text]
notReached root version = do
    let directory = versionDirectory root version
    names <- recordedNames directory
    graphs <- mapM (readRecordedGraph . (directory </>)) names
    let triples = concatMap graphTriples graphs
        reachedTerms =
            Set.fromList
                [iri | Triple s p o <- triples, Iri iri <- [s, p, o]]
        identifiers =
            Set.fromList
                [ s
                | Triple s (Iri p) (Iri o) <- triples
                , p == rdf "type"
                , o == cardano "Identifier"
                ]
        -- the two predicates of a map entry, written beside the typed ones
        reachedMaps =
            Set.fromList
                [ "map :" <> key
                | Triple _ (Iri p) _ <- triples
                , key <- ["key", "value"]
                , ("#" <> key) `Text.isSuffixOf` p
                ]
        reachedKinds =
            Set.fromList
                [ "leaf type " <> literalLexical kind
                | Triple s (Iri p) (Lit kind) <- triples
                , p == cardano "leafType"
                , s `Set.member` identifiers
                ]
        required =
            Set.fromList $
                map vocabIri allVocabTerms
                    <> [rdf "type", rdf "first", rdf "rest", rdf "nil"]
                    <> [cardano "decodeError"]
                    -- the kind of a byte string a blueprint types, and
                    -- the predicates of a map entry: not in the two
                    -- enumerations
                    <> ["leaf type Bytes", "map :key", "map :value"]
                    <> [ "leaf type " <> leafTypeText kind
                       | kind <- [minBound .. maxBound :: LeafType]
                       ]
    pure . sort . Set.toList $
        Set.difference
            required
            (Set.unions [reachedTerms, reachedKinds, reachedMaps])

recordedGraphs :: IO [Graph]
recordedGraphs = do
    let directory = versionDirectory recordingsRoot firstVersion
    names <- recordedNames directory
    mapM (readRecordedGraph . (directory </>)) names

----------------------------------------------------------------------
-- The comparison
----------------------------------------------------------------------

comparisonSpec :: Spec
comparisonSpec = describe "the comparison of two graphs" $ do
    it "does not search on when a statement without blank nodes differs" $ do
        let alike =
                [ "_:n" <> Text.pack (show k) <> " <p:p> \"leaf\""
                | k <- [1 .. 12 :: Int]
                ]
        one <- graph ("<p:s> <p:q> \"1\"" : alike)
        other <- graph ("<p:s> <p:q> \"2\"" : alike)
        timeout 5_000_000 (evaluate (sameGraph one other))
            `shouldReturn` Just False

    it "takes a recorded graph with blank nodes renamed and lines shuffled" $ do
        lines' <- recordedLines
        renamed <-
            orFail . graphFromLines . reverse $
                map (Text.replace "_:" "_:renamed") lines'
        original <- orFail (graphFromLines lines')
        graphLines renamed `shouldNotBe` graphLines original
        sameGraph original renamed `shouldBe` True

    it "refuses a recorded graph with a statement gained, lost or changed" $ do
        lines' <- recordedLines
        original <- orFail (graphFromLines lines')
        let fee = "<" <> cardano "hasFee" <> ">"
            (fees, others) = break (Text.isInfixOf fee) lines'
        (before, line, after) <- case others of
            line : after -> pure (fees, line, after)
            [] -> fail "the recorded graph has no fee line"
        let gained = "_:extra " <> fee <> " \"1\" ." : lines'
            lost = before <> after
            changed =
                before
                    <> [Text.unwords (init (init (Text.words line)) <> ["\"987654321\"", "."])]
                    <> after
        mapM_
            ( \mutant -> do
                other <- orFail (graphFromLines mutant)
                sameGraph original other `shouldBe` False
                sameGraph other original `shouldBe` False
            )
            [gained, lost, changed]

    it "tells apart graphs that are alike once blank labels are erased" $ do
        one <- graph ["_:a <p:p> \"1\"", "_:b <p:p> \"2\"", "_:a <p:q> \"3\"", "_:b <p:q> \"4\""]
        other <- graph ["_:a <p:p> \"1\"", "_:b <p:p> \"2\"", "_:a <p:q> \"4\"", "_:b <p:q> \"3\""]
        sameGraph one other `shouldBe` False

    it "tells apart one cycle of six blank nodes from two of three" $ do
        six <- graph (cycleOf ["a", "b", "c", "d", "e", "f"])
        threes <- graph (cycleOf ["g", "h", "i"] <> cycleOf ["j", "k", "l"])
        relabelled <- graph (cycleOf ["m", "o", "q", "n", "r", "p"])
        sameGraph six threes `shouldBe` False
        sameGraph six relabelled `shouldBe` True
  where
    recordedLines = do
        bytes <-
            BS.readFile $
                versionDirectory recordingsRoot firstVersion
                    </> "body-fields"
                    </> "graph.nt"
        pure (Text.lines (TextEncoding.decodeUtf8 bytes))
    cycleOf names =
        [ "_:" <> from <> " <p:next> _:" <> to
        | (from, to) <- zip names (drop 1 names <> take 1 names)
        ]

----------------------------------------------------------------------
-- The recorder
----------------------------------------------------------------------

recorderSpec :: Spec
recorderSpec = describe "the recorder of graphs" $ do
    it "writes the cases that are missing and no file that is there" $
        withSystemTempDirectory "vocabulary-versions" $ \root -> do
            cases <- recordedCases
            (firstCase, secondCase) <- case cases of
                one : two : _ -> pure (one, two)
                _ -> fail "fewer than two cases"
            recordMissing root firstVersion [firstCase]
                `shouldReturn` [fst firstCase]
            let directory =
                    versionDirectory root firstVersion </> fst firstCase
                graphFile = directory </> "graph.nt"
                txFile = directory </> "transaction.hex"
            altered <- (<> "# altered\n") <$> BS.readFile graphFile
            BS.writeFile graphFile altered
            txAltered <- (<> "\n") <$> BS.readFile txFile
            BS.writeFile txFile txAltered
            recordMissing root firstVersion [firstCase, secondCase]
                `shouldReturn` [fst secondCase]
            BS.readFile graphFile `shouldReturn` altered
            BS.readFile txFile `shouldReturn` txAltered
            -- with the graph alone missing, the inputs there keep their bytes
            removeFile graphFile
            recordMissing root firstVersion [firstCase]
                `shouldReturn` [fst firstCase]
            BS.readFile txFile `shouldReturn` txAltered
            recordedNames (versionDirectory root firstVersion)
                `shouldReturn` sort [fst firstCase, fst secondCase]

    it "creates each file so that a name already taken stops the write" $
        withSystemTempDirectory "vocabulary-versions" $ \root -> do
            inputs <- inputsNamed "body-fields"
            let one = ("body-fields", inputs)
                directory =
                    versionDirectory root firstVersion </> "body-fields"
                elsewhere = root </> "elsewhere"
            recordMissing root firstVersion [one]
                `shouldReturn` ["body-fields"]
            -- a link to no file: looking for the file finds none, and
            -- writing to the name would write through it
            removeFile (directory </> "graph.nt")
            createFileLink elsewhere (directory </> "graph.nt")
            recordMissing root firstVersion [one] `shouldReturn` []
            doesFileExist elsewhere `shouldReturn` False

----------------------------------------------------------------------
-- A version
----------------------------------------------------------------------

-- | A version the test adds: the first one's statements and one more.
testVersion :: VocabularyVersion
testVersion =
    firstVersion
        { versionName = "0.2.0-test"
        , versionStatements = \input ->
            versionStatements firstVersion input <> [marker]
        }
  where
    marker =
        Emitted.BodySection
            { Emitted.sectionHeader = "Marker."
            , Emitted.sectionBlocks =
                clusterBlocks . tellTriple $
                    Emitted.Triple
                        (Emitted.SBnode (BnodeName "marker1"))
                        Emitted.PRdfType
                        (Emitted.OIri "cardano:VersionMarker")
            }

versionSpec :: Spec
versionSpec = describe "a version of the emitter" $ do
    it "the first version writes what emit writes" $ do
        inputs <- inputsNamed "inputs-and-outputs"
        let datums =
                Map.fromList
                    [(hashData d, d) | d <- caseDatums inputs]
        viaVersion <-
            orFail . either (Left . show) Right $
                emitVersion
                    firstVersion
                    datums
                    (caseTransaction inputs)
                    (caseResolved inputs)
                    []
                    []
        viaEmit <-
            orFail . either (Left . show) Right $
                emitWithDatums
                    datums
                    (caseTransaction inputs)
                    (caseResolved inputs)
                    []
                    []
        viaVersion `shouldBe` viaEmit

    it "another version writes its own statements, and emit does not" $ do
        inputs <- inputsNamed "body-fields"
        first' <- orFail (caseEmitted firstVersion inputs)
        second <- orFail (caseEmitted testVersion inputs)
        turtle first' `shouldSatisfy` (not . BS.isInfixOf "VersionMarker")
        -- the added statements are scoped to the transaction as the rest are
        turtle second
            `shouldSatisfy` BS.isInfixOf "_marker1 a cardano:VersionMarker"

    it "a package is judged on the graph of the version it names" $ do
        naming <- packageNaming "0.2.0-test"
        package <-
            shouldCompile
                (compileRuleSetPackageWith [firstVersion, testVersion] Nothing naming)
        map outcomeObserved (checkPackageExamples package)
            `shouldBe` [ObservedFires, ObservedFires]

    it "a package naming the first version is not judged on another" $ do
        naming <- packageNaming "0.1.0-phaseA"
        package <-
            shouldCompile
                (compileRuleSetPackageWith [firstVersion, testVersion] Nothing naming)
        map outcomeObserved (checkPackageExamples package)
            `shouldBe` [ObservedSilent, ObservedSilent]

    it "gives a consumer the graph of the version a package names" $ do
        inputs <- inputsNamed "body-fields"
        let marked version = do
                naming <- packageNaming version
                package <-
                    shouldCompile
                        ( compileRuleSetPackageWith
                            [firstVersion, testVersion]
                            Nothing
                            naming
                        )
                emitted <-
                    orFail . either (Left . show) Right $
                        emitForPackage
                            package
                            Map.empty
                            (caseTransaction inputs)
                            (caseResolved inputs)
                pure ("VersionMarker" `BS.isInfixOf` turtle emitted)
        marked "0.2.0-test" `shouldReturn` True
        marked "0.1.0-phaseA" `shouldReturn` False

    it "is refused by the loader when the emitter does not support it" $ do
        naming <- packageNaming "0.2.0-test"
        case compileRuleSetPackage Nothing naming of
            Left refusal@(PackageRefusal _ (UnsupportedVocabulary _ version)) -> do
                version `shouldBe` "0.2.0-test"
                Text.unpack (renderPackageRefusal refusal)
                    `shouldSatisfy` isInfixOf "0.2.0-test"
            Left refusal ->
                expectationFailure
                    (Text.unpack (renderPackageRefusal refusal))
            Right _ -> expectationFailure "the package loaded"

    it "fails the recorded graphs when it has no recordings" $ do
        names <- recordedCaseNames
        found <- checkVersion recordingsRoot testVersion names
        take 1 found `shouldBe` ["0.2.0-test: no recordings"]

    it "starts a folder by stating its version" $
        withRecorded $ \root ->
            BS.readFile (versionDirectory root firstVersion </> versionFile)
                `shouldReturn` TextEncoding.encodeUtf8
                    (Text.unlines [ontology, "0.1.0-phaseA"])

    it "takes no folder that states no version, and states none for it" $
        withRecorded $ \root -> do
            let stated = versionDirectory root firstVersion </> versionFile
            removeFile stated
            refusesFolder root firstVersion
                `shouldReturn` "0.1.0-phaseA: no recorded-for says what the recordings are of"
            doesFileExist stated `shouldReturn` False

    it "takes no folder of another ontology under the same name" $
        withRecorded $ \root ->
            refusesFolder
                root
                firstVersion{versionOntology = "https://example.test/other"}
                `shouldReturn` otherFolder "0.1.0-phaseA"

    it "takes no folder under a name with a trailing slash" $
        withRecorded $ \root ->
            refusesFolder root firstVersion{versionName = "0.1.0-phaseA/"}
                `shouldReturn` otherFolder "0.1.0-phaseA/"

    it "takes no folder that links to another version's" $
        withRecorded $ \root -> do
            createDirectoryLink
                "0.1.0-phaseA"
                (versionDirectory root testVersion)
            refusesFolder root testVersion
                `shouldReturn` otherFolder "0.2.0-test"

    it "fails the recorded graphs when a listed case is not recorded" $
        withSystemTempDirectory "vocabulary-versions" $ \root -> do
            inputs <- inputsNamed "body-fields"
            recordMissing root firstVersion [("body-fields", inputs)]
                `shouldReturn` ["body-fields"]
            checkVersion root firstVersion ["body-fields"]
                `shouldReturn` []
            checkVersion root firstVersion ["body-fields", "other"]
                `shouldReturn` ["0.1.0-phaseA/other: not recorded"]
  where
    turtle = serialize Turtle "version"
    -- a folder of the first version with one case, in a root of its own
    withRecorded act =
        withSystemTempDirectory "vocabulary-versions" $ \root -> do
            inputs <- inputsNamed "body-fields"
            recordMissing root firstVersion [("body-fields", inputs)]
                `shouldReturn` ["body-fields"]
            act root
    otherFolder name =
        name
            <> ": the recordings are of "
            <> Text.unpack ontology
            <> " 0.1.0-phaseA"
    -- the recorder adds nothing and the check says why, which is returned
    refusesFolder root version = do
        inputs <- inputsNamed "body-fields"
        recordMissing root version [("added", inputs)]
            `shouldThrow` anyIOException
        recordedNames (versionDirectory root version)
            `shouldReturn` ["body-fields"]
        found <- checkVersion root version ["body-fields"]
        case filter (not . isInfixOf "graph is not") found of
            [why] -> pure why
            _ -> fail (unlines found)

----------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------

-- | A graph of statements written without their full stops.
graph :: [Text] -> IO Graph
graph statements = orFail (graphFromLines [s <> " ." | s <- statements])

-- | The inputs of a case, by name.
inputsNamed :: String -> IO CaseInputs
inputsNamed name =
    recordedCases
        >>= maybe (fail ("no case " <> name)) pure . lookup name

{- | A package naming a version, with one rule that fires on the marker of
the test version, over the two examples of the @minimal@ package.
-}
packageNaming :: Text -> IO PackageTree
packageNaming version = do
    let examples = "test/fixtures/rule-set-packages/packages/minimal/examples"
    small <- BS.readFile (examples </> "small-payment.hex")
    large <- BS.readFile (examples </> "large-payment.hex")
    pure
        PackageTree
            { treeFiles =
                Map.fromList
                    [ ("rule-set.json", manifest)
                    , ("rules/marker.shacl.ttl", markerRule)
                    , ("examples/small-payment.hex", small)
                    , ("examples/large-payment.hex", large)
                    ]
            , treeDirectories = Set.fromList ["examples", "rules"]
            }
  where
    manifest =
        BS8.unlines
            [ "{ \"format\": 1, \"name\": \"marked\", \"version\": \"1.0.0\","
            , "  \"vocabulary\": { \"iri\": \"" <> TextEncoding.encodeUtf8 ontology <> "\","
            , "                  \"version\": \"" <> TextEncoding.encodeUtf8 version <> "\" },"
            , "  \"evidence\": [],"
            , "  \"rules\": [ { \"file\": \"rules/marker.shacl.ttl\", \"examples\": {"
            , "    \"violating\": [ { \"transaction\": \"examples/small-payment.hex\" } ],"
            , "    \"satisfying\": [ { \"transaction\": \"examples/large-payment.hex\" } ] } } ] }"
            ]

markerRule :: ByteString
markerRule =
    BS8.unlines
        [ "@prefix sh:  <http://www.w3.org/ns/shacl#> ."
        , "@prefix t:   <https://example.test/rules/marker#> ."
        , ""
        , "t:marker"
        , "    a sh:NodeShape ;"
        , "    sh:targetSubjectsOf <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#hasOutput> ;"
        , "    sh:severity sh:Violation ;"
        , "    sh:sparql ["
        , "        sh:message \"{$this} is marked by {?marker}.\" ;"
        , "        sh:select \"\"\""
        , "            PREFIX cardano: <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#>"
        , "            SELECT $this ?marker WHERE {"
        , "                $this cardano:hasOutput ?value ."
        , "                ?marker a cardano:VersionMarker ."
        , "            }"
        , "        \"\"\" ;"
        , "    ] ."
        ]

shouldCompile ::
    Either PackageRefusal RuleSetPackage -> IO RuleSetPackage
shouldCompile =
    either (fail . Text.unpack . renderPackageRefusal) pure

orFail :: Either String a -> IO a
orFail = either fail pure

ontology :: Text
ontology =
    "https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano/transactions"

cardano :: Text -> Text
cardano =
    ("https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#" <>)

rdf :: Text -> Text
rdf = ("http://www.w3.org/1999/02/22-rdf-syntax-ns#" <>)
