module SubsetSpec (spec) where

import Cardano.Tx.Shacl
import Cardano.Tx.Shacl.Sparql (Query, Var, parseQuery, solutions)
import Control.Monad (forM_, void, (>=>))
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.List (sort)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (decodeUtf8)
import Helpers
import Test.Hspec

-- | One shape @ex:S@ over @sh:targetSubjectsOf ex:p@ running this SELECT.
selectShape :: Text -> Text -> (FilePath, ByteString)
selectShape message select =
    shapeFile
        [ "ex:S a sh:NodeShape ; sh:targetSubjectsOf ex:p ;"
        , "  sh:sparql [ sh:message \"" <> message <> "\" ;"
        , "    sh:select \"\"\""
        , "      PREFIX ex: <http://example.org/>"
        , "      " <> select
        , "    \"\"\" ] ."
        ]

-- | The results of a SELECT over a data graph.
rowsOf :: Text -> [Text] -> IO [Result]
rowsOf select body = resultsOf (selectShape "m" select) (exampleData body)

-- | The sorted messages of a SELECT, whose message is the given one.
messagesOf :: Text -> Text -> [Text] -> IO [Text]
messagesOf message select body =
    sort . map resultMessage
        <$> resultsOf (selectShape message select) (exampleData body)

-- | Why a SELECT over a data graph refuses the validation.
refusalOfRun :: Text -> [Text] -> IO Reason
refusalOfRun select body = do
    shapes <- either (fail . show) pure (loadOne (selectShape "m" select))
    graph <- graphOf (exampleData body)
    refusalReason <$> refusalOf (validate defaultLimits shapes graph)

-- | A SELECT over ?a, ?b and ?c of one node, with this FILTER.
operandQuery :: Text -> Text
operandQuery expression =
    "SELECT $this WHERE { $this ex:p ?a ; ex:q ?b ; ex:r ?c . FILTER ("
        <> expression
        <> ") }"

-- | The node whose ?a, ?b and ?c are these operands.
operandData :: [Text] -> [Text]
operandData operands =
    [ "ex:n "
        <> Text.intercalate
            " ; "
            (zipWith (\p v -> "ex:" <> p <> " " <> v) ["p", "q", "r"] operands)
        <> " ."
    ]

unsupportedNaming :: [Text] -> Reason -> Bool
unsupportedNaming needles = \case
    Unsupported name -> all (`Text.isInfixOf` name) needles
    _ -> False

corpus :: FilePath -> FilePath
corpus name = "test/corpus/" <> name

-- | The results of one corpus shape file over one corpus graph.
corpusResults :: FilePath -> FilePath -> IO [Result]
corpusResults shapeName graphName = do
    shapeBytes <- BS.readFile (corpus ("shapes/" <> shapeName))
    graphBytes <- BS.readFile (corpus ("graphs/" <> graphName))
    shapes <-
        either (fail . show) pure $
            loadShapes defaultLimits [(shapeName, shapeBytes)]
    graph <-
        either (fail . show) pure $
            readTurtleGraph defaultLimits graphName graphBytes
    report <- either (fail . show) pure (validate defaultLimits shapes graph)
    pure (reportResults report)

spec :: Spec
spec = describe "the value conservation subset" $ do
    distinctSpec
    arithmeticSpec
    disjunctionSpec
    subquerySpec
    sumSpec
    conservationSpec
    oneResultSpec
    workSpec

distinctSpec :: Spec
distinctSpec = describe "SELECT DISTINCT" $ do
    let joined = ["ex:a ex:p 1, 2 ; ex:q 1, 2 ."]
        pairs modifier =
            "SELECT " <> modifier <> "$this WHERE { $this ex:p ?x . $this ex:q ?y }"
    it "reports a row the join yields four times once" $ do
        kept <- rowsOf (pairs "DISTINCT ") joined
        length kept `shouldBe` 1
    it "reports the duplicates of a join without it" $ do
        kept <- rowsOf (pairs "") joined
        length kept `shouldBe` 4
    it "removes duplicates of the projected variables only" $ do
        seen <-
            messagesOf
                "x {?x}"
                "SELECT DISTINCT $this ?x WHERE { $this ex:p ?x . $this ex:q ?y }"
                joined
        seen `shouldBe` ["x 1", "x 2"]
    it "keeps the same row of different focus nodes" $ do
        kept <-
            rowsOf
                (pairs "DISTINCT ")
                ["ex:a ex:p 1 ; ex:q 1, 2 .", "ex:b ex:p 1 ; ex:q 1, 2 ."]
        sort (map resultFocus kept) `shouldBe` [ex "a", ex "b"]
    it "tells terms apart by identity, not by value" $ do
        kept <-
            rowsOf
                "SELECT DISTINCT $this ?x WHERE { $this ex:p ?x }"
                ["ex:a ex:p 1, \"01\"^^xsd:integer ."]
        length kept `shouldBe` 2
    it "applies inside a subquery" $ do
        kept <-
            rowsOf
                ( "SELECT $this WHERE { { SELECT DISTINCT $this WHERE "
                    <> "{ $this ex:p ?x . $this ex:q ?y } } }"
                )
                joined
        length kept `shouldBe` 1

