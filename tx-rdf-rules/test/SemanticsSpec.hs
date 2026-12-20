module SemanticsSpec (spec) where

import Cardano.Tx.Shacl
import Control.Monad (forM_, void)
import Data.ByteString (ByteString)
import Data.List (sort)
import Data.Text (Text)
import Data.Text qualified as Text
import Helpers
import Test.Hspec

-- | Whether a filter over two terms keeps the solution.
keeps :: Text -> Text -> Text -> IO Bool
keeps left operator right =
    not . null
        <$> resultsOf
            ( exampleShape
                "m"
                "$this"
                ( "$this ex:p ?o ; ex:l ?l ; ex:r ?r . FILTER (?l "
                    <> operator
                    <> " ?r)"
                )
            )
            ( exampleData
                ["ex:a ex:p 0 ; ex:l " <> left <> " ; ex:r " <> right <> " ."]
            )

comparison :: Text -> Text -> Text -> Bool -> Spec
comparison left operator right expected =
    it (Text.unpack (left <> " " <> operator <> " " <> right)) $ do
        got <- keeps left operator right
        got `shouldBe` expected

refusesComparison :: Text -> Text -> Text -> Spec
refusesComparison left operator right =
    it ("refuses " <> Text.unpack (left <> " " <> operator <> " " <> right)) $ do
        shapes <-
            either (fail . show) pure $
                loadOne
                    ( exampleShape
                        "m"
                        "$this"
                        ( "$this ex:p ?o ; ex:l ?l ; ex:r ?r . FILTER (?l "
                            <> operator
                            <> " ?r)"
                        )
                    )
        graph <-
            graphOf
                ( exampleData
                    ["ex:a ex:p 0 ; ex:l " <> left <> " ; ex:r " <> right <> " ."]
                )
        refusal <- refusalOf (validate defaultLimits shapes graph)
        refusalReason refusal `shouldSatisfy` \case
            Unsupported name -> "comparison" `Text.isInfixOf` name
            _ -> False

valuesOf :: [Result] -> [(Term, Maybe Term)]
valuesOf results = sort [(resultFocus r, resultValue r) | r <- results]

