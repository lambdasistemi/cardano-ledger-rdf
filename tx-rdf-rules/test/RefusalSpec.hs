module RefusalSpec (spec) where

import Cardano.Tx.Shacl
import Control.Monad (forM_, void)
import Data.ByteString qualified as BS
import Data.List (sort)
import Data.Text (Text)
import Data.Text qualified as Text
import Helpers
import System.Directory (createDirectory, listDirectory)
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

-- | The construct each file of @test/corpus/refusals@ must be refused for.
fixtures :: [(FilePath, Text)]
fixtures =
    [ ("optional.shacl.ttl", "OPTIONAL")
    , ("positive-exists.shacl.ttl", "EXISTS")
    , ("property-path.shacl.ttl", "property path")
    , ("sh-property.shacl.ttl", "sh:property")
    , ("sh-target-node.shacl.ttl", "sh:targetNode")
    , ("sh-target-node-beside-class.shacl.ttl", "sh:targetNode")
    , ("sh-target-objects-of.shacl.ttl", "sh:targetObjectsOf")
    , ("union.shacl.ttl", "UNION")
    ]

fixtureDir :: FilePath
fixtureDir = "test/corpus/refusals"

refusedShape :: [Text] -> IO Refusal
refusedShape body = refusalOf (void $ loadOne (shapeFile body))

-- | A shape that is complete apart from what the caller adds.
with :: Text -> Text -> [Text]
with onShape onConstraint =
    [ "ex:S sh:targetSubjectsOf ex:p ; " <> onShape
    , "  sh:sparql [ " <> onConstraint
    , "    sh:message \"m\" ; sh:select \"SELECT $this WHERE { }\" ] ."
    ]

query :: Text -> [Text]
query select =
    [ "ex:S sh:targetSubjectsOf ex:p ; sh:sparql [ sh:message \"m\" ;"
    , "  sh:select \"\"\""
    , "    PREFIX ex: <http://example.org/>"
    , "    " <> select
    , "  \"\"\" ] ."
    ]

group :: Text -> Text
group body = "SELECT $this WHERE { " <> body <> " }"

-- | A grouped SELECT whose one aggregate is the given expression.
aggregate :: Text -> Text
aggregate expression =
    "SELECT $this ("
        <> expression
        <> " AS ?n) WHERE { $this ex:p ?o } GROUP BY $this"

mentions :: Text -> Refusal -> Expectation
mentions name refusal =
    case refusalReason refusal of
        Unsupported got -> got `shouldBe` name
        Invalid why -> why `shouldSatisfy` (name `Text.isInfixOf`)
        other ->
            expectationFailure (show other <> " does not name " <> Text.unpack name)