arithmeticSpec :: Spec
arithmeticSpec = describe "integer arithmetic in a FILTER" $ do
    let holds expression operands =
            not . null
                <$> rowsOf (operandQuery expression) (operandData operands)
        case' expression operands expected =
            it
                ( Text.unpack expression
                    <> " over "
                    <> Text.unpack (Text.unwords operands)
                )
                $ holds expression operands `shouldReturn` expected
    describe "operators" $ do
        case' "?a + ?b = ?c" ["1", "2", "3"] True
        case' "?a + ?b = ?c" ["1", "2", "4"] False
        case' "?a - ?b = ?c" ["5", "2", "3"] True
        case' "?a - ?b = ?c" ["2", "5", "-3"] True
        case' "?a * ?b = ?c" ["4", "5", "20"] True
        case' "?a * ?b = ?c" ["4", "5", "21"] False
        case' "?a > ?b - ?c" ["1", "2", "3"] True
        case' "?a > ?b - ?c" ["1", "5", "2"] False
        case' "?a + ?b >= ?c * 1" ["1", "2", "3"] True
        case' "?a != ?b * ?c" ["6", "2", "3"] False
    describe "precedence, association and parentheses" $ do
        case' "?a + ?b * ?c = 7" ["1", "2", "3"] True
        case' "?a + ?b * ?c = 9" ["1", "2", "3"] False
        case' "(?a + ?b) * ?c = 9" ["1", "2", "3"] True
        case' "(?a + ?b) * ?c = 7" ["1", "2", "3"] False
        case' "?a - ?b - ?c = -4" ["1", "2", "3"] True
        case' "?a - ?b - ?c = 2" ["1", "2", "3"] False
        case' "?a - ?b + ?c = 2" ["1", "2", "3"] True
        case' "?a - (?b - ?c) = 2" ["1", "2", "3"] True
        case' "?a > (?b - ?c)" ["1", "2", "3"] True
        case' "((?a + ?b)) * (?c) = 9" ["1", "2", "3"] True
        case' "?a * 2 + 1 = ?c" ["1", "2", "3"] True
        case' "?a > -5" ["1", "2", "3"] True
    describe "numbers" $ do
        case' "?a + ?b = ?c" ["\"1\"^^xsd:int", "\"2\"^^xsd:short", "3"] True
        case' "?a + ?b = ?c" ["\"+1\"^^xsd:integer", "\"002\"^^xsd:integer", "3"] True
        case'
            "?a * ?b = 9999999999800000000001"
            ["99999999999", "99999999999", "0"]
            True
    describe "a signed literal after an operand is an addition" $ do
        -- AdditiveExpression: a '+' or '-' that starts a number is the
        -- number added, so "?a -1" is "?a + (-1)"
        case' "?a -1 = ?c" ["3", "0", "2"] True
        case' "?a -1 = ?c" ["3", "0", "4"] False
        case' "?a +2 = ?c" ["3", "0", "5"] True
        case' "?a +2 = ?c" ["3", "0", "1"] False
        case' "?a -2 * ?b = ?c" ["1", "2", "-3"] True
        case' "?a -2 * ?b = ?c" ["1", "2", "-2"] False
        case' "?a -1 -1 = ?c" ["3", "0", "1"] True
    describe "brackets nest wherever an operand may stand" $ do
        case' "((?a - ?b)) > ?c" ["3", "1", "1"] True
        case' "((?a - ?b)) > ?c" ["3", "1", "2"] False
        case' "?a * ((?b + ?c)) = 9" ["3", "1", "2"] True
        case' "((?a > ?b))" ["3", "1", "0"] True
        case' "((?a > ?b))" ["1", "3", "0"] False
        case' "(((?a - ?b)) > ?c)" ["3", "1", "1"] True
    describe "a type error makes the filter false" $ do
        case' "?a + ?b = ?c" ["\"x\"", "2", "3"] False
        case' "?a + ?b != ?c" ["\"x\"", "2", "3"] False
        case' "?a + ?b = ?c" ["true", "2", "3"] False
        case' "?a + ?b = ?c" ["ex:x", "2", "3"] False
        case' "?a + ?b = ?c" ["\"1\"@en", "2", "3"] False
        case' "?a + ?d = 1" ["1", "2", "3"] False
    describe "a value space this subset does not implement refuses" $ do
        forM_
            [ ("a decimal operand", "?a + ?b = ?c", ["1.5", "2", "3"], "decimal")
            , ("a double operand", "?a + ?b = ?c", ["\"1\"^^xsd:double", "2", "3"], "double")
            , ("a float operand", "?a + ?b = ?c", ["\"1\"^^xsd:float", "2", "3"], "float")
            , ("a decimal constant", "?a + 1.5 = ?c", ["1", "2", "3"], "decimal")
            ]
            $ \(what, expression, operands, datatype) ->
                it ("refuses " <> what) $ do
                    reason <-
                        refusalOfRun
                            (operandQuery expression)
                            (operandData operands)
                    reason `shouldSatisfy` unsupportedNaming ["arithmetic", datatype]

