module BoundsSpec (spec) where

import Cardano.Tx.Shacl
import Control.Monad (forM_, void)
import Data.ByteString qualified as BS
import Data.Text (Text)
import Data.Text qualified as Text
import Helpers
import Test.Hspec

exceeds :: (Show a) => Bound -> Either Refusal a -> Expectation
exceeds bound outcome = do
    refusal <- refusalOf outcome
    refusalReason refusal `shouldBe` LimitExceeded bound
    renderRefusal refusal `shouldSatisfy` (boundName bound `Text.isInfixOf`)

simple :: (FilePath, BS.ByteString)
simple = exampleShape "m" "$this" "$this ex:p ?o ."

nestedTurtle :: Int -> Text
nestedTurtle n =
    "ex:a ex:p "
        <> Text.replicate n "[ ex:q "
        <> "1"
        <> Text.replicate n " ]"
        <> " ."

nestedQuery :: Int -> Text
nestedQuery n =
    "$this ex:p ?o . "
        <> Text.replicate n "FILTER NOT EXISTS { $this ex:q ?o . "
        <> Text.replicate n "}"

evaluate :: Limits -> (FilePath, BS.ByteString) -> [Text] -> IO (Either Refusal Report)
evaluate limits source body = do
    shapes <- either (fail . show) pure (loadShapes defaultLimits [source])
    graph <- graphOf (exampleData body)
    pure (validate limits shapes graph)

