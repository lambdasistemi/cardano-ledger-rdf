module TurtleSpec (spec) where

import Cardano.Tx.Shacl
import Control.Monad (forM, forM_)
import Data.ByteString qualified as BS
import Data.List (sort)
import Data.Text (Text)
import Data.Text qualified as Text
import Helpers
import System.Directory (doesFileExist, listDirectory)
import System.FilePath ((</>))
import Test.Hspec

triplesOf :: [Text] -> IO [Triple]
triplesOf body =
    graphTriples <$> graphOf (utf8 (Text.unlines body))

shouldReadAs :: [Text] -> [Triple] -> Expectation
shouldReadAs body expected = do
    got <- triplesOf body
    got `shouldBe` sort expected

t :: Term -> Term -> Term -> Triple
t = Triple

p :: Text
p = "@prefix ex: <http://example.org/> ."

refusedAt :: [Text] -> Reason -> Maybe Int -> Expectation
refusedAt body reason line = do
    refusal <-
        case readTurtleGraph
            defaultLimits
            "data.ttl"
            (utf8 (Text.unlines body)) of
            Left r -> pure r
            Right g -> do
                expectationFailure
                    ("accepted: " <> show (graphTriples g))
                fail "accepted"
    refusalReason refusal `shouldSatisfy` sameKind reason
    refusalFile refusal `shouldBe` Just "data.ttl"
    refusalLine refusal `shouldBe` line
  where
    sameKind (Unsupported name) = (== Unsupported name)
    sameKind (Invalid _) = \case
        Invalid _ -> True
        _ -> False
    sameKind other = (== other)