subquerySpec :: Spec
subquerySpec = describe "subquery" $ do
    let threeValues = ["ex:a ex:p 1, 2, 3 ."]
    it "joins on the variables it projects" $ do
        seen <-
            messagesOf
                "x {?x}"
                ( "SELECT $this ?x WHERE { $this ex:p ?x . "
                    <> "{ SELECT $this ?x WHERE { $this ex:p ?x . FILTER (?x > 1) } } }"
                )
                threeValues
        seen `shouldBe` ["x 2", "x 3"]
    it "is evaluated with only $this bound" $ do
        -- ?x inside the subquery is not the ?x outside: it is not projected
        seen <-
            messagesOf
                "x {?x}"
                ( "SELECT $this ?x WHERE { $this ex:p ?x . "
                    <> "{ SELECT $this WHERE { $this ex:p ?x . FILTER (?x > 2) } } }"
                )
                threeValues
        seen `shouldBe` ["x 1", "x 2", "x 3"]
    it "stands alone in the group" $ do
        seen <-
            messagesOf
                "x {?x}"
                "SELECT $this ?x WHERE { { SELECT $this ?x WHERE { $this ex:p ?x } } }"
                threeValues
        seen `shouldBe` ["x 1", "x 2", "x 3"]
    it "is the whole of the WHERE group without further braces" $ do
        seen <-
            messagesOf
                "x {?x}"
                "SELECT $this ?x WHERE { SELECT $this ?x WHERE { $this ex:p ?x } }"
                threeValues
        seen `shouldBe` ["x 1", "x 2", "x 3"]
    it "joins two subqueries on the variable they share" $ do
        seen <-
            messagesOf
                "x {?x}"
                ( "SELECT $this ?x WHERE { "
                    <> "{ SELECT $this ?x WHERE { $this ex:p ?x } } "
                    <> "{ SELECT $this ?x WHERE { $this ex:q ?x } } }"
                )
                ["ex:a ex:p 1, 2 ; ex:q 2, 3 ."]
        seen `shouldBe` ["x 2"]
    it "is filtered by the group that holds it" $ do
        seen <-
            messagesOf
                "x {?x}"
                ( "SELECT $this ?x WHERE { { SELECT $this ?x WHERE { $this ex:p ?x } } "
                    <> "FILTER (?x < 3) }"
                )
                threeValues
        seen `shouldBe` ["x 1", "x 2"]
    it "may hold a subquery" $ do
        seen <-
            messagesOf
                "x {?x}"
                ( "SELECT $this ?x WHERE { { SELECT $this ?x WHERE { "
                    <> "{ SELECT $this ?x WHERE { $this ex:p ?x . FILTER (?x > 1) } } } } }"
                )
                threeValues
        seen `shouldBe` ["x 2", "x 3"]
    it "may be followed by a dot, as any element of a group" $ do
        seen <-
            messagesOf
                "x {?x}"
                ( "SELECT $this ?x WHERE { { SELECT $this ?x WHERE { $this ex:p ?x } } . "
                    <> "FILTER (?x = 2) }"
                )
                threeValues
        seen `shouldBe` ["x 2"]
    describe "under NOT EXISTS" $ do
        let select inner =
                "SELECT $this ?x WHERE { $this ex:p ?x . FILTER NOT EXISTS " <> inner <> " }"
            found = ["ex:a ex:p 1, 2 ; ex:q 2 ."]
            missing = ["ex:a ex:p 1, 2 ."]
        it "excludes what it finds" $ do
            let query = select "{ { SELECT $this WHERE { $this ex:q ?y } } }"
            messagesOf "x {?x}" query found >>= (`shouldBe` [])
            messagesOf "x {?x}" query missing >>= (`shouldBe` ["x 1", "x 2"])
        it "is the whole of the NOT EXISTS group without further braces" $ do
            let query = select "{ SELECT $this WHERE { $this ex:q ?y } }"
            messagesOf "x {?x}" query found >>= (`shouldBe` [])
            messagesOf "x {?x}" query missing >>= (`shouldBe` ["x 1", "x 2"])
        it "may project a variable no other part of the query mentions" $ do
            let query =
                    select
                        "{ { SELECT $this ?z WHERE { $this ex:q ?z } } }"
            messagesOf "x {?x}" query found >>= (`shouldBe` [])
    describe "the nesting depth" $ do
        let loaded n =
                void . loadShapes defaultLimits{maxNestingDepth = 8} . (: []) $
                    selectShape
                        "m"
                        ( "SELECT $this WHERE { "
                            <> foldr
                                (\_ inner -> "{ SELECT $this WHERE { " <> inner <> " } }")
                                "$this ex:p ?o ."
                                [1 .. n :: Int]
                            <> " }"
                        )
        it "accepts subqueries nested under the limit" $
            either (expectationFailure . show) pure (loaded 3)
        it "refuses subqueries nested past the limit" $ do
            refusal <- refusalOf (loaded 20)
            refusalReason refusal `shouldBe` LimitExceeded NestingDepth

