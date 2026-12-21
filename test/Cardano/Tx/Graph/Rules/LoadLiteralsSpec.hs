{-# LANGUAGE NumericUnderscores #-}

{- |
Module      : Cardano.Tx.Graph.Rules.LoadLiteralsSpec
Description : The overlay loader keeps the literal properties of a Turtle entity (issue 127).
License     : Apache-2.0

cardano-keri writes its overlays in Turtle and gives the payer entity its
whole address as @cardano:bech32@. The loader behind @cq-rdf overlay --in@
used to keep the entity, its label and its identifiers and drop every other
literal. Every example of this module sits under the @overlay-literals@
group.

* @literal-kept@: every literal property of an entity of a Turtle overlay is
  in the graph the loader writes, with its predicate, its lexical form and
  its datatype or language tag. The expected literals are read from the input
  by the Turtle reader of the rules library, not typed here.
* @rule-reads-it@: a rule over a transaction merged with the overlay the
  loader writes matches the payer entity by its @cardano:bech32@, and does
  not match when the address differs.
* @rest-unchanged@: the entity, its label, its identifiers and the nodes of
  the identifiers are what they were; the only difference a literal makes is
  the literal.

The fixture is a copy of a file of cardano-keri; its provenance is
@test\/fixtures\/overlay-literals\/PROVENANCE.md@.
-}
module Cardano.Tx.Graph.Rules.LoadLiteralsSpec (spec) where

import Control.Monad (forM, forM_)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec (
    Spec,
    describe,
    expectationFailure,
    it,
    shouldBe,
    shouldSatisfy,
 )

import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.Api.Tx.Out (mkBasicTxOut)
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Mary.Value (MaryValue (..), MultiAsset (..))

import Cardano.Tx.Build (output, spend)
import Cardano.Tx.Decode (ConwayTx, decodeBech32Address)
import Cardano.Tx.Graph.Emit (EmitFormat (..), emit, serialize)
import Cardano.Tx.Graph.Rules.Load (
    RulesLoadError (..),
    RulesLoadResult (..),
    loadRulesFile,
 )
import Cardano.Tx.Shacl (
    Literal (..),
    Report (..),
    Term (..),
    Triple (..),
    defaultLimits,
    graphTriples,
    loadShapes,
    readTurtleGraph,
    validate,
 )

import Fixtures.TxGraph.Helpers (TxBuilder (..), mkTx, stubTxIn)

----------------------------------------------------------------------
-- The fixture and the documents
----------------------------------------------------------------------

-- | The overlay of cardano-keri with the payer's address added.
fixture :: FilePath
fixture = "test/fixtures/overlay-literals/burn.overlay.ttl"

-- | The line the fixture adds to the file of cardano-keri.
addressLine :: Text
addressLine =
    "  cardano:bech32 \"addr_test1vrujxvwcstf4upvh332cx54xd3slga5r3c0zl5wy4elup4s36t0ct\" ;\n"

payerAddress, otherAddress :: Text
payerAddress = "addr_test1vrujxvwcstf4upvh332cx54xd3slga5r3c0zl5wy4elup4s36t0ct"
otherAddress = "addr_test1vr8pg57ykrvash37ewcd04svqrh7hwadtcjzvt6vfe63vhsmlgumq"

cardanoIri, rdfsLabelIri, rdfTypeIri :: Text
cardanoIri = "https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#"
rdfsLabelIri = "http://www.w3.org/2000/01/rdf-schema#label"
rdfTypeIri = "http://www.w3.org/1999/02/22-rdf-syntax-ns#type"

-- | The prefixes of a document written here.
prefixes :: Text
prefixes =
    Text.unlines
        [ "@prefix cardano: <" <> cardanoIri <> "> ."
        , "@prefix rdfs: <http://www.w3.org/2000/01/rdf-schema#> ."
        , "@prefix xsd: <http://www.w3.org/2001/XMLSchema#> ."
        , "@prefix ex: <https://example.org/vocab#> ."
        , "@prefix : <urn:literals:overlay#> ."
        , ""
        ]

{- | An entity with the given property lines (each ends with a semicolon)
and one payment key identifier of the given byte.
-}
entity :: Text -> [Text] -> Char -> Text
entity slug properties byte =
    entityNode
        slug
        properties
        [ "  cardano:leafType \"PaymentKey\" ;"
        , "  cardano:bytesHex \"" <> Text.replicate 56 (Text.singleton byte) <> "\" ."
        ]

{- | An entity with the given property lines and an identifier node that
has the given lines after its type.
-}
entityNode :: Text -> [Text] -> [Text] -> Text
entityNode slug properties nodeLines =
    Text.unlines $
        [ ":" <> slug <> " a cardano:Entity ;"
        , "  rdfs:label \"" <> slug <> "\" ;"
        ]
            <> properties
            <> [ "  cardano:hasIdentifier _:" <> slug <> " ."
               , "_:" <> slug <> " a cardano:Identifier ;"
               ]
            <> nodeLines
            <> [""]

----------------------------------------------------------------------
-- Running the loader
----------------------------------------------------------------------

-- | The overlay the loader writes for the Turtle file at the path.
overlayOf :: FilePath -> IO ByteString
overlayOf path =
    loadRulesFile path >>= \case
        Right result -> pure (rulesOverlayTurtle result)
        Left refusal -> fail ("the loader refused " <> path <> ": " <> show refusal)

{- | The overlay the loader writes for each document, one after the other
in the same file: the node names the loader mints come from the file, so
two overlays of one file are comparable statement by statement.
-}
overlaysOfDocuments :: FilePath -> [Text] -> IO [ByteString]
overlaysOfDocuments name documents =
    withSystemTempDirectory "overlay-literals" $ \dir -> do
        let path = dir </> name
        forM documents $ \document -> do
            BS.writeFile path (TextEncoding.encodeUtf8 document)
            overlayOf path

-- | The overlay the loader writes for a document.
overlayOfDocument :: FilePath -> Text -> IO ByteString
overlayOfDocument name document =
    overlaysOfDocuments name [document] >>= \case
        [overlay] -> pure overlay
        _ -> fail "one document, one overlay"

triplesOf :: String -> ByteString -> IO [Triple]
triplesOf name bytes =
    either (fail . (name <>) . (": " <>) . show) (pure . graphTriples) $
        readTurtleGraph defaultLimits name bytes

----------------------------------------------------------------------
-- What the graph says of the entities
----------------------------------------------------------------------

{- | The literal properties of each entity, by its label: the predicate and
the literal, with the label itself left out. The label names the entity in
both the input and the output, whose subjects are not the same IRIs.
-}
literalProperties :: [Triple] -> Map Text (Set (Text, Literal))
literalProperties triples =
    Map.fromList
        [ (label, Set.fromList (propertiesOf subject))
        | subject <- entities
        , Lit named <- [objectOf subject rdfsLabelIri]
        , let label = literalLexical named
        ]
  where
    entities =
        [ subject
        | Triple subject (Iri predicate) (Iri kind) <- triples
        , predicate == rdfTypeIri
        , kind == cardanoIri <> "Entity"
        ]
    objectOf subject predicate =
        case [o | Triple s (Iri p) o <- triples, s == subject, p == predicate] of
            o : _ -> o
            [] -> Blank "none"
    propertiesOf subject =
        [ (predicate, literal)
        | Triple s (Iri predicate) (Lit literal) <- triples
        , s == subject
        , predicate /= rdfsLabelIri
        ]

{- | The literal properties the document declares and the loader writes,
each read by the Turtle reader of the rules library.
-}
declaredAndWritten ::
    FilePath -> Text -> IO (Map Text (Set (Text, Literal)), Map Text (Set (Text, Literal)))
declaredAndWritten name document = do
    declared <- triplesOf "input" (TextEncoding.encodeUtf8 document)
    written <- overlayOfDocument name document >>= triplesOf "output"
    pure (literalProperties declared, literalProperties written)

-- | Passes when the loader writes every literal property the document has.
keepsLiterals :: Text -> IO ()
keepsLiterals document = do
    (declared, written) <- declaredAndWritten "rules.ttl" document
    -- a document with no literal property would test nothing
    declared `shouldSatisfy` not . all Set.null . Map.elems
    written `shouldBe` declared

----------------------------------------------------------------------
-- A transaction and a rule
----------------------------------------------------------------------

addressOf :: Text -> Addr
addressOf = either (error . ("bad address: " <>)) id . decodeBech32Address

-- | A transaction with one output, paying the address.
payingTx :: Text -> ConwayTx
payingTx address = mkTx . TxBuilder $ do
    _ <- spend (stubTxIn 1)
    _ <-
        output
            (mkBasicTxOut (addressOf address) (MaryValue (Coin 5_000_000) (MultiAsset mempty)))
    pure ()

transactionTurtle :: ConwayTx -> ByteString
transactionTurtle tx =
    case emit tx Map.empty [] [] of
        Left err -> error ("the transaction was not emitted: " <> show err)
        Right graph -> serialize Turtle "payer-address" graph

{- | The rule: an output pays an address that an overlay entity labelled
@signer.payer@ gives as its @cardano:bech32@.
-}
payerPaidRule :: ByteString
payerPaidRule =
    ruleSelecting . Text.unlines $
        [ "PREFIX cardano: <" <> cardanoIri <> ">"
        , "PREFIX rdfs: <http://www.w3.org/2000/01/rdf-schema#>"
        , "SELECT $this ?output WHERE {"
        , "  $this cardano:hasOutput ?output ."
        , "  ?output cardano:atAddress ?address ."
        , "  ?address cardano:bech32 ?text ."
        , "  ?payer a cardano:Entity ; rdfs:label \"signer.payer\" ; cardano:bech32 ?text ."
        , "}"
        ]

{- | A rule over the outputs of a transaction whose constraint is the given
select query.
-}
ruleSelecting :: Text -> ByteString
ruleSelecting select =
    TextEncoding.encodeUtf8 . Text.unlines $
        [ "@prefix sh: <http://www.w3.org/ns/shacl#> ."
        , "<https://example.test/payer-paid> a sh:NodeShape ;"
        , "  sh:targetSubjectsOf <" <> cardanoIri <> "hasOutput> ;"
        , "  sh:sparql [ sh:message \"an output pays the payer\" ; sh:select \"\"\""
        , select
        , "  \"\"\" ] ."
        ]

-- | How many times the rule fires over the transaction merged with the overlay.
firings :: ByteString -> ConwayTx -> IO Int
firings = firingsOf payerPaidRule

-- | How many times a rule fires over a transaction merged with an overlay.
firingsOf :: ByteString -> ByteString -> ConwayTx -> IO Int
firingsOf rule overlay tx =
    case loadShapes defaultLimits [("payer-paid.shacl.ttl", rule)] of
        Left refusal -> fail (show refusal)
        Right rules -> case readTurtleGraph defaultLimits "merged.ttl" (transactionTurtle tx <> overlay) of
            Left refusal -> fail (show refusal)
            Right graph -> case validate defaultLimits rules graph of
                Left refusal -> fail (show refusal)
                Right report -> pure (length (reportResults report))

----------------------------------------------------------------------
-- The specification
----------------------------------------------------------------------

spec :: Spec
spec = describe "overlay-literals" $ do
    describe "literal-kept" $ do
        it "the payer of the burn overlay keeps its cardano:bech32" $ do
            written <- overlayOf fixture >>= triplesOf "output"
            literalProperties written
                `shouldSatisfy` ( \m ->
                                    Map.lookup "signer.payer" m
                                        == Just
                                            ( Set.singleton
                                                ( cardanoIri <> "bech32"
                                                , Literal payerAddress "http://www.w3.org/2001/XMLSchema#string" Nothing
                                                )
                                            )
                                )

        it "every literal property of every entity of the burn overlay is written" $ do
            declared <- BS.readFile fixture >>= triplesOf "input"
            written <- overlayOf fixture >>= triplesOf "output"
            let expected = literalProperties declared
            -- the entities with and without a property are both present
            Map.size expected `shouldBe` 6
            length (filter (not . Set.null) (Map.elems expected)) `shouldBe` 1
            literalProperties written `shouldBe` expected

        it "a plain string, a typed literal, a language tagged string and a predicate outside the cardano vocabulary are written, on two entities" $
            keepsLiterals . Text.concat $
                [ prefixes
                , entity
                    "alice"
                    [ "  cardano:bech32 \"" <> payerAddress <> "\" ;"
                    , "  cardano:rank \"7\"^^xsd:integer ;"
                    , "  ex:note \"a note\" ;"
                    , "  ex:greeting \"hello\"@en ;"
                    ]
                    'a'
                , entity
                    "bob"
                    [ "  ex:count 42 ;"
                    , "  <https://example.org/other#predicate> \"by IRI\" ;"
                    , "  ex:weight \"1\"^^<http://www.w3.org/2001/XMLSchema#integer> ;"
                    , "  ex:custom \"kg\"^^ex:unit ;"
                    ]
                    'b'
                ]

        it "several values of one predicate are all written" $
            keepsLiterals . Text.concat $
                [ prefixes
                , entity
                    "alice"
                    [ "  ex:alias \"first\", \"second\", \"third\" ;"
                    , "  ex:alias \"fourth\"@en ;"
                    ]
                    'a'
                ]

        it "a lexical form with a quote or a backslash is written unchanged" $
            keepsLiterals . Text.concat $
                [ prefixes
                , entity
                    "alice"
                    [ "  ex:quoted \"say \\\"hi\\\"\" ;"
                    , "  ex:slashed \"a\\\\b\" ;"
                    ]
                    'a'
                ]

        it "a lexical form that holds a line break is written as the same literal" $ do
            -- the loader reads a line break inside the quotes; the reader of
            -- the rules library reads only the escaped form, so the lexical
            -- form is the one written here
            let document =
                    Text.concat
                        [prefixes, entity "alice" ["  ex:lines \"one\ntwo\" ;"] 'a']
            written <- overlayOfDocument "rules.ttl" document >>= triplesOf "output"
            literalProperties written
                `shouldBe` Map.singleton
                    "alice"
                    ( Set.singleton
                        ( "https://example.org/vocab#lines"
                        , Literal "one\ntwo" "http://www.w3.org/2001/XMLSchema#string" Nothing
                        )
                    )

        it "an entity with no literal property gains none" $ do
            let document = Text.concat [prefixes, entity "alice" [] 'a', entity "bob" ["  ex:note \"x\" ;"] 'b']
            (declared, written) <- declaredAndWritten "rules.ttl" document
            Map.lookup "alice" written `shouldBe` Just Set.empty
            Map.lookup "bob" written `shouldBe` Map.lookup "bob" declared

        it "a prefix the document does not declare is refused naming it, not dropped"
            $ forM_
                [ ("ex2", "  ex2:note \"x\" ;")
                , ("ex3", "  ex:note \"x\"^^ex3:kind ;")
                ]
            $ \(missing, line) ->
                withSystemTempDirectory "overlay-literals" $ \dir -> do
                    let path = dir </> "rules.ttl"
                    BS.writeFile path . TextEncoding.encodeUtf8 $
                        Text.concat [prefixes, entity "alice" [line] 'a']
                    loadRulesFile path >>= \case
                        Left (ParserError file _ message) -> do
                            file `shouldBe` path
                            message `shouldSatisfy` Text.isInfixOf (missing <> ":")
                        _ -> expectationFailure "the document was accepted"

        it "a prefix rebound later in the file resolves each name with the binding in force where it is written" $ do
            let document =
                    Text.concat
                        [ prefixes
                        , entity "alice" ["  ex:score \"1\"^^ex:unit ;", "  ex:score 5 ;"] 'a'
                        , "@prefix ex: <https://example.org/second#> .\n\n"
                        , entity "bob" ["  ex:score \"2\"^^ex:unit ;"] 'b'
                        ]
            (declared, written) <- declaredAndWritten "rules.ttl" document
            -- the two bindings give two predicates and two datatypes
            Set.fromList [p | ps <- Map.elems declared, (p, _) <- Set.toList ps]
                `shouldBe` Set.fromList
                    [ "https://example.org/vocab#score"
                    , "https://example.org/second#score"
                    ]
            Set.fromList [literalDatatype l | ps <- Map.elems declared, (_, l) <- Set.toList ps]
                `shouldSatisfy` ((> 2) . Set.size)
            written `shouldBe` declared

    describe "fields-are-recognised-by-their-iri" $ do
        let cardanoNamespace = "https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#"
            rdfsNamespace = "http://www.w3.org/2000/01/rdf-schema#"
            -- the predicate of a field in each spelling the document can give it
            spellings :: Text -> Text -> [(Text, Text)]
            spellings namespace local =
                [ ("prefixed", prefix namespace <> ":" <> local)
                , ("full IRI", "<" <> namespace <> local <> ">")
                , ("another prefix for the namespace", "alias:" <> local)
                ]
            prefix namespace
                | namespace == cardanoNamespace = "cardano"
                | otherwise = "rdfs"
            aliased namespace =
                Text.replace
                    "@prefix : <urn:literals:overlay#> ."
                    ( "@prefix alias: <"
                        <> namespace
                        <> "> .\n@prefix : <urn:literals:overlay#> ."
                    )
            refusedWith needle document =
                withSystemTempDirectory "overlay-literals" $ \dir -> do
                    let path = dir </> "rules.ttl"
                    BS.writeFile path (TextEncoding.encodeUtf8 document)
                    loadRulesFile path >>= \case
                        Left (ParserError _ _ message) ->
                            message `shouldSatisfy` Text.isInfixOf needle
                        _ -> expectationFailure "the document was accepted"
            hexA = Text.replicate 56 "a"
            hexB = Text.replicate 56 "b"
        forM_ (spellings cardanoNamespace "bytesHex") $ \(how, predicate) ->
            forM_
                [ ("a typed second value", "\"" <> hexB <> "\"^^xsd:string")
                , ("a plain second value", "\"" <> hexB <> "\"")
                , ("a language tagged second value", "\"" <> hexB <> "\"@en")
                ]
                $ \(what, object) ->
                    it ("an identifier node with " <> Text.unpack what <> " of bytesHex, the predicate written as " <> Text.unpack how <> ", is refused") $
                        refusedWith "bytesHex" . aliased cardanoNamespace . Text.concat $
                            [ prefixes
                            , entityNode
                                "alice"
                                []
                                [ "  cardano:leafType \"PaymentKey\" ;"
                                , "  cardano:bytesHex \"" <> hexA <> "\" ;"
                                , "  " <> predicate <> " " <> object <> " ."
                                ]
                            ]
        forM_ (spellings cardanoNamespace "leafType") $ \(how, predicate) ->
            it ("an identifier node with a second leafType, the predicate written as " <> Text.unpack how <> ", is refused") $
                refusedWith "leafType" . aliased cardanoNamespace . Text.concat $
                    [ prefixes
                    , entityNode
                        "alice"
                        []
                        [ "  cardano:leafType \"PaymentKey\" ;"
                        , "  " <> predicate <> " \"PaymentScript\"^^xsd:string ;"
                        , "  cardano:bytesHex \"" <> hexA <> "\" ."
                        ]
                    ]
        forM_ (spellings rdfsNamespace "label") $ \(how, predicate) -> do
            it ("an entity with a plain label and a language tagged second label, the predicate written as " <> Text.unpack how <> ", is refused") $
                refusedWith "label" . aliased rdfsNamespace . Text.concat $
                    [prefixes, entity "alice" ["  " <> predicate <> " \"second\"@en ;"] 'a']
            it ("an entity with two plain labels, the second written as " <> Text.unpack how <> ", is refused") $
                refusedWith "label" . aliased rdfsNamespace . Text.concat $
                    [prefixes, entity "alice" ["  " <> predicate <> " \"second\" ;"] 'a']
        it "an entity whose only label is language tagged is refused" $
            refusedWith "label" . Text.concat $
                [ prefixes
                , Text.replace "rdfs:label \"alice\"" "rdfs:label \"alice\"@en" (entity "alice" [] 'a')
                ]
        it "the identifier node of the fixture with a second bytesHex by IRI is refused" $ do
            source <- TextEncoding.decodeUtf8 <$> BS.readFile fixture
            let anchor = "_:signer_payer a cardano:Identifier ;\n"
                extra =
                    "  <" <> cardanoNamespace <> "bytesHex> \"" <> hexB <> "\"^^<http://www.w3.org/2001/XMLSchema#string> ;\n"
                changed = Text.replace anchor (anchor <> extra) source
            changed == source `shouldBe` False
            refusedWith "bytesHex" changed

    describe "turtle-syntax-edges" $ do
        it "a predicate whose local name cannot be written as a prefixed name is written as an IRI the reader reads back, in the cardano namespace too" $
            keepsLiterals . Text.concat $
                [ prefixes
                , entity
                    "alice"
                    [ "  <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#-note> \"dash\" ;"
                    , "  <https://example.org/vocab#-note> \"other\" ;"
                    , "  <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#9lives> \"digit\" ;"
                    , "  <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#a.b> \"dot\" ;"
                    ]
                    'a'
                ]

        it "a language tag directly before the final dot keeps the terminator" $
            keepsLiterals . Text.concat $
                [ prefixes
                , Text.unlines
                    [ ":alice a cardano:Entity ;"
                    , "  rdfs:label \"alice\" ;"
                    , "  cardano:hasIdentifier _:alice ;"
                    , "  ex:greeting \"hello\"@en-GB."
                    , "_:alice a cardano:Identifier ;"
                    , "  cardano:leafType \"PaymentKey\" ;"
                    , "  cardano:bytesHex \"" <> Text.replicate 56 "a" <> "\"."
                    ]
                ]

        it "a datatype, a prefixed name and an integer directly before the final dot keep the terminator" $
            keepsLiterals . Text.concat $
                [ prefixes
                , Text.unlines
                    [ "_:alice a cardano:Identifier ;"
                    , "  cardano:leafType \"PaymentKey\" ;"
                    , "  cardano:bytesHex \"" <> Text.replicate 56 "a" <> "\"."
                    , ":alice a cardano:Entity ;"
                    , "  rdfs:label \"alice\" ;"
                    , "  cardano:hasIdentifier _:alice ;"
                    , "  ex:size \"3\"^^xsd:integer."
                    ]
                ]

        it "an empty language tag is refused naming the tag" $
            withSystemTempDirectory "overlay-literals" $ \dir -> do
                let path = dir </> "rules.ttl"
                BS.writeFile path . TextEncoding.encodeUtf8 . Text.concat $
                    [prefixes, entity "alice" ["  ex:greeting \"hello\"@ ;"] 'a']
                loadRulesFile path >>= \case
                    Left (ParserError _ _ message) ->
                        message `shouldSatisfy` Text.isInfixOf "language tag"
                    _ -> expectationFailure "the document was accepted"

    describe "rest-unchanged" $ do
        it "the literal is the only statement the payer's address adds to the overlay of the burn" $ do
            source <- TextEncoding.decodeUtf8 <$> BS.readFile fixture
            let without = Text.replace addressLine "" source
            without == source `shouldBe` False
            [withOverlay, bareOverlay] <-
                overlaysOfDocuments "burn.overlay.ttl" [source, without]
            with <- triplesOf "with" withOverlay
            bare <- triplesOf "without" bareOverlay
            let only = Set.fromList with `Set.difference` Set.fromList bare
            Set.toList only `shouldSatisfy` ((== 1) . length)
            [ (p, literalLexical l)
                | Triple _ (Iri p) (Lit l) <- Set.toList only
                ]
                `shouldBe` [(cardanoIri <> "bech32", payerAddress)]
            Set.fromList bare `Set.difference` Set.fromList with `shouldBe` Set.empty

    describe "rule-reads-it" $ do
        it "matches the payer entity by its cardano:bech32 and not when the address differs" $ do
            overlay <- overlayOf fixture
            firings overlay (payingTx payerAddress) >>= (`shouldBe` 1)
            firings overlay (payingTx otherAddress) >>= (`shouldBe` 0)

        it "reads the overlay: the address of the entity decides" $ do
            source <- TextEncoding.decodeUtf8 <$> BS.readFile fixture
            let moved = Text.replace payerAddress otherAddress source
            moved == source `shouldBe` False
            overlay <- overlayOfDocument "burn.overlay.ttl" moved
            firings overlay (payingTx payerAddress) >>= (`shouldBe` 0)
            firings overlay (payingTx otherAddress) >>= (`shouldBe` 1)

        it "the rule can fire: it fires over the fixture itself, which carries the address" $ do
            overlay <- BS.readFile fixture
            firings overlay (payingTx payerAddress) >>= (`shouldBe` 1)
            firings overlay (payingTx otherAddress) >>= (`shouldBe` 0)

        it "does not fire without the overlay" $
            forM_ [payerAddress, otherAddress] $ \address ->
                firings BS.empty (payingTx address) >>= (`shouldBe` 0)

        it "the overlay of the loader is a graph the rule can be run over" $ do
            overlay <- overlayOf fixture
            case readTurtleGraph defaultLimits "overlay.ttl" overlay of
                Right _ -> pure ()
                Left refusal -> expectationFailure (show refusal)

    describe "identifier-fields-are-not-bypassed" $ do
        let plainType = "cardano:leafType \"PaymentKey\""
            plainHex = "cardano:bytesHex \"" <> Text.replicate 56 "a" <> "\""
            otherHex = Text.replicate 56 "b"
            statements ls =
                [ "  " <> l <> if i == length ls then " ." else " ;"
                | (i, l) <- zip [1 :: Int ..] ls
                ]
            cases =
                [ ("a typed bytesHex beside the plain one", [plainType, plainHex, "cardano:bytesHex \"" <> otherHex <> "\"^^xsd:string"], "bytesHex")
                , ("a language tagged bytesHex beside the plain one", [plainType, plainHex, "cardano:bytesHex \"" <> otherHex <> "\"@en"], "bytesHex")
                , ("a typed bytesHex with another datatype", [plainType, plainHex, "cardano:bytesHex \"" <> otherHex <> "\"^^ex:unit"], "bytesHex")
                , ("a typed bytesHex alone", [plainType, "cardano:bytesHex \"" <> Text.replicate 56 "a" <> "\"^^xsd:string"], "bytesHex")
                , ("a typed leafType beside the plain one", [plainType, "cardano:leafType \"PaymentScript\"^^xsd:string", plainHex], "leafType")
                , ("a bare integer leafType beside the plain one", [plainType, "cardano:leafType 7", plainHex], "leafType")
                ]
        forM_ cases $ \(name, nodeLines, field) ->
            it ("does not load " <> Text.unpack name) $
                withSystemTempDirectory "overlay-literals" $ \dir -> do
                    let path = dir </> "rules.ttl"
                    BS.writeFile path . TextEncoding.encodeUtf8 $
                        Text.concat [prefixes, entityNode "alice" [] (statements nodeLines)]
                    loadRulesFile path >>= \case
                        Left (ParserError _ _ message) ->
                            message `shouldSatisfy` Text.isInfixOf ("cardano:" <> field)
                        _ -> expectationFailure "the document was accepted"

    describe "docs" $ do
        it "the overlay page says a Turtle entity keeps its literal properties" $ do
            section <- turtleSection
            Text.toLower section `shouldSatisfy` Text.isInfixOf "literal propert"

        it "shows the payer example, and what it shows is what the loader writes" $ do
            section <- turtleSection
            case [body | ("turtle", body) <- fencedBlocks section] of
                example : _ -> do
                    example `shouldSatisfy` Text.isInfixOf "cardano:bech32"
                    example `shouldSatisfy` Text.isInfixOf "a cardano:Entity"
                    keepsLiterals example
                [] -> expectationFailure "the section shows no turtle example"

        it "the pattern the page shows joins an output's address to the payer: a transaction that pays the payer matches, one that pays another address does not" $ do
            section <- turtleSection
            case ( [body | ("turtle", body) <- fencedBlocks section]
                 , [body | ("sparql", body) <- fencedBlocks section]
                 ) of
                (example : _, query : _) -> do
                    overlay <- overlayOfDocument "docs.ttl" example
                    let rule = ruleSelecting query
                    firingsOf rule overlay (payingTx payerAddress) >>= (`shouldBe` 1)
                    firingsOf rule overlay (payingTx otherAddress) >>= (`shouldBe` 0)
                _ -> expectationFailure "the section shows no turtle example and sparql pattern"

        it "the check tells a pattern that binds the entity itself as the address: it matches a transaction that pays another address" $ do
            section <- turtleSection
            case [body | ("turtle", body) <- fencedBlocks section] of
                example : _ -> do
                    overlay <- overlayOfDocument "docs.ttl" example
                    let careless =
                            ruleSelecting . Text.unlines $
                                [ "PREFIX cardano: <" <> cardanoIri <> ">"
                                , "SELECT $this ?output WHERE {"
                                , "  $this cardano:hasOutput ?output ."
                                , "  ?address a cardano:Entity ; cardano:bech32 ?text ."
                                , "}"
                                ]
                    firingsOf careless overlay (payingTx otherAddress) >>= (`shouldBe` 1)
                [] -> expectationFailure "the section shows no turtle example"

----------------------------------------------------------------------
-- The documentation page
----------------------------------------------------------------------

-- | The page that documents the overlay file.
page :: FilePath
page = "docs/overlay-yaml.md"

-- | The section of the page that is about Turtle entities, or nothing.
turtleSection :: IO Text
turtleSection = do
    text <- TextEncoding.decodeUtf8 <$> BS.readFile page
    pure
        . Text.unlines
        . takeWhile (not . ("## " `Text.isPrefixOf`))
        . drop 1
        . dropWhile (not . ("## Turtle entities" `Text.isPrefixOf`))
        $ Text.lines text

{- | The fenced blocks of a section: the text after the opening fence,
and the body.
-}
fencedBlocks :: Text -> [(Text, Text)]
fencedBlocks = go . Text.lines
  where
    go ls = case break ("```" `Text.isPrefixOf`) ls of
        (_, []) -> []
        (_, opening : rest) ->
            let (body, after) = break ((== "```") . Text.strip) rest
             in (Text.strip (Text.drop 3 opening), Text.unlines body)
                    : go (drop 1 after)