spec :: Spec
spec = describe "bounds" $ do
    it "has positive, named defaults" $ do
        let Limits bytes depth results steps = defaultLimits
        [bytes, depth, results, steps] `shouldSatisfy` all (> 0)

    describe "input size" $ do
        let small = defaultLimits{maxInputBytes = BS.length (snd simple)}
        it "accepts a document at the limit" $
            either (expectationFailure . show) (const (pure ())) $
                loadShapes small [simple]
        it "refuses shape sources larger than the limit" $
            exceeds InputBytes (void $ loadShapes small{maxInputBytes = maxInputBytes small - 1} [simple])
        it "counts all shape sources together" $
            exceeds
                InputBytes
                (void $ loadShapes small [simple, ("more.ttl", "#\n")])
        it "refuses a data graph larger than the limit" $
            exceeds
                InputBytes
                ( graphTriples
                    <$> readTurtleGraph
                        defaultLimits{maxInputBytes = 5}
                        "data.ttl"
                        "#12345"
                )
        it "refuses a directory larger than the limit" $ do
            loaded <-
                loadShapesDirectory
                    defaultLimits{maxInputBytes = 10}
                    "test/corpus/shapes"
            exceeds InputBytes (void loaded)

        it "reads a directory under the largest limit there is" $ do
            loaded <-
                loadShapesDirectory
                    defaultLimits{maxInputBytes = maxBound}
                    "test/corpus/shapes"
            either (expectationFailure . show) (const (pure ())) loaded

    describe "nesting depth" $ do
        let limits = defaultLimits{maxNestingDepth = 8}
            turtle n =
                graphTriples
                    <$> readTurtleGraph
                        limits
                        "data.ttl"
                        (exampleData [nestedTurtle n])
        it "accepts Turtle nested to the limit" $
            either (expectationFailure . show) (const (pure ())) (turtle 8)
        it "refuses Turtle nested past the limit" $
            exceeds NestingDepth (turtle 9)
        it "refuses very deep Turtle under the default limit" $
            exceeds
                NestingDepth
                ( graphTriples
                    <$> readTurtleGraph
                        defaultLimits
                        "data.ttl"
                        (exampleData [nestedTurtle 100000])
                )
        it "accepts query groups nested to the limit" $
            either (expectationFailure . show) (const (pure ())) $
                void $
                    loadShapes limits [exampleShape "m" "$this" (nestedQuery 7)]
        it "refuses query groups nested past the limit" $
            exceeds NestingDepth $
                void $
                    loadShapes limits [exampleShape "m" "$this" (nestedQuery 8)]

    describe "result count" $ do
        let body = ["ex:a ex:p 1 , 2 ."]
        it "accepts as many results as the limit" $ do
            outcome <- evaluate defaultLimits{maxResults = 2} simple body
            fmap (length . reportResults) outcome `shouldBe` Right 2
        it "refuses one result more, never truncating" $ do
            outcome <- evaluate defaultLimits{maxResults = 1} simple body
            exceeds Results outcome
        it "counts results across focus nodes" $ do
            outcome <-
                evaluate
                    defaultLimits{maxResults = 1}
                    simple
                    ["ex:a ex:p 1 . ex:b ex:p 2 ."]
            exceeds Results outcome

    describe "evaluation work" $ do
        let product3 =
                exampleShape
                    "m"
                    "$this"
                    "?a ex:p ?x . ?b ex:p ?y . ?c ex:p ?z . FILTER (?x != ?x)"
            body = ["ex:a ex:p 1,2,3,4,5,6,7,8,9,10 ."]
        it "refuses a join that does more work than the limit" $ do
            outcome <- evaluate defaultLimits{maxEvaluationSteps = 100} product3 body
            exceeds EvaluationSteps outcome
        it "finishes the same join under a larger limit" $ do
            outcome <- evaluate defaultLimits product3 body
            fmap reportResults outcome `shouldBe` Right []

        -- each case costs exactly the steps given, nearly all of them of
        -- the kind it names, so leaving that kind uncharged lets the
        -- refused run pass
        it "charges a lookup that finds nothing" $
            -- 1 target and 40 statements, 40 turns, 40 empty lookups
            costs
                121
                (shaped ["ex:p"] ["$this ex:absent ?v ."])
                (subjects 40)
                0
        it "charges each focus node's turn at each constraint" $
            -- 1 target and 1 statement, 40 turns
            costs
                42
                (shaped ["ex:p"] (replicate 40 ""))
                ["ex:a ex:p 1 ."]
                40
        it "charges each target looked up for focus nodes" $
            -- 40 targets that match nothing
            costs
                40
                (shaped ["ex:t" <> number n | n <- [1 .. 40 :: Int]] [""])
                ["ex:a ex:p 1 ."]
                0
        it "charges each statement a target matches" $
            -- 1 target, 40 statements of one subject, 1 turn
            costs
                42
                (shaped ["ex:p"] [""])
                ["ex:a ex:p " <> objects 40 <> " ."]
                1
        it "charges each statement a lookup yields" $
            -- 1 target and 1 statement, 1 turn, 1 lookup, 40 statements
            costs
                44
                (shaped ["ex:p"] ["$this ex:q ?o ."])
                ["ex:a ex:p 1 ; ex:q " <> objects 40 <> " ."]
                40
        it "charges each filter" $
            -- 1 target and 1 statement, 1 turn, 40 filters that hold
            costs
                43
                (shaped ["ex:p"] [Text.replicate 40 "FILTER ($this = $this) "])
                ["ex:a ex:p 1 ."]
                1
        it "charges an empty lookup each time it is repeated" $
            -- 1 target and 1 statement, 1 turn, then 20 filters that
            -- each hold after one empty lookup
            costs
                43
                ( shaped
                    ["ex:p"]
                    [Text.replicate 20 "FILTER NOT EXISTS { $this ex:absent ?x } "]
                )
                ["ex:a ex:p 1 ."]
                1
        it "charges each class looked up, and each instance of it" $
            -- 1 class, 40 instances, 1 look-up for subclasses; 40 turns
            costs
                82
                (classShaped "ex:C")
                ["ex:n" <> number i <> " a ex:C ." | i <- [1 .. 40 :: Int]]
                40
        it "charges each subclass a class target looks through, and each statement naming one" $
            -- 41 classes looked up twice, 40 subclass statements; no instance
            costs
                122
                (classShaped "ex:C")
                [ "ex:D" <> number i <> " <http://www.w3.org/2000/01/rdf-schema#subClassOf> ex:C ."
                | i <- [1 .. 40 :: Int]
                ]
                0
        it "charges each operand of ||" $
            costs
                8
                (shaped ["ex:p"] ["$this ex:p ?o . FILTER (?o = 1 || ?o = 2)"])
                ["ex:a ex:p 1 ."]
                1
        it "charges each subclass a class target looks through" $ do
            let classShape =
                    shapeFile
                        [ "ex:S a sh:NodeShape ; sh:targetClass ex:C0 ;"
                        , "  sh:sparql [ sh:message \"m\" ; sh:select \"SELECT $this WHERE { }\" ] ."
                        ]
                chain =
                    [ "ex:C" <> number (i + 1) <> " <http://www.w3.org/2000/01/rdf-schema#subClassOf> ex:C" <> number i <> " ."
                    | i <- [0 .. 39 :: Int]
                    ]
                        <> ["ex:x a ex:C40 ."]
            few <-
                evaluate
                    defaultLimits{maxEvaluationSteps = 20}
                    classShape
                    chain
            exceeds EvaluationSteps few
            enough <- evaluate defaultLimits classShape chain
            fmap (map resultFocus . reportResults) enough
                `shouldBe` Right [ex "x"]
        -- 5 steps around the filter, then one for each filter and each operand
        forM_
            [ ("a chain on the left", "?v < 2 || 1 = 0 || 1 = 1")
            , ("a disjunction on the right", "?v < 2 || (1 = 0 || 1 = 1)")
            , ("an operand outside the subset after a true one", "1 = 1 || (?v < 2 || 1 = 0)")
            ]
            $ \(what, expression) ->
                it ("charges every operand of a nested ||: " <> what) $
                    costs
                        10
                        (shaped ["ex:p"] ["$this ex:p ?v . FILTER (" <> expression <> ")"])
                        ["ex:a ex:p 1.5 ."]
                        1
        it "charges work done inside NOT EXISTS" $
            -- 7 steps around it, then 20 statements and 20 filters inside
            costs
                47
                ( shaped
                    ["ex:p"]
                    ["$this ex:p ?o . FILTER NOT EXISTS { $this ex:q ?z . FILTER ($this != $this) }"]
                )
                ["ex:a ex:p 1 ; ex:q " <> objects 20 <> " ."]
                1
  where
    costs steps source body results = do
        below <-
            evaluate
                defaultLimits{maxEvaluationSteps = steps - 1}
                source
                body
        exceeds EvaluationSteps below
        within <-
            evaluate defaultLimits{maxEvaluationSteps = steps} source body
        fmap (length . reportResults) within `shouldBe` Right results

    classShaped target =
        shapeFile
            [ "ex:S a sh:NodeShape ; sh:targetClass " <> target <> " ;"
            , "  sh:sparql [ sh:message \"m\" ; sh:select \"SELECT $this WHERE { }\" ] ."
            ]

    shaped targets groups =
        shapeFile $
            [ "ex:S sh:targetSubjectsOf "
                <> Text.intercalate ", " targets
                <> " ;"
            ]
                <> [ "  sh:sparql [ sh:message \"m\" ; sh:select \"PREFIX ex: <http://example.org/> SELECT $this WHERE { "
                    <> pattern'
                    <> " }\" ] ;"
                   | pattern' <- groups
                   ]
                <> ["  a sh:NodeShape ."]

    number = Text.pack . show
    objects n = Text.intercalate ", " [number i | i <- [1 .. n :: Int]]
    subjects n = ["ex:n" <> number i <> " ex:p 1 ." | i <- [1 .. n :: Int]]