sumSpec :: Spec
sumSpec = describe "SUM and GROUP BY" $ do
    let grouped values =
            [ "ex:a ex:p ex:o1, ex:o2, ex:o3 ."
            , "ex:o1 ex:k \"a\" ; ex:v " <> head' values <> " ."
            , "ex:o2 ex:k \"a\" ; ex:v " <> values !! 1 <> " ."
            , "ex:o3 ex:k \"b\" ; ex:v " <> values !! 2 <> " ."
            ]
        head' = \case
            x : _ -> x
            [] -> "0"
        perKey =
            "SELECT $this ?k (SUM(?v) AS ?w) WHERE "
                <> "{ $this ex:p ?o . ?o ex:k ?k ; ex:v ?v } GROUP BY $this ?k"
        total =
            "SELECT $this (SUM(?v) AS ?w) WHERE "
                <> "{ $this ex:p ?o . ?o ex:v ?v } GROUP BY $this"
    it "gives one row per group" $ do
        seen <- messagesOf "{?k} {?w}" perKey (grouped ["5", "7", "30"])
        seen `shouldBe` ["a 12", "b 30"]
    it "gives no row when there is no solution" $ do
        kept <- rowsOf perKey ["ex:a ex:p ex:o1 ."]
        kept `shouldBe` []
    it "groups by $this alone" $ do
        seen <- messagesOf "{?w}" total (grouped ["5", "7", "30"])
        seen `shouldBe` ["42"]
    it "sums derived integer types into canonical xsd:integer" $ do
        seen <-
            messagesOf
                "{?w}"
                total
                (grouped ["\"5\"^^xsd:int", "\"+7\"^^xsd:integer", "\"007\"^^xsd:short"])
        seen `shouldBe` ["19"]
    it "writes a negative sum with its sign and zero without one" $ do
        negative <- messagesOf "{?w}" total (grouped ["-5", "2", "0"])
        negative `shouldBe` ["-3"]
        zero <- messagesOf "{?w}" total (grouped ["\"-0\"^^xsd:integer", "0", "0"])
        zero `shouldBe` ["0"]
    it "sums several variables in one projection" $ do
        seen <-
            messagesOf
                "{?w} {?u}"
                ( "SELECT $this (SUM(?v) AS ?w) (SUM(?z) AS ?u) WHERE "
                    <> "{ $this ex:p ?o . ?o ex:v ?v ; ex:z ?z } GROUP BY $this"
                )
                [ "ex:a ex:p ex:o1, ex:o2 ."
                , "ex:o1 ex:v 1 ; ex:z 10 ."
                , "ex:o2 ex:v 2 ; ex:z 20 ."
                ]
        seen `shouldBe` ["3 30"]
    it "sums an expression solution by solution" $ do
        let difference =
                "SELECT $this (SUM(?v - ?z) AS ?w) WHERE "
                    <> "{ $this ex:p ?o . ?o ex:v ?v ; ex:z ?z } GROUP BY $this"
            pairs second =
                [ "ex:a ex:p ex:o1, ex:o2 ."
                , "ex:o1 ex:v 5 ; ex:z 2 ."
                , "ex:o2 ex:v 7 ; ex:z " <> second <> " ."
                ]
        messagesOf "{?w}" difference (pairs "3") >>= (`shouldBe` ["7"])
        messagesOf "{?w}" difference (pairs "12") >>= (`shouldBe` ["-2"])
    it "sums an expression with precedence, brackets and a constant" $ do
        seen <-
            messagesOf
                "{?w}"
                ( "SELECT $this (SUM((?v + ?z) * 2 - 1) AS ?w) WHERE "
                    <> "{ $this ex:p ?o . ?o ex:v ?v ; ex:z ?z } GROUP BY $this"
                )
                ["ex:a ex:p ex:o1, ex:o2 .", "ex:o1 ex:v 1 ; ex:z 2 .", "ex:o2 ex:v 3 ; ex:z 4 ."]
        seen `shouldBe` ["18"]
    it "leaves the sum unbound when one solution of the expression is an error" $ do
        seen <-
            messagesOf
                "total {?w}"
                ( "SELECT $this (SUM(?v - ?z) AS ?w) WHERE "
                    <> "{ $this ex:p ?o . ?o ex:v ?v ; ex:z ?z } GROUP BY $this"
                )
                [ "ex:a ex:p ex:o1, ex:o2 ."
                , "ex:o1 ex:v 5 ; ex:z 2 ."
                , "ex:o2 ex:v 7 ; ex:z \"x\" ."
                ]
        seen `shouldBe` ["total {?w}"]
    it "refuses a sum over a decimal in its expression" $ do
        reason <-
            refusalOfRun
                ( "SELECT $this (SUM(?v + 1.5) AS ?w) WHERE "
                    <> "{ $this ex:p ?o . ?o ex:v ?v } GROUP BY $this"
                )
                ["ex:a ex:p ex:o1 .", "ex:o1 ex:v 5 ."]
        reason `shouldSatisfy` unsupportedNaming ["arithmetic", "decimal"]
    it "leaves the sum unbound over a value that is no number" $ do
        seen <- messagesOf "total {?w}" total (grouped ["5", "\"x\"", "30"])
        seen `shouldBe` ["total {?w}"]
    it "filters on a total in the group that holds the subquery" $ do
        let over limit =
                "SELECT $this ?w WHERE { { "
                    <> total
                    <> " } FILTER (?w > "
                    <> limit
                    <> ") }"
        above <- rowsOf (over "41") (grouped ["5", "7", "30"])
        length above `shouldBe` 1
        below <- rowsOf (over "42") (grouped ["5", "7", "30"])
        below `shouldBe` []
    it "does not match a filter on an unbound total" $ do
        kept <-
            rowsOf
                ( "SELECT $this ?w WHERE { { "
                    <> total
                    <> " } FILTER (?w > 0) }"
                )
                (grouped ["5", "\"x\"", "30"])
        kept `shouldBe` []
    it "groups by variables without any aggregate" $ do
        seen <-
            messagesOf
                "x {?x}"
                "SELECT $this ?x WHERE { $this ex:p ?x . $this ex:q ?y } GROUP BY $this ?x"
                ["ex:a ex:p 1, 2 ; ex:q 1, 2 ."]
        seen `shouldBe` ["x 1", "x 2"]
    describe "a value space this subset does not implement refuses" $
        forM_ ["1.5", "\"1\"^^xsd:double", "\"1\"^^xsd:float"] $ \value ->
            it ("a sum over " <> Text.unpack value) $ do
                reason <-
                    refusalOfRun total (grouped [value, "2", "3"])
                reason `shouldSatisfy` unsupportedNaming ["SUM"]