spec :: Spec
spec = describe "Turtle reader" $ do
    it "reads @prefix and PREFIX declarations" $
        [ p
        , "PREFIX other: <http://other.example/>"
        , "ex:a ex:b other:c ."
        ]
            `shouldReadAs` [t (ex "a") (ex "b") (Iri "http://other.example/c")]

    it "resolves relative IRIs against @base" $
        [ "@base <http://example.org/dir/doc> ."
        , "<#frag> <rel> <> ."
        , "</root> <../up> <//other.example/x> ."
        ]
            `shouldReadAs` [ t
                                (Iri "http://example.org/dir/doc#frag")
                                (Iri "http://example.org/dir/rel")
                                (Iri "http://example.org/dir/doc")
                           , t
                                (ex "root")
                                (ex "up")
                                (Iri "http://other.example/x")
                           ]

    it "reads IRIs with unicode escapes" $
        ["<http://example.org/\\u0061> <http://example.org/b> <urn:c:d:0> ."]
            `shouldReadAs` [t (ex "a") (ex "b") (Iri "urn:c:d:0")]

    it "reads prefixed names with dots, digits, escapes and percent" $
        [p, "ex:_0 ex:a.b-c ex:x\\/y%20z:w ."]
            `shouldReadAs` [t (ex "_0") (ex "a.b-c") (ex "x/y%20z:w")]

    it "reads 'a' as rdf:type" $
        [p, "ex:a a ex:T ."]
            `shouldReadAs` [ t
                                (ex "a")
                                (Iri "http://www.w3.org/1999/02/22-rdf-syntax-ns#type")
                                (ex "T")
                           ]

    it "reads ';' and ',' lists, with a trailing ';'" $
        [p, "ex:a ex:p ex:x , ex:y ; ex:q ex:z ; ."]
            `shouldReadAs` [ t (ex "a") (ex "p") (ex "x")
                           , t (ex "a") (ex "p") (ex "y")
                           , t (ex "a") (ex "q") (ex "z")
                           ]

    it "reads nested blank-node property lists and []" $ do
        got <-
            triplesOf
                [p, "ex:a ex:p [ ex:q [ ex:r ex:s ] ] , [] ."]
        let objectsOf subject predicate =
                [ o
                | Triple s q o <- got
                , s == subject
                , q == ex predicate
                ]
        case objectsOf (ex "a") "p" of
            outer@[_, _] -> do
                let nested = [o | b <- outer, o <- objectsOf b "q"]
                length nested `shouldBe` 1
                concatMap (`objectsOf` "r") nested
                    `shouldBe` [ex "s"]
            other -> expectationFailure ("objects: " <> show other)
        length got `shouldBe` 4

    it "reads a statement that is only a property list" $ do
        got <- triplesOf [p, "[ ex:p ex:o ] ."]
        length got `shouldBe` 1

    it "gives one node per _: label" $ do
        got <- triplesOf [p, "_:x ex:p _:x . _:y ex:p ex:o ."]
        let subjects = [s | Triple s _ _ <- got]
        length subjects `shouldBe` 2
        [o | Triple s _ o <- got, s == o] `shouldSatisfy` ((== 1) . length)

    it "reads short strings with escapes, either quote" $
        [p, "ex:a ex:p \"q\\\"\\n\\t\\\\\\u0041\" , 'it\\'s' ."]
            `shouldReadAs` [ t (ex "a") (ex "p") (str "q\"\n\t\\A")
                           , t (ex "a") (ex "p") (str "it's")
                           ]

    it "reads triple-quoted strings with newlines and quotes" $
        [p, "ex:a ex:p \"\"\"one \"two\"", "three\"\"\" , '''x''y''' ."]
            `shouldReadAs` [ t (ex "a") (ex "p") (str "one \"two\"\nthree")
                           , t (ex "a") (ex "p") (str "x''y")
                           ]

    it "reads language tags, case folded" $
        [p, "ex:a ex:p \"hi\"@en-GB ."]
            `shouldReadAs` [ t
                                (ex "a")
                                (ex "p")
                                ( Lit
                                    ( Literal
                                        "hi"
                                        "http://www.w3.org/1999/02/22-rdf-syntax-ns#langString"
                                        (Just "en-gb")
                                    )
                                )
                           ]

    it "reads typed literals" $
        [ p
        , "@prefix xsd: <http://www.w3.org/2001/XMLSchema#> ."
        , "ex:a ex:p \"01\"^^xsd:integer , \"x\"^^<http://example.org/t> ."
        ]
            `shouldReadAs` [ t (ex "a") (ex "p") (int "01")
                           , t
                                (ex "a")
                                (ex "p")
                                (Lit (Literal "x" "http://example.org/t" Nothing))
                           ]

    it "reads integer, decimal and boolean shorthand" $
        [p, "ex:a ex:p -5, +7, 1.50, true, false, 3."]
            `shouldReadAs` [ t (ex "a") (ex "p") (int "-5")
                           , t (ex "a") (ex "p") (int "+7")
                           , t (ex "a") (ex "p") (typed "1.50" "decimal")
                           , t (ex "a") (ex "p") (typed "true" "boolean")
                           , t (ex "a") (ex "p") (typed "false" "boolean")
                           , t (ex "a") (ex "p") (int "3")
                           ]

    it "ignores comments" $
        ["# head", p <> " # after", "ex:a # here", " ex:p \"#not\" . #"]
            `shouldReadAs` [t (ex "a") (ex "p") (str "#not")]

    it "collapses duplicate statements" $
        [p, "ex:a ex:p ex:o . ex:a ex:p ex:o ."]
            `shouldReadAs` [t (ex "a") (ex "p") (ex "o")]

    describe "refuses what is outside the grammar, with file and line" $ do
        it "an undeclared prefix" $
            refusedAt ["", "ex:a ex:p ex:o ."] (Invalid "") (Just 2)
        it "a relative IRI without @base" $
            refusedAt ["<a> <urn:p> <urn:o> ."] (Invalid "") (Just 1)
        it "an RDF collection" $
            refusedAt
                [p, "ex:a ex:p (ex:b ex:c) ."]
                (Unsupported "RDF collection")
                (Just 2)
        it "a double literal" $
            refusedAt
                [p, "ex:a ex:p 1.0e5 ."]
                (Unsupported "double literal")
                (Just 2)
        it "a SPARQL-style BASE" $
            refusedAt
                ["BASE <http://example.org/>"]
                (Unsupported "BASE")
                (Just 1)
        it "a literal subject" $
            refusedAt [p, "\"a\" ex:p ex:o ."] (Invalid "") (Just 2)
        it "an unterminated string" $
            refusedAt [p, "ex:a ex:p \"abc ."] (Invalid "") (Just 2)
        it "a missing final dot" $
            refusedAt [p, "ex:a ex:p ex:o"] (Invalid "") (Just 3)
        it "bytes that are not UTF-8" $
            case readTurtleGraph
                defaultLimits
                "data.ttl"
                (BS.pack [0x3C, 0xFF, 0x3E]) of
                Left r -> refusalFile r `shouldBe` Just "data.ttl"
                Right _ -> expectationFailure "accepted"

    it "reads every graph the emitter's golden fixtures hold" $ do
        let root = "../test/fixtures/tx-graph"
        names <- sort <$> listDirectory root
        files <-
            fmap concat $
                forM names $ \name -> do
                    let file = root </> name </> "expected.ttl"
                    present <- doesFileExist file
                    pure [file | present]
        length files `shouldSatisfy` (>= 30)
        forM_ files $ \file -> do
            bytes <- BS.readFile file
            case readTurtleGraph defaultLimits file bytes of
                Left r ->
                    expectationFailure (file <> ": " <> show r)
                Right graph ->
                    graphTriples graph `shouldSatisfy` (not . null)