spec :: Spec
spec = describe "subset semantics" $ do
    targetClassSpec
    describe "term identity and datatypes" $ do
        it "matches patterns by term, not by value" $ do
            let shape = exampleShape "m" "$this" "$this ex:p 1 ."
            padded <-
                resultsOf shape (exampleData ["ex:a ex:p \"01\"^^xsd:integer ."])
            padded `shouldBe` []
            exact <- resultsOf shape (exampleData ["ex:a ex:p 1 ."])
            map resultFocus exact `shouldBe` [ex "a"]
        it "treats a plain string as xsd:string" $ do
            results <-
                resultsOf
                    (exampleShape "m" "$this" "$this ex:p \"x\" .")
                    (exampleData ["ex:a ex:p \"x\"^^xsd:string ."])
            map resultFocus results `shouldBe` [ex "a"]

    describe "FILTER = and !=" $ do
        comparison "1" "=" "\"01\"^^xsd:integer" True
        comparison "1" "!=" "\"01\"^^xsd:integer" False
        comparison "\"5\"^^xsd:long" "=" "5" True
        comparison "true" "=" "\"1\"^^xsd:boolean" True
        comparison "\"a\"" "=" "\"a\"^^xsd:string" True
        comparison "\"a\"@en" "!=" "\"a\"@fr" True
        comparison "\"a\"@en" "!=" "\"a\"" True
        comparison "\"a\"@en" "=" "\"a\"@EN" True
        comparison "1" "!=" "\"1\"" True
        comparison "1" "=" "\"1\"" False
        comparison "true" "!=" "1" True
        comparison "ex:x" "!=" "ex:y" True
        comparison "ex:x" "=" "ex:x" True
        comparison "ex:x" "!=" "\"x\"" True
        comparison "\"a\"^^ex:t" "=" "\"a\"^^ex:t" True

    describe "FILTER ordering over xsd:integer" $ do
        comparison "1" "<" "2" True
        comparison "2" "<" "2" False
        comparison "2" "<=" "2" True
        comparison "3" ">" "2" True
        comparison "2" ">=" "3" False
        comparison "100000000000000000000" ">" "99999999999999999999" True
        comparison "-1" "<" "\"+0\"^^xsd:nonNegativeInteger" True

    describe "an erroring filter is false" $ do
        comparison "\"a\"^^ex:t" "=" "\"b\"^^ex:t" False
        comparison "\"a\"^^ex:t" "!=" "\"b\"^^ex:t" False
        comparison "\"x\"^^xsd:integer" "!=" "1" False
        comparison "\"-1\"^^xsd:nonNegativeInteger" "!=" "1" False
        comparison "ex:x" "<" "1" False
        comparison "1" "<" "\"2\"" False
        it "for a variable no pattern binds" $ do
            results <-
                resultsOf
                    (exampleShape "m" "$this" "$this ex:p ?o . FILTER (?z != 1)")
                    (exampleData ["ex:a ex:p 1 ."])
            results `shouldBe` []

    describe "comparisons outside the subset refuse the validation" $ do
        refusesComparison "1.0" "=" "1"
        refusesComparison "\"2020-01-01\"^^xsd:date" "!=" "\"2021-01-01\"^^xsd:date"
        refusesComparison "\"a\"" "<" "\"b\""
        refusesComparison "false" "<" "true"
        refusesComparison "1.5" ">" "1"

    describe "solutions" $ do
        it "keeps duplicate solutions, one result each" $ do
            results <-
                resultsOf
                    (exampleShape "m" "$this" "$this ex:p ?o .")
                    (exampleData ["ex:a ex:p ex:x , ex:y ."])
            valuesOf results
                `shouldBe` [ (ex "a", Just (ex "a"))
                           , (ex "a", Just (ex "a"))
                           ]
        it "takes sh:value from ?value when it is projected and bound" $ do
            results <-
                resultsOf
                    (exampleShape "m" "$this ?value" "$this ex:p ?value .")
                    (exampleData ["ex:a ex:p ex:x , ex:y ."])
            valuesOf results
                `shouldBe` [(ex "a", Just (ex "x")), (ex "a", Just (ex "y"))]
        it "takes the focus node when ?value is projected but unbound" $ do
            results <-
                resultsOf
                    (exampleShape "m" "$this ?value" "$this ex:p ?o .")
                    (exampleData ["ex:a ex:p ex:x ."])
            valuesOf results `shouldBe` [(ex "a", Just (ex "a"))]
        it "visits each focus node once across targets" $ do
            let shape =
                    shapeFile
                        [ "ex:S a sh:NodeShape ;"
                        , "  sh:targetSubjectsOf ex:p , ex:q ;"
                        , "  sh:sparql [ sh:message \"m\" ;"
                        , "    sh:select \"SELECT $this WHERE { }\" ] ."
                        ]
            results <- resultsOf shape (exampleData ["ex:a ex:p 1 ; ex:q 2 ."])
            map resultFocus results `shouldBe` [ex "a"]
        it "reports each constraint of a shape" $ do
            let constraint m =
                    "[ sh:message \""
                        <> m
                        <> "\" ; sh:select \"SELECT $this WHERE { }\" ]"
                shape =
                    shapeFile
                        [ "ex:S sh:targetSubjectsOf ex:p ;"
                        , "  sh:sparql " <> constraint "one" <> " , " <> constraint "two" <> " ."
                        ]
            results <- resultsOf shape (exampleData ["ex:a ex:p 1 ."])
            sort (map resultMessage results) `shouldBe` ["one", "two"]
        it "evaluates NOT EXISTS with the outer bindings, nested" $ do
            let shape =
                    exampleShape
                        "m"
                        "$this ?value"
                        "$this ex:p ?value . FILTER NOT EXISTS { ?v ex:vouches ?value . FILTER (?v != $this) FILTER NOT EXISTS { ?v ex:revoked true } }"
            results <-
                resultsOf
                    shape
                    ( exampleData
                        [ "ex:a ex:p ex:dave , ex:erin , ex:carol ."
                        , "ex:v1 ex:vouches ex:dave ."
                        , "ex:v2 ex:vouches ex:erin ; ex:revoked true ."
                        , "ex:a ex:vouches ex:carol ."
                        ]
                    )
            sort (map resultValue results)
                `shouldBe` [Just (ex "carol"), Just (ex "erin")]

    describe "messages" $ do
        it "substitutes {?var} and {$this}; unbound placeholders stay" $ do
            results <-
                resultsOf
                    ( exampleShape
                        "{?this} {$this} {?value} {?n} {?o} {?gone} { ?n }"
                        "$this ?value ?n"
                        "$this ex:p ?value ; ex:n ?n ; ex:q ?o ."
                    )
                    (exampleData ["ex:a ex:p ex:x ; ex:n \"01\"^^xsd:integer ; ex:q 1 ."])
            map resultMessage results
                `shouldBe` [ "<http://example.org/a> <http://example.org/a> <http://example.org/x> 01 {?o} {?gone} { ?n }"
                           ]
        it "writes a blank node as its label" $ do
            results <-
                resultsOf
                    (exampleShape "{?this}" "$this" "$this ex:p ?o .")
                    (exampleData ["_:node ex:p 1 ."])
            map resultMessage results `shouldBe` ["_:node"]
            map resultFocus results `shouldBe` [Blank "node"]

    describe "prefix resolution" $ do
        let declared prefix query =
                shapeFile
                    [ "ex:D sh:declare [ sh:prefix \"" <> prefix <> "\" ;"
                    , "  sh:namespace \"http://example.org/\"^^xsd:anyURI ] ."
                    , "ex:S sh:targetSubjectsOf ex:p ;"
                    , "  sh:sparql [ sh:message \"m\" ; sh:prefixes ex:D ;"
                    , "    sh:select \"" <> query <> "\" ] ."
                    ]
            graph = exampleData ["ex:a ex:p 1 ."]
        it "uses sh:prefixes declarations" $ do
            results <-
                resultsOf
                    (declared "d" "SELECT $this WHERE { $this d:p 1 . }")
                    graph
            length results `shouldBe` 1
        it "reads variables that start with an underscore or a digit" $ do
            results <-
                resultsOf
                    ( exampleShape
                        "{?_v} {?1}"
                        "$this ?_v ?1"
                        "$this ex:p ?_v . $this ex:p ?1 ."
                    )
                    (exampleData ["ex:a ex:p 7 ."])
            map resultMessage results `shouldBe` ["7 7"]
        it "lets an inline PREFIX override a declaration" $ do
            results <-
                resultsOf
                    ( declared
                        "d"
                        "PREFIX d: <http://other.example/> SELECT $this WHERE { $this d:p 1 . }"
                    )
                    graph
            results `shouldBe` []
        forM_
            [ ("an undeclared prefix", "SELECT $this WHERE { $this un:p 1 . }")
            , ("a prefix of the Turtle document", "SELECT $this WHERE { $this ex:p 1 . }")
            ]
            $ \(what, query) ->
                it ("refuses " <> what) $ do
                    refusal <- refusalOf (void $ loadOne (declared "d" query))
                    refusalReason refusal `shouldSatisfy` \case
                        Invalid why -> "prefix" `Text.isInfixOf` why
                        _ -> False

    it "keeps shape-file and data blank nodes apart" $ do
        let shape =
                shapeFile
                    [ "ex:S sh:targetSubjectsOf ex:p ; sh:sparql _:x ."
                    , "_:x sh:message \"m\" ; sh:select \"SELECT $this WHERE { }\" ."
                    ]
        results <- resultsOf shape (exampleData ["_:x ex:p 1 ."])
        map resultFocus results `shouldBe` [Blank "x"]
        map resultConstraint results `shouldSatisfy` notElem (Blank "x")

    describe "severity" $ do
        let shape shapeLevel constraintLevel =
                shapeFile
                    [ "ex:S sh:targetSubjectsOf ex:p ;"
                    , shapeLevel
                    , "  sh:sparql [ sh:message \"m\" ; " <> constraintLevel
                    , "    sh:select \"SELECT $this WHERE { }\" ] ."
                    ]
            severityOf source =
                map resultSeverity
                    <$> resultsOf source (exampleData ["ex:a ex:p 1 ."])
        forM_
            [ ("defaulted", "", "", Violation)
            , ("violation on the shape", "sh:severity sh:Violation ;", "", Violation)
            , ("warning on the shape", "sh:severity sh:Warning ;", "", Warning)
            , ("info on the shape", "sh:severity sh:Info ;", "", Info)
            , ("agreeing on the constraint", "", "sh:severity sh:Violation ;", Violation)
            ,
                ( "agreeing on both"
                , "sh:severity sh:Warning ;"
                , "sh:severity sh:Warning ;"
                , Warning
                )
            ]
            $ \(name, onShape, onConstraint, expected) ->
                it name $ do
                    got <- severityOf (shape onShape onConstraint)
                    got `shouldBe` [expected]