conservationSpec :: Spec
conservationSpec = describe "value conservation" $ do
    it "fires once for a payer whose total exceeds what it spent minus the fee" $ do
        results <- corpusResults "value-conservation.shacl.ttl" "conservation-fires.ttl"
        map resultMessage results
            `shouldBe` [ "Credential aa of transaction "
                            <> "<https://example.test/rules/conservation/tx#t1> "
                            <> "gets back 191 lovelace after spending 200, fee 10."
                       ]
    it "passes a balanced payer" $ do
        results <- corpusResults "value-conservation.shacl.ttl" "conservation-passes.ttl"
        results `shouldBe` []
    it "reports nothing on the Amaru internal movement" $ do
        results <- corpusResults "value-conservation.shacl.ttl" "internal-movement.ttl"
        results `shouldBe` []
    it "is not what the rule of each pair of an input and an output finds" $ do
        -- every output is under every input of its payer
        let pairRule =
                Text.unlines
                    [ "SELECT $this ?value WHERE {"
                    , "  $this cardano:hasFee ?fee ; cardano:hasInput ?pin ; cardano:hasOutput ?value ."
                    , "  ?pin cardano:resolvedTo ?pspent ."
                    , "  ?pspent cardano:lovelace ?il ; cardano:atAddress ?paddr ."
                    , "  ?paddr cardano:hasPaymentCredential ?pcred ."
                    , "  ?pcred cardano:hasIdentifier ?pid ."
                    , "  ?pid cardano:bytesHex ?ohex ."
                    , "  ?value cardano:lovelace ?ol ; cardano:atAddress ?oaddr ."
                    , "  ?oaddr cardano:hasPaymentCredential ?ocred ."
                    , "  ?ocred cardano:hasIdentifier ?oid ."
                    , "  ?oid cardano:bytesHex ?ohex ."
                    , "  FILTER (?ol > ?il)"
                    , "}"
                    ]
            pairShape =
                shapeFile
                    [ "ex:S sh:targetSubjectsOf <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#hasOutput> ;"
                    , "  sh:sparql [ sh:message \"m\" ; sh:select \"\"\""
                    , "    PREFIX cardano: <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#>"
                    , pairRule
                    , "  \"\"\" ] ."
                    ]
            resultsOver bytes = do
                shapes <- either (fail . show) pure (loadOne pairShape)
                graph <- graphOf bytes
                report <- either (fail . show) pure (validate defaultLimits shapes graph)
                pure (reportResults report)
        original <- BS.readFile (corpus "graphs/conservation-fires.ttl")
        resultsOver original >>= (`shouldBe` [])
        -- control: one output above its input does fire the rule of the pair
        let raised =
                Text.replace
                    "tx:t1-out1 cardano:lovelace 95"
                    "tx:t1-out1 cardano:lovelace 105"
                    (decodeUtf8 original)
        resultsOver (utf8 raised) >>= (`shouldSatisfy` (not . null))