spec :: Spec
spec = describe "refusals" $ do
    describe "the fixture list" $ do
        it "lists every fixture file" $ do
            names <- listDirectory fixtureDir
            sort names `shouldBe` sort (map fst fixtures)

        forM_ fixtures $ \(name, construct) ->
            it (name <> " names " <> Text.unpack construct <> " and itself") $ do
                let path = fixtureDir </> name
                bytes <- BS.readFile path
                refusal <-
                    refusalOf (void $ loadShapes defaultLimits [(path, bytes)])
                refusalReason refusal `shouldBe` Unsupported construct
                refusalFile refusal `shouldBe` Just path
                refusalLine refusal `shouldSatisfy` (/= Nothing)
                renderRefusal refusal
                    `shouldSatisfy` (construct `Text.isInfixOf`)

    describe "shape sets" $ do
        it "refuses an empty source list" $ do
            refusal <- refusalOf (void $ loadShapes defaultLimits [])
            refusalReason refusal `shouldSatisfy` \case
                Invalid _ -> True
                _ -> False
        it "refuses a directory without *.shacl.ttl files" $
            withSystemTempDirectory "rules" $ \dir -> do
                writeFile (dir </> "shape.ttl") ""
                refusal <-
                    loadShapesDirectory defaultLimits dir >>= refusalOf . (() <$)
                refusalFile refusal `shouldBe` Just dir
        it "refuses a directory that is not there" $
            withSystemTempDirectory "rules" $ \dir -> do
                let gone = dir </> "gone"
                refusal <-
                    loadShapesDirectory defaultLimits gone >>= refusalOf . (() <$)
                refusalFile refusal `shouldBe` Just gone
                refusalReason refusal `shouldSatisfy` \case
                    Unreadable _ -> True
                    _ -> False
        it "refuses a shape file it cannot read" $
            withSystemTempDirectory "rules" $ \dir -> do
                createDirectory (dir </> "x.shacl.ttl")
                refusal <-
                    loadShapesDirectory defaultLimits dir >>= refusalOf . (() <$)
                refusalFile refusal `shouldBe` Just (dir </> "x.shacl.ttl")
        it "loads the files of a directory together, in name order" $
            withSystemTempDirectory "rules" $ \dir -> do
                BS.writeFile
                    (dir </> "b.shacl.ttl")
                    (snd (shapeFile (with "" "")))
                BS.writeFile (dir </> "a.shacl.ttl") "<urn:x:s> <urn:x:p> ."
                refusal <-
                    loadShapesDirectory defaultLimits dir >>= refusalOf . (() <$)
                refusalFile refusal `shouldBe` Just (dir </> "a.shacl.ttl")
        it "refuses a file holding no statement" $ do
            refusal <-
                refusalOf
                    ( void $
                        loadShapes
                            defaultLimits
                            [shapeFile (with "" ""), ("empty.shacl.ttl", "# nothing\n")]
                    )
            refusalFile refusal `shouldBe` Just "empty.shacl.ttl"
        it "refuses malformed Turtle with its line" $ do
            refusal <- refusedShape ["ex:S sh:targetSubjectsOf ."]
            refusalFile refusal `shouldBe` Just "shapes.ttl"
            refusalLine refusal `shouldBe` Just 4
        it "refuses the same shape in two files" $ do
            let source = snd (shapeFile (with "" ""))
            refusal <-
                refusalOf
                    ( void $
                        loadShapes
                            defaultLimits
                            [("a.shacl.ttl", source), ("b.shacl.ttl", source)]
                    )
            refusalFile refusal `shouldBe` Just "b.shacl.ttl"

    describe "shape constructs, by name"
        $ forM_
            [ ("a shape without a target", ["ex:S a sh:NodeShape ; sh:sparql [ sh:message \"m\" ; sh:select \"SELECT $this WHERE { }\" ] ."], "without a target")
            , ("a shape without a constraint", ["ex:S a sh:NodeShape ; sh:targetSubjectsOf ex:p ."], "without a constraint")
            , ("a constraint without a query", ["ex:S sh:targetSubjectsOf ex:p ; sh:sparql [ sh:message \"m\" ] ."], "sh:select")
            , ("a constraint without a message", ["ex:S sh:targetSubjectsOf ex:p ; sh:sparql [ sh:select \"SELECT $this WHERE { }\" ] ."], "sh:message")
            , ("two messages", with "" "sh:message \"other\" ;", "sh:message")
            , ("a language-tagged message", ["ex:S sh:targetSubjectsOf ex:p ; sh:sparql [ sh:message \"m\"@en ; sh:select \"SELECT $this WHERE { }\" ] ."], "sh:message")
            , ("a message on the shape", with "sh:message \"m\" ;" "", "sh:message")
            , ("a deactivated shape", with "sh:deactivated true ;" "", "sh:deactivated")
            , ("sh:targetNode", with "sh:targetNode ex:x ;" "", "sh:targetNode")
            , ("sh:node", with "sh:node ex:Other ;" "", "sh:node")
            , ("an implicit class target", with "a <http://www.w3.org/2000/01/rdf-schema#Class> ;" "", "rdf:type")
            , ("another predicate on a shape", with "ex:note \"n\" ;" "", "http://example.org/note")
            , ("sh:ask", with "" "sh:ask \"ASK { }\" ;", "sh:ask")
            , ("a custom severity", with "sh:severity ex:Fatal ;" "", "sh:severity")
            , ("a constraint severity that disagrees", with "" "sh:severity sh:Warning ;", "sh:severity on the constraint")
            , ("a constraint severity unlike its shape's", with "sh:severity sh:Info ;" "sh:severity sh:Violation ;", "sh:severity on the constraint")
            , ("an imported prefix set", ["ex:D <http://www.w3.org/2002/07/owl#imports> ex:other ."] <> with "" "sh:prefixes ex:D ;", "owl:imports")
            , ("a statement outside the shapes", with "" "" <> ["ex:a ex:b ex:c ."], "http://example.org/b")
            ]
        $ \(what, body, name) ->
            it ("refuses " <> what) $ do
                refusal <- refusedShape body
                refusalFile refusal `shouldBe` Just "shapes.ttl"
                mentions name refusal

    it "refuses shapes written under another namespace" $ do
        refusal <-
            refusalOf
                ( void $
                    loadShapes
                        defaultLimits
                        [
                            ( "typo.shacl.ttl"
                            , "<urn:x:s> <http://www.w3.org/ns/shacltargetSubjectsOf> <urn:x:p> ."
                            )
                        ]
                )
        refusalFile refusal `shouldBe` Just "typo.shacl.ttl"

    describe "query constructs, by name"
        $ forM_
            [ (group "OPTIONAL { $this ex:p ?o }", "OPTIONAL")
            , (group "{ $this ex:p ?o } UNION { $this ex:q ?o }", "UNION")
            , (group "{ $this ex:p ?o }", "nested group")
            , (group "{ SELECT ?o WHERE { } }", "subquery does not project $this")
            , (group "MINUS { $this ex:p ?o }", "MINUS")
            , (group "BIND (1 AS ?x)", "BIND")
            , (group "VALUES ?x { 1 }", "VALUES")
            , (group "SERVICE <urn:x> { }", "SERVICE")
            , (group "GRAPH ?g { }", "GRAPH")
            , (group "FILTER EXISTS { $this ex:p ?o }", "EXISTS")
            , (group "$this ex:p ?o FILTER regex(?o, \"a\")", "regex")
            , (group "$this ex:p ?o FILTER (bound(?o))", "bound")
            , (group "$this ex:p ?o FILTER (?o = 1 && ?o = 2)", "&&")
            , (group "$this ex:p ?o FILTER (!(?o = 1))", "!")
            , (group "$this ex:p ?o FILTER (?o / 1 = 2)", "division")
            , (group "$this ex:p ?o FILTER (-?o > 0)", "unary arithmetic")
            , (group "$this ex:p ?o FILTER (+?o > 0)", "unary arithmetic")
            , (group "$this ex:p ?o FILTER (?o > -(1))", "unary arithmetic")
            , (group "$this ex:p ?o FILTER (?o + (?o > 1) = 2)", "comparison as an arithmetic operand")
            , (group "$this ex:p ?o FILTER (?o)", "expression without a comparison")
            , (group "$this ex:p ?o FILTER ((?o))", "expression without a comparison")
            , (group "$this ex:p ?o FILTER (?o + 1)", "expression without a comparison")
            , (group "$this ex:p ?o FILTER (?o = 1 || ?o = 2 && ?o = 3)", "&&")
            , (group "$this ex:p ?o FILTER (?o = 1 && ?o = 2 || ?o = 3)", "&&")
            , (group "$this ex:p ?o FILTER (?o = 1 || ?o)", "expression without a comparison")
            , (group "$this ex:p ?o FILTER (?o || ?o = 1)", "expression without a comparison")
            , (group "$this ex:p ?o FILTER ((?o = 1 || ?o = 2) + 1 = 2)", "comparison as an arithmetic operand")
            , (group "$this ex:p ?o FILTER (?o = 1 || STR(?o) = \"a\")", "STR")
            , (group "$this ex:p ?o FILTER (?o NOT IN (1))", "NOT IN")
            , (group "$this ex:p ?o FILTER (ex:f(?o) > 1)", "ex:f")
            , (group "$this ex:p ?o FILTER (<urn:ex:f>(?o) > 1)", "<urn:ex:f>")
            , (group "$this ex:p ?o FILTER <urn:ex:f>(?o)", "<urn:ex:f>")
            , (group "$this ex:p ?o FILTER ex:f(?o)", "ex:f")
            , (group "$this ex:p ?o FILTER (STR(?o) = \"a\")", "STR")
            , (group "$this ex:p ?o FILTER (ex:net-fee(?o) > 1)", "ex:net-fee")
            , (group "$this ex:p ?o FILTER (ex:a.b(?o) > 1)", "ex:a.b")
            , (group "$this ex:p ?o FILTER (ex:a\\\\-b(?o) > 1)", "ex:a-b")
            , (group "$this ex:p ?o FILTER ex:net-fee(?o)", "ex:net-fee")
            , ("SELECT $this WHERE { } GROUP BY $this <urn:ex:f>(?v)", "GROUP BY expression")
            , ("SELECT $this WHERE { } GROUP BY $this ex:net-fee(?v)", "GROUP BY expression")
            , ("SELECT $this WHERE { } GROUP BY $this ex:a.b(?v)", "GROUP BY expression")
            , ("SELECT $this WHERE { } GROUP BY $this ex:a\\\\-b(?v)", "GROUP BY expression")
            , (aggregate "SUM(STR(?o))", "STR")
            , (aggregate "SUM(<urn:ex:f>(?o))", "<urn:ex:f>")
            , (aggregate "SUM(ex:net-fee(?o))", "ex:net-fee")
            , (group "$this ex:p ?v . SELECT $this WHERE { }", "braces")
            , ("SELECT $this WHERE { { SELECT (SUM(?v) AS $this) WHERE { $this ex:p ?v } } }", "$this")
            , ("SELECT $this (SUM(?o) AS $this) WHERE { $this ex:p ?o } GROUP BY $this", "already in scope")
            , ("SELECT $this (SUM(?o) AS ?n) (SUM(?o) AS ?n) WHERE { $this ex:p ?o } GROUP BY $this", "already in scope")
            , ("SELECT $this ?value WHERE { $this ex:p ?value . FILTER NOT EXISTS { { SELECT $this ?value WHERE { FILTER NOT EXISTS { FILTER (?value = 1) } } } } }", "correlated subquery under NOT EXISTS")
            , ("SELECT $this ?value WHERE { $this ex:p ?value . FILTER NOT EXISTS { { SELECT $this ?value WHERE { FILTER NOT EXISTS { $this ex:q ?n . FILTER (?n = ?value) } } } } }", "correlated subquery under NOT EXISTS")
            , ("SELECT $this ?value WHERE { $this ex:p ?value . FILTER NOT EXISTS { { SELECT $this ?value WHERE { FILTER (?value = 1) } } } }", "correlated subquery under NOT EXISTS")
            , ("SELECT $this ?value WHERE { $this ex:p ?value . FILTER NOT EXISTS { { SELECT $this ?value WHERE { $this ex:q ?y . FILTER (?y = ?value) } } } }", "correlated subquery under NOT EXISTS")
            , ("SELECT $this ?value WHERE { $this ex:p ?value . FILTER NOT EXISTS { { SELECT $this ?value WHERE { FILTER NOT EXISTS { $this ex:q ?value } } } } }", "correlated subquery under NOT EXISTS")
            , ("SELECT $this ?value WHERE { $this ex:p ?value . FILTER NOT EXISTS { { SELECT $this (SUM(?n) AS ?value) WHERE { $this ex:q ?n } GROUP BY $this } } }", "correlated subquery under NOT EXISTS")
            , ("SELECT $this ?value WHERE { $this ex:p ?value . FILTER NOT EXISTS { { SELECT $this ?value WHERE { $this ex:q ?value } } } }", "correlated subquery under NOT EXISTS")
            , ("SELECT $this ?value WHERE { $this ex:p ?value . FILTER NOT EXISTS { SELECT $this ?value WHERE { $this ex:q ?value } } }", "correlated subquery under NOT EXISTS")
            , ("SELECT $this ?value WHERE { $this ex:p ?value . { SELECT $this (SUM(?n) AS ?value) WHERE { $this ex:q ?n } GROUP BY $this } FILTER (?value > 0) }", "aggregate alias joined with a pattern")
            , ("SELECT $this ?value WHERE { $this ex:p ?value . { SELECT $this (SUM(?n) AS ?value) WHERE { $this ex:q ?n } GROUP BY $this } }", "aggregate alias joined with a pattern")
            , ("SELECT $this ?value WHERE { { SELECT $this (SUM(?value) AS ?value) WHERE { $this ex:p ?value } GROUP BY $this } }", "already in scope")
            , ("SELECT $this (SUM(?o) AS ?o) WHERE { $this ex:p ?o } GROUP BY $this", "already in scope")
            , ("SELECT $this ?k (SUM(?o) AS ?k) WHERE { $this ex:p ?o . ?o ex:k ?k } GROUP BY $this ?k", "already in scope")
            , (group "$this ex:p ?o FILTER (?o IN (1))", "IN")
            , (group "$this ex:p/ex:q ?o", "property path")
            , (group "$this ^ex:p ?o", "property path")
            , (group "$this ex:p* ?o", "property path")
            , (group "$this ex:p? ?o", "property path")
            , (group "$this ex:p|ex:q ?o", "property path")
            , (group "$this ex:p [ ex:q 1 ]", "blank node")
            , (group "$this ex:p _:x", "blank node")
            , (group "$this ex:p (1 2)", "collection")
            , (group "$shapesGraph ex:p ?o", "$shapesGraph")
            , ("SELECT REDUCED $this WHERE { }", "REDUCED")
            , ("SELECT DISTINCT * WHERE { }", "SELECT *")
            , ("SELECT * WHERE { }", "SELECT *")
            , ("SELECT (1 AS ?x) $this WHERE { }", "expression")
            , ("SELECT ?x WHERE { }", "$this")
            , ("SELECT $this ?message WHERE { }", "?message")
            , ("SELECT $this ?path WHERE { }", "?path")
            , ("SELECT $this WHERE { } ORDER BY $this", "ORDER BY")
            , ("SELECT $this WHERE { } LIMIT 1", "LIMIT")
            , (aggregate "COUNT(?o)", "COUNT")
            , (aggregate "AVG(?o)", "AVG")
            , (aggregate "MIN(?o)", "MIN")
            , (aggregate "MAX(?o)", "MAX")
            , (aggregate "SAMPLE(?o)", "SAMPLE")
            , (aggregate "GROUP_CONCAT(?o)", "GROUP_CONCAT")
            , (aggregate "SUM(DISTINCT ?o)", "SUM(DISTINCT)")
            , (aggregate "SUM(?o) + 1", "expression")
            , ("SELECT $this (SUM(?o) AS ?n) WHERE { $this ex:p ?o } GROUP BY $this HAVING (?n > 1)", "HAVING")
            , ("SELECT $this WHERE { } GROUP BY ($this)", "GROUP BY expression")
            , ("SELECT $this WHERE { } GROUP BY STR($this)", "GROUP BY expression")
            , ("SELECT $this ?o (SUM(?o) AS ?n) WHERE { $this ex:p ?o } GROUP BY $this", "not grouped")
            , ("SELECT $this (SUM(?o) AS ?n) WHERE { $this ex:p ?o }", "not grouped")
            , ("SELECT $this ?o WHERE { { SELECT $this ?o (SUM(?o) AS ?n) WHERE { $this ex:p ?o } GROUP BY $this } }", "not grouped")
            , ("SELECT $this FROM <urn:x> WHERE { }", "FROM")
            , ("BASE <urn:x> SELECT $this WHERE { }", "BASE")
            , ("ASK { }", "ASK")
            ]
        $ \(select, name) ->
            it (Text.unpack name <> " in " <> Text.unpack select) $ do
                refusal <- refusedShape (query select)
                refusalFile refusal `shouldBe` Just "shapes.ttl"
                refusalLine refusal `shouldBe` Just 7
                mentions name refusal

    describe "a refusal reports the line where the construct starts"
        $ forM_
            [ ("a sign", "/", "FILTER (?o /\n 2 > 0) }")
            , ("a sign", "&&", "FILTER (?o > 1 &&\n ?o < 3) }")
            , ("a sign", "!", "FILTER (!\n (?o > 1)) }")
            , ("a word", "IN", "FILTER (?o IN\n (1)) }")
            , ("a function call", "STR", "FILTER (STR\n (?o) = \"a\") }")
            , ("a grouping expression", "GROUP BY expression", "} GROUP BY STR\n ($this)")
            ]
        $ \(what, name, text) ->
            it (what <> " " <> Text.unpack name) $ do
                refusal <-
                    refusedShape . query $
                        "SELECT $this WHERE { $this ex:p ?o\n "
                            <> text
                -- the select begins on line 7 and the construct on line 8
                refusalLine refusal `shouldBe` Just 8

    describe "prefix declarations" $ do
        let inline declaration =
                query (declaration <> " SELECT $this WHERE { }")
            declare prefix namespace =
                [ "ex:D sh:declare [ sh:prefix " <> prefix <> " ;"
                , "  sh:namespace " <> namespace <> " ] ."
                ]
            used body = body <> with "" "sh:prefixes ex:D ;"
            good = "\"http://example.org/\""
        forM_
            [ ("an inline PREFIX with a local part", inline "PREFIX ex:typo <urn:wrong:>", "prefix")
            , ("an inline PREFIX with a relative namespace", inline "PREFIX e: <relative/>", "relative")
            , ("a relative sh:namespace", used (declare "\"e\"" "\"relative/\""), "prefix")
            , ("a sh:namespace with a space", used (declare "\"e\"" "\"urn:a b\""), "prefix")
            , ("a sh:namespace that is not a literal", used (declare "\"e\"" "ex:ns"), "prefix")
            , ("a sh:prefix that is no prefix name", used (declare "\"e:x\"" good), "prefix")
            , ("a sh:prefix ending in a dot", used (declare "\"e.\"" good), "prefix")
            , ("a language-tagged sh:prefix", used (declare "\"e\"@en" good), "prefix")
            , ("a declaration no constraint uses", declare "\"e\"" "\"relative/\"" <> with "" "", "prefix")
            , ("a @prefix with a local part", with "" "" <> ["@prefix e:x <urn:x:> ."], "prefix")
            ]
            $ \(what, body, name) ->
                it ("refuses " <> what) $ do
                    refusal <- refusedShape body
                    refusalFile refusal `shouldBe` Just "shapes.ttl"
                    mentions name refusal

        forM_
            [ ("@prefix", "@prefix e: <relative/> .")
            , ("@base", "@base <relative/> .")
            ]
            $ \(what, directive) ->
                it ("refuses a relative " <> what <> " with its line") $ do
                    refusal <- refusedShape [directive]
                    refusalFile refusal `shouldBe` Just "shapes.ttl"
                    refusalLine refusal `shouldBe` Just 4

    it "never returns part of a rule set" $ do
        let good = snd (shapeFile (with "" ""))
        loaded <-
            refusalOf
                ( void $
                    loadShapes
                        defaultLimits
                        [ ("good.shacl.ttl", good)
                        , ("bad.shacl.ttl", snd (shapeFile (query (group "OPTIONAL { }"))))
                        ]
                )
        refusalFile loaded `shouldBe` Just "bad.shacl.ttl"