-- | A shape that reports every focus node, with these target statements.
targeting :: [Text] -> (FilePath, ByteString)
targeting targets =
    shapeFile $
        ["ex:S a sh:NodeShape ;"]
            <> map (\target -> "  " <> target <> " ;") targets
            <> [ "  sh:sparql [ sh:message \"m\" ;"
               , "    sh:select \"SELECT $this WHERE { }\" ] ."
               ]

subClassOf :: Text
subClassOf = "<http://www.w3.org/2000/01/rdf-schema#subClassOf>"

-- | The focus nodes a shape with these targets reports, in report order.
focusOf :: [Text] -> [Text] -> IO [Term]
focusOf targets body =
    map resultFocus <$> resultsOf (targeting targets) (exampleData body)

targetClassSpec :: Spec
targetClassSpec = describe "target-class-targets-instances" $ do
    let thing = "sh:targetClass ex:C"
    it "targets the nodes typed with the class" $
        focusOf
            [thing]
            ["ex:a a ex:C .", "ex:b a ex:D .", "ex:c ex:p 1 ."]
            `shouldReturn` [ex "a"]
    it "targets the instances of a subclass, at any depth" $
        focusOf
            [thing]
            [ "ex:S1 " <> subClassOf <> " ex:S2 ."
            , "ex:S2 " <> subClassOf <> " ex:C ."
            , "ex:x a ex:S1 ."
            , "ex:y a ex:S2 ."
            ]
            `shouldReturn` [ex "x", ex "y"]
    it "does not target the instances of a superclass" $
        focusOf
            [thing]
            [ "ex:C " <> subClassOf <> " ex:Up ."
            , "ex:y a ex:Up ."
            ]
            `shouldReturn` []
    it "does not read a subclass of the class from a node that is only its subject" $
        focusOf
            [thing]
            ["ex:S1 " <> subClassOf <> " ex:C ."]
            `shouldReturn` []
    it "ends on a cycle of subclasses and targets its instances once" $
        focusOf
            [thing]
            [ "ex:C1 " <> subClassOf <> " ex:C2 , ex:C ."
            , "ex:C2 " <> subClassOf <> " ex:C1 ."
            , "ex:z a ex:C1 , ex:C2 , ex:C ."
            ]
            `shouldReturn` [ex "z"]
    it "targets a blank node instance" $
        focusOf [thing] ["_:x a ex:C ."] `shouldReturn` [Blank "x"]
    it "targets the union of its classes" $
        focusOf
            ["sh:targetClass ex:C , ex:D"]
            ["ex:a a ex:C .", "ex:b a ex:D .", "ex:c a ex:E ."]
            `shouldReturn` [ex "a", ex "b"]
    it "combines with sh:targetSubjectsOf, each focus node judged once" $
        focusOf
            [thing, "sh:targetSubjectsOf ex:p"]
            [ "ex:a a ex:C ; ex:p 1 ."
            , "ex:b a ex:C ."
            , "ex:c ex:p 2 ."
            , "ex:d ex:q 3 ."
            ]
            `shouldReturn` [ex "a", ex "b", ex "c"]
    it "judges a node targeted twice once for each constraint" $ do
        let source =
                shapeFile
                    [ "ex:S a sh:NodeShape ; sh:targetClass ex:C ;"
                    , "  sh:targetSubjectsOf ex:p ;"
                    , "  sh:sparql [ sh:message \"one\" ;"
                    , "    sh:select \"SELECT $this WHERE { }\" ] ,"
                    , "  [ sh:message \"two\" ;"
                    , "    sh:select \"SELECT $this WHERE { }\" ] ."
                    ]
        results <- resultsOf source (exampleData ["ex:a a ex:C ; ex:p 1 ."])
        sort (map resultMessage results) `shouldBe` ["one", "two"]
    it "needs no sh:NodeShape type and no other target" $ do
        results <-
            resultsOf
                ( shapeFile
                    [ "ex:S sh:targetClass ex:C ;"
                    , "  sh:sparql [ sh:message \"m\" ;"
                    , "    sh:select \"SELECT $this WHERE { }\" ] ."
                    ]
                )
                (exampleData ["ex:a a ex:C ."])
        map resultFocus results `shouldBe` [ex "a"]
    it "takes an IRI" $ do
        refusal <-
            refusalOf . void . loadOne $
                targeting ["sh:targetClass \"C\""]
        refusalReason refusal
            `shouldBe` Invalid "sh:targetClass takes an IRI"
    it "reports a focus node's values like any other target" $ do
        results <-
            resultsOf
                ( shapeFile
                    [ "ex:S sh:targetClass ex:C ;"
                    , "  sh:sparql [ sh:message \"{?v}\" ;"
                    , "    sh:select \"PREFIX ex: <http://example.org/> SELECT $this ?v WHERE { $this ex:p ?v }\" ] ."
                    ]
                )
                (exampleData ["ex:a a ex:C ; ex:p 5 ."])
        map resultMessage results `shouldBe` ["5"]