oneResultSpec :: Spec
oneResultSpec = describe "one result per output" $ do
    let paidTwice = ("movement-pays-neither-all.shacl.ttl", "vendor-payment.ttl")
    it "reports each violating output once with DISTINCT" $ do
        results <-
            corpusResults "movement-pays-neither.shacl.ttl" "vendor-payment.ttl"
        results `shouldSatisfy` (not . null)
        let outputs = sort (map resultValue results)
        outputs `shouldBe` sort (nubSorted outputs)
    it "reports each of them twice without DISTINCT" $ do
        results <- uncurry corpusResults paidTwice
        distinct <-
            corpusResults "movement-pays-neither.shacl.ttl" "vendor-payment.ttl"
        sort (map resultValue results)
            `shouldBe` sort (concatMap (replicate 2 . resultValue) distinct)
    it "reports nothing on the internal movement" $ do
        results <-
            corpusResults "movement-pays-neither.shacl.ttl" "internal-movement.ttl"
        results `shouldBe` []
  where
    nubSorted = \case
        x : y : rest | x == y -> nubSorted (y : rest)
        x : rest -> x : nubSorted rest
        [] -> []

-- | A query parsed for the work it does.
parsed :: Text -> IO Query
parsed text =
    either (fail . show) pure $
        parseQuery defaultLimits (Map.singleton "ex" "http://example.org/") text

focusOnA :: Map Var Term
focusOnA = Map.singleton "this" (ex "a")

budget :: Int
budget = 10000000

-- | The steps a query takes over a graph, with room for any solutions.
costOf :: Graph -> Text -> IO Int
costOf graph select = do
    query <- parsed select
    case solutions graph query focusOnA 100000 budget of
        Right (_, left) -> pure (budget - left)
        Left reason -> fail (show reason)

-- | What the query keeps, in the room and the steps given.
runWith :: Graph -> Text -> Int -> Int -> IO (Either Reason Int)
runWith graph select room steps = do
    query <- parsed select
    pure (length . fst <$> solutions graph query focusOnA room steps)

graphFrom :: [Text] -> IO Graph
graphFrom = graphOf . exampleData

numbers :: Int -> Text
numbers n = Text.intercalate ", " (map (Text.pack . show) [1 .. n])

workSpec :: Spec
workSpec = describe "bounded work" $ do
    let product30 = ["ex:a ex:p " <> numbers 30 <> " ; ex:q " <> numbers 30 <> " ."]
        pairs modifier =
            "SELECT " <> modifier <> "$this WHERE { $this ex:p ?x . $this ex:q ?y }"
    it "spends steps removing duplicates" $ do
        graph <- graphFrom product30
        plain <- costOf graph (pairs "")
        distinct <- costOf graph (pairs "DISTINCT ")
        distinct `shouldSatisfy` (> plain)
        runWith graph (pairs "") 100000 plain `shouldReturn` Right 900
        runWith graph (pairs "DISTINCT ") 100000 plain
            `shouldReturn` Left (LimitExceeded EvaluationSteps)
    it "spends steps grouping" $ do
        graph <-
            graphFrom $
                ["ex:a ex:p " <> Text.intercalate ", " ["ex:x" <> n | n <- numberNames 30] <> " ."]
                    <> ["ex:x" <> n <> " ex:w " <> numbers 10 <> " ." | n <- numberNames 30]
        let patterns = "$this ex:p ?x . ?x ex:w ?w"
        plain <- costOf graph ("SELECT $this ?x ?w WHERE { " <> patterns <> " }")
        grouped <-
            costOf
                graph
                ( "SELECT $this ?x (SUM(?w) AS ?t) WHERE { "
                    <> patterns
                    <> " } GROUP BY $this ?x"
                )
        grouped `shouldSatisfy` (> plain)
        runWith
            graph
            ( "SELECT $this ?x (SUM(?w) AS ?t) WHERE { "
                <> patterns
                <> " } GROUP BY $this ?x"
            )
            100000
            plain
            `shouldReturn` Left (LimitExceeded EvaluationSteps)
    it "spends steps on a subquery" $ do
        graph <- graphFrom ["ex:a ex:p " <> numbers 30 <> " ."]
        inline <- costOf graph "SELECT $this ?x WHERE { $this ex:p ?x }"
        sub <-
            costOf
                graph
                "SELECT $this ?x WHERE { { SELECT $this ?x WHERE { $this ex:p ?x } } }"
        sub `shouldSatisfy` (> inline)
    it "refuses work done inside a subquery that passes the steps" $ do
        graph <- graphFrom ["ex:a ex:p " <> numbers 30 <> " ."]
        let select =
                "SELECT $this WHERE { { SELECT $this WHERE { $this ex:p ?x . $this ex:p ?y } } }"
        runWith graph select 100000 40 `shouldReturn` Left (LimitExceeded EvaluationSteps)
    it "counts the rows left after DISTINCT, not the duplicates" $ do
        graph <- graphFrom product30
        runWith graph (pairs "DISTINCT ") 1 budget `shouldReturn` Right 1
        runWith graph (pairs "") 1 budget `shouldReturn` Left (LimitExceeded Results)
        runWith graph "SELECT DISTINCT $this ?x WHERE { $this ex:p ?x . $this ex:q ?y }" 29 budget
            `shouldReturn` Left (LimitExceeded Results)
    it "refuses the rows of a subquery that pass the room, though a filter drops them" $ do
        graph <- graphFrom ["ex:a ex:p " <> numbers 5 <> " ."]
        runWith
            graph
            "SELECT $this WHERE { $this ex:p ?x . FILTER (?x = 1) }"
            3
            budget
            `shouldReturn` Right 1
        runWith
            graph
            ( "SELECT $this WHERE { { SELECT $this ?x WHERE { $this ex:p ?x } } "
                <> "FILTER (?x = 1) }"
            )
            3
            budget
            `shouldReturn` Left (LimitExceeded Results)
    it "counts the rows of a grouped DISTINCT after projection and duplicate removal" $ do
        graph <- graphFrom ["ex:a ex:p 1, 2 ."]
        let select modifier =
                "SELECT " <> modifier <> "$this WHERE { $this ex:p ?x } GROUP BY $this ?x"
        runWith graph (select "DISTINCT ") 1 budget `shouldReturn` Right 1
        runWith graph (select "") 1 budget
            `shouldReturn` Left (LimitExceeded Results)
    it "bounds each SELECT on its own, whatever the order of the focus nodes" $ do
        let outcome subjects = do
                shapes <-
                    either (fail . show) pure . loadOne $
                        selectShape
                            "m"
                            ( "SELECT $this WHERE { { SELECT $this ?x WHERE "
                                <> "{ $this ex:p ?x } } FILTER (?x = 1) }"
                            )
                graph <- graphFrom subjects
                pure $
                    length . reportResults
                        <$> validate defaultLimits{maxResults = 1} shapes graph
        forM_
            [ ["ex:a ex:p 1 .", "ex:b ex:p 2 ."]
            , ["ex:b ex:p 1 .", "ex:a ex:p 2 ."]
            ]
            (outcome >=> either (expectationFailure . show) (`shouldBe` 1))
    it "keeps the groups that collapse into fewer rows within the room" $ do
        graph <- graphFrom ["ex:a ex:p " <> numbers 10001 <> " ."]
        runWith
            graph
            "SELECT $this WHERE { { SELECT DISTINCT $this WHERE { $this ex:p ?k } GROUP BY $this ?k } }"
            10000
            100000000
            `shouldReturn` Right 1
    it "refuses the groups that pass the room" $ do
        graph <- graphFrom ["ex:a ex:p " <> numbers 5 <> " ."]
        let groups =
                "SELECT $this ?x (SUM(?x) AS ?t) WHERE { $this ex:p ?x } GROUP BY $this ?x"
        runWith graph groups 5 budget `shouldReturn` Right 5
        runWith graph groups 4 budget `shouldReturn` Left (LimitExceeded Results)
  where
    numberNames n = map (Text.pack . show) [1 .. n :: Int]

disjunctionSpec :: Spec
disjunctionSpec = describe "or-in-filter" $ do
    let holds expression operands =
            not . null
                <$> rowsOf (operandQuery expression) (operandData operands)
        case' expression operands expected =
            it
                ( Text.unpack expression
                    <> " over "
                    <> Text.unpack (Text.unwords operands)
                )
                $ holds expression operands `shouldReturn` expected
        illFormed = "\"x\"^^xsd:integer"
    describe "holds when either operand does" $ do
        case' "?a = 1 || ?b = 2" ["1", "9", "0"] True
        case' "?a = 1 || ?b = 2" ["9", "2", "0"] True
        case' "?a = 1 || ?b = 2" ["1", "2", "0"] True
        case' "?a = 1 || ?b = 2" ["9", "9", "0"] False
    describe "an operand that is an error is false unless the other is true" $ do
        case' "?a = 1 || ?b = 2" [illFormed, "2", "0"] True
        case' "?b = 2 || ?a = 1" [illFormed, "2", "0"] True
        case' "?a = 1 || ?b = 1" [illFormed, "2", "0"] False
        case' "?b = 1 || ?a = 1" [illFormed, "2", "0"] False
        case' "?a = 1 || ?b = 2" [illFormed, illFormed, "0"] False
        case' "?a != 1 || ?b = 2" ["\"s\"", "9", "0"] True
        case' "?d = 1 || ?b = 2" ["1", "2", "3"] True
        case' "?b = 2 || ?d = 1" ["1", "2", "3"] True
        case' "?d = 1 || ?b = 9" ["1", "2", "3"] False
        case' "?d = 1 || ?e = 1" ["1", "2", "3"] False
    describe "associates to the left over any number of operands" $ do
        case' "?a = 1 || ?b = 2 || ?c = 3" ["9", "9", "3"] True
        case' "?a = 1 || ?b = 2 || ?c = 3" ["9", "2", "9"] True
        case' "?a = 1 || ?b = 2 || ?c = 3" ["1", "9", "9"] True
        case' "?a = 1 || ?b = 2 || ?c = 3" ["9", "9", "9"] False
        case' "?a = 1 || ?b = 2 || ?c = 3 || ?d = 4" ["9", "9", "9"] False
    describe "binds looser than arithmetic and comparison" $ do
        case' "?a + 1 = 2 || ?b * 2 = 8" ["1", "9", "0"] True
        case' "?a + 1 = 2 || ?b * 2 = 8" ["9", "4", "0"] True
        case' "?a + 1 = 2 || ?b * 2 = 8" ["9", "3", "0"] False
        case' "?a < ?b - 1 || ?b + ?c > 100" ["1", "9", "0"] True
        case' "?a < ?b - 1 || ?b + ?c > 100" ["9", "1", "0"] False
    describe "stands in brackets, alone or nested" $ do
        case' "(?a = 1 || ?b = 2)" ["1", "9", "0"] True
        case' "((?a = 1) || (?b = 2))" ["9", "2", "0"] True
        case' "((?a = 1 || ?b = 2))" ["9", "9", "0"] False
        case' "(?a = 1 || ?b = 2) || ?c = 3" ["9", "9", "3"] True
        case' "?a = 1 || (?b = 2 || ?c = 3)" ["9", "9", "3"] True
    describe "does not hide a value space this subset does not implement" $ do
        -- true or anything is true; false or unknown is unknown
        case' "?a = 1 || ?b < 2" ["1", "1.5", "0"] True
        case' "?b < 2 || ?a = 1" ["1", "1.5", "0"] True
        forM_ ["?a = 1 || ?b < 2", "?b < 2 || ?a = 1"] $ \expression ->
            it (Text.unpack expression <> " over 9 1.5 0 refuses") $ do
                reason <-
                    refusalOfRun
                        (operandQuery expression)
                        (operandData ["9", "1.5", "0"])
                reason `shouldSatisfy` unsupportedNaming ["decimal"]
    it "gives a focus node one result, whichever operand holds" $ do
        kept <-
            rowsOf
                (operandQuery "?a = 1 || ?b = 2")
                (operandData ["1", "2", "0"])
        length kept `shouldBe` 1
    it "filters a NOT EXISTS group beside others" $ do
        kept <-
            rowsOf
                "SELECT $this WHERE { $this ex:p ?a . FILTER NOT EXISTS { $this ex:q ?b . FILTER (?b = 1 || ?b = 2) } }"
                ["ex:n ex:p 1 ; ex:q 2 .", "ex:m ex:p 1 ; ex:q 3 ."]
        map resultFocus kept `shouldBe` [ex "m"]
