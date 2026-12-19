{- |
Module      : Cardano.Tx.Graph.Rules.LoadIriIdentifierSpec
Description : An overlay names an identifier by its IRI as well as by a blank node.
License     : Apache-2.0

An entity's @cardano:hasIdentifier@ object is a node: a blank node or the
@urn:cardano:id:\<leaf type\>:\<hex\>@ IRI the transaction graph gives the
same identifier. Both forms load into the same 'EntityIdentifier'; every
other object is refused naming it, and an IRI that is not the canonical
IRI of its own literals is refused naming it and the expected IRI.

Every example of this module sits under the @iri-identifier@ group, which
is the focused match of the slice.
-}
module Cardano.Tx.Graph.Rules.LoadIriIdentifierSpec (spec) where

import Control.Monad (forM_, (>=>))
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.List (isInfixOf, nub, sort)
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Data.Text.IO qualified as TextIO
import System.Directory (makeAbsolute)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import System.Process (readCreateProcessWithExitCode, shell)
import Test.Hspec (
    Spec,
    describe,
    expectationFailure,
    it,
    shouldBe,
    shouldNotBe,
    shouldSatisfy,
 )

import Cardano.Tx.Graph.Rules.Load (
    EntityDecl (..),
    EntityIdentifier (..),
    LeafType (..),
    RulesLoadError (..),
    loadRulesFile,
    parseRulesTurtleText,
 )
import Cardano.Tx.RuleSet (
    ExampleOutcome (..),
    Expectation (..),
    PackageOverlay (..),
    PackageRefusal,
    RuleSetPackage (..),
    checkPackageExamples,
    examplesHold,
    loadRuleSetPackage,
    renderPackageRefusal,
 )
import Cardano.Tx.Shacl (
    Term (..),
    Triple (..),
    defaultLimits,
    graphTriples,
    readTurtleGraph,
 )

import Fixtures.RuleSet.Support (fixturesRoot, withPackageCopy)

----------------------------------------------------------------------
-- Documents
----------------------------------------------------------------------

header :: [Text]
header =
    [ "@prefix cardano: <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#> ."
    , "@prefix rdfs: <http://www.w3.org/2000/01/rdf-schema#> ."
    , "@prefix : <https://example.com/x#> ."
    ]

-- | The document, and the line a body line has in it.
document :: [Text] -> ByteString
document body = TextEncoding.encodeUtf8 (Text.unlines (header <> body))

bodyLine :: Int -> Int
bodyLine index = length header + index + 1

{- | An entity with one @cardano:hasIdentifier@ triple per reference, as
written. The subject is on the first line.
-}
entity :: Text -> [Text] -> [Text]
entity slug refs =
    [ ":" <> slug <> " a cardano:Entity ;"
    , "  rdfs:label \"" <> slug <> "\" ;"
    ]
        <> [ "  cardano:hasIdentifier " <> ref <> sep
           | (ref, sep) <- zip refs (replicate (length refs - 1) " ;" <> [" ."])
           ]

-- | The three triples that describe an identifier node.
described :: Text -> Text -> Text -> [Text]
described subject leaf hex =
    [ subject <> " a cardano:Identifier ;"
    , "  cardano:leafType \"" <> leaf <> "\" ;"
    , "  cardano:bytesHex \"" <> hex <> "\" ."
    ]

-- | The IRI the graph gives an identifier.
iri :: Text -> Text -> Text
iri leaf hex = "<urn:cardano:id:" <> leaf <> ":" <> hex <> ">"

-- | Hex of the size of a credential, from one digit.
hex28 :: Char -> Text
hex28 = Text.replicate 56 . Text.singleton

-- | The identifier of one identifier node, as the blank form names it.
blank :: Text -> Text
blank = ("_:" <>)

parsed :: [Text] -> Either RulesLoadError [EntityDecl]
parsed = parseRulesTurtleText . document

identifiersOf :: Either RulesLoadError [EntityDecl] -> Either RulesLoadError [[EntityIdentifier]]
identifiersOf = fmap (map entityIdentifiers)

-- | Passes when the result is a parser error naming every needle.
refusedNaming :: (Show a) => [Text] -> Either RulesLoadError a -> IO ()
refusedNaming needles = \case
    Left (ParserError _ _ message) ->
        forM_ needles $ \needle ->
            (needle, message) `shouldSatisfy` uncurry Text.isInfixOf
    other -> expectationFailure ("expected a parser error, got " <> show other)

{- | Whether a message names the IRI as written and the expected IRI. The
written IRI may be a prefix of the expected one, so naming only the
expected IRI is told apart by counting: the written IRI must occur more
often than the expected IRI contains it.
-}
namesAsWritten :: Text -> Text -> Text -> Bool
namesAsWritten written expected message =
    expectedCount > 0
        && Text.count written message
            > expectedCount * Text.count written expected
  where
    expectedCount = Text.count expected message

-- | The message of a parser error, or the failure.
messageOf :: (Show a) => Either RulesLoadError a -> Either String Text
messageOf = \case
    Left (ParserError _ _ message) -> Right message
    other -> Left ("expected a parser error, got " <> show other)

lineOf :: (Show a) => Either RulesLoadError a -> Either String Int
lineOf = \case
    Left (ParserError _ line _) -> Right line
    other -> Left ("expected a parser error, got " <> show other)

noEmptyClaim :: Text
noEmptyClaim = "has no 'cardano:hasIdentifier' triples"

----------------------------------------------------------------------
-- Overlay compilation
----------------------------------------------------------------------

{- | The overlay a package compiles from a file, as the package loader does:
the file replaces the overlay of a copy of the wallet package.
-}
compileBytes :: ByteString -> IO (Either PackageRefusal PackageOverlay)
compileBytes bytes = withPackageCopy "wallet" $ \root -> do
    BS.writeFile (root </> "overlay/operator.ttl") bytes
    loadRuleSetPackage Nothing root
        >>= traverse (maybe (fail "the package has no overlay") pure . packageOverlay)

compiled :: [Text] -> IO (Either PackageRefusal PackageOverlay)
compiled = compileBytes . document

sameStatements :: [Triple] -> [Triple] -> Bool
sameStatements xs ys = nub (sort xs) == nub (sort ys)

----------------------------------------------------------------------
-- The documentation page
----------------------------------------------------------------------

page :: FilePath
page = "docs/rule-set-package.md"

overlaySection :: Text -> Text
overlaySection text =
    Text.unlines
        . takeWhile (not . ("## " `Text.isPrefixOf`))
        . drop 1
        . dropWhile (not . ("## The overlay" `Text.isPrefixOf`))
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

-- | The overlays a section gives as accepted.
plainOverlays :: [(Text, Text)] -> [Text]
plainOverlays blocks = [body | ("turtle", body) <- blocks]

{- | The overlays a section gives as refused, each with the line shown
after it.
-}
refusedOverlays :: [(Text, Text)] -> [(Text, Text)]
refusedOverlays = \case
    ("turtle refused", body) : ("text", shown) : rest ->
        (body, Text.strip shown) : refusedOverlays rest
    _ : rest -> refusedOverlays rest
    [] -> []

-- | The objects of the @cardano:hasIdentifier@ statements of an overlay.
identifierObjects :: ByteString -> [Term]
identifierObjects bytes =
    case readTurtleGraph defaultLimits "overlay.ttl" bytes of
        Left _ -> []
        Right graph ->
            [ object
            | Triple _ (Iri predicate) object <- graphTriples graph
            , predicate
                == "https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#hasIdentifier"
            ]

isBlankTerm, isIriTerm :: Term -> Bool
isBlankTerm = \case
    Blank _ -> True
    _ -> False
isIriTerm = \case
    Iri _ -> True
    _ -> False

----------------------------------------------------------------------
-- The specification
----------------------------------------------------------------------

spec :: Spec
spec = describe "iri-identifier" $ do
    let hexA = hex28 'a'
        hexB = hex28 'b'
        hexC = hex28 'c'
        hexD = hex28 'd'
        nodeA = iri "PaymentScript" hexA
        nodeB = iri "PaymentKey" hexB
        nodeC = iri "StakeKey" hexC

    describe "iri-identifier-loads" $ do
        it "an IRI identifier loads into the identifier the blank node form gives" $ do
            let named reference =
                    entity "alice" [reference]
                        <> described reference "PaymentScript" hexA
            identifiersOf (parsed (named nodeA))
                `shouldBe` Right [[EntityIdentifier PaymentScript hexA]]
            identifiersOf (parsed (named nodeA))
                `shouldBe` identifiersOf (parsed (named (blank "id")))

        it "keeps the source order of identifiers when the forms are mixed" $ do
            let body =
                    entity "alice" [blank "first", nodeB, nodeC, blank "last"]
                        <> described (blank "first") "PaymentScript" hexA
                        <> described nodeB "PaymentKey" hexB
                        <> described nodeC "StakeKey" hexC
                        <> described (blank "last") "PaymentScript" hexD
            identifiersOf (parsed body)
                `shouldBe` Right
                    [
                        [ EntityIdentifier PaymentScript hexA
                        , EntityIdentifier PaymentKey hexB
                        , EntityIdentifier StakeKey hexC
                        , EntityIdentifier PaymentScript hexD
                        ]
                    ]

        it "loads two entities, one naming its identifiers by IRI and one by blank node" $ do
            let body =
                    entity "alice" [nodeA, nodeB]
                        <> entity "bob" [blank "b"]
                        <> described nodeA "PaymentScript" hexA
                        <> described nodeB "PaymentKey" hexB
                        <> described (blank "b") "StakeKey" hexC
            identifiersOf (parsed body)
                `shouldBe` Right
                    [
                        [ EntityIdentifier PaymentScript hexA
                        , EntityIdentifier PaymentKey hexB
                        ]
                    , [EntityIdentifier StakeKey hexC]
                    ]

        it "resolves an IRI node described before the entity and shared by two entities" $ do
            let body =
                    described nodeA "PaymentScript" hexA
                        <> entity "alice" [nodeA]
                        <> entity "bob" [nodeA]
            identifiersOf (parsed body)
                `shouldBe` Right
                    [ [EntityIdentifier PaymentScript hexA]
                    , [EntityIdentifier PaymentScript hexA]
                    ]

        it "tells two identifiers apart: the IRI selects its own node" $ do
            let body =
                    entity "alice" [nodeB]
                        <> described nodeA "PaymentScript" hexA
                        <> described nodeB "PaymentKey" hexB
            identifiersOf (parsed body)
                `shouldNotBe` Right [[EntityIdentifier PaymentScript hexA]]
            identifiersOf (parsed body)
                `shouldBe` Right [[EntityIdentifier PaymentKey hexB]]

    describe "iri-and-blank-forms-compile-equal" $ do
        let overlay :: (Text -> Text) -> [Text]
            overlay form =
                entity "alice" [form "a"]
                    <> entity "bob" [form "b", form "c"]
                    <> described (form "a") "PaymentScript" hexA
                    <> described (form "b") "PaymentKey" hexB
                    <> described (form "c") "StakeKey" hexC
            byIri :: Text -> Text
            byIri = \case
                "a" -> nodeA
                "b" -> nodeB
                _ -> nodeC
            byBlank :: Text -> Text
            byBlank = blank

        it "gives the same statements and the same entities as the blank node form" $ do
            results <- (,) <$> compiled (overlay byIri) <*> compiled (overlay byBlank)
            case results of
                (Right iriForm, Right blankForm) -> do
                    overlayTriples iriForm `shouldSatisfy` ((> 3) . length)
                    overlayTriples iriForm
                        `shouldSatisfy` sameStatements (overlayTriples blankForm)
                    overlayEntities iriForm `shouldBe` overlayEntities blankForm
                    overlayEntities iriForm `shouldSatisfy` (/= "")
                (a, b) -> expectationFailure (show (either show (const "ok") a, either show (const "ok") b))

        it "gives the same overlay when the forms are mixed within one entity" $ do
            let mixed :: (Text -> Text) -> [Text]
                mixed form =
                    entity "alice" [form "a", blank "m"]
                        <> described (form "a") "PaymentScript" hexA
                        <> described (blank "m") "PaymentKey" hexB
            results <- (,) <$> compiled (mixed byIri) <*> compiled (mixed byBlank)
            case results of
                (Right iriForm, Right blankForm) -> do
                    overlayTriples iriForm
                        `shouldSatisfy` sameStatements (overlayTriples blankForm)
                    overlayEntities iriForm `shouldBe` overlayEntities blankForm
                (a, b) -> expectationFailure (show (either show (const "ok") a, either show (const "ok") b))

        it "gives the same overlay whatever the labels or the order of the references, when the label order and the IRI order disagree" $ do
            let identifiers = [("z", hexA), ("a", hexB), ("m", hexC)]
                overlayOf spell order =
                    entity "alice" [spell label | (label, _) <- order]
                        <> concat
                            [ described (spell label) "PaymentKey" hex
                            | (label, hex) <- order
                            ]
                spellAsIri label = iri "PaymentKey" (fromMaybe "" (lookup label identifiers))
                spellings =
                    [ (spell, order)
                    | spell <- [blank, spellAsIri]
                    , order <- [identifiers, reverse identifiers]
                    ]
            results <- traverse (compiled . uncurry overlayOf) spellings
            case sequence results of
                Right overlays@(first : _) -> do
                    overlayEntities first `shouldSatisfy` (/= "")
                    forM_ overlays $ \compiledOverlay -> do
                        overlayEntities compiledOverlay `shouldBe` overlayEntities first
                        overlayTriples compiledOverlay `shouldSatisfy` sameStatements (overlayTriples first)
                Right [] -> expectationFailure "no overlay compiled"
                Left refusal -> expectationFailure (Text.unpack (renderPackageRefusal refusal))

        it "the comparison tells overlays apart: another identifier gives other statements" $ do
            let other =
                    entity "alice" [nodeC]
                        <> described nodeC "StakeKey" hexC
                one =
                    entity "alice" [nodeA]
                        <> described nodeA "PaymentScript" hexA
            results <- (,) <$> compiled one <*> compiled other
            case results of
                (Right x, Right y) ->
                    overlayTriples x `shouldNotSatisfy'` sameStatements (overlayTriples y)
                (a, b) -> expectationFailure (show (either show (const "ok") a, either show (const "ok") b))

    describe "package-iri-overlay-examples-hold" $ do
        it "the internal-movement package, its overlay in the IRI form, loads and its examples hold" $
            withPackageCopy "internal-movement" $
                loadRuleSetPackage Nothing >=> \case
                    Left refusal -> expectationFailure (Text.unpack (renderPackageRefusal refusal))
                    Right package -> do
                        let outcomes = checkPackageExamples package
                        map outcomeExpected outcomes `shouldSatisfy` (ExpectFires `elem`)
                        map outcomeExpected outcomes `shouldSatisfy` (ExpectSilent `elem`)
                        outcomes `shouldSatisfy` examplesHold

        it "its overlay is written in the IRI form only" $
            withPackageCopy "internal-movement" $ \root -> do
                overlay <- readFile (root </> "overlay/treasury.ttl")
                overlay `shouldSatisfy` isInfixOf "<urn:cardano:id:PaymentScript:"
                overlay `shouldSatisfy` (not . isInfixOf "_:")

        it "its overlay is the source overlay, each identifier written as its IRI and nothing else" $
            withPackageCopy "internal-movement" $ \root -> do
                overlay <- Text.pack <$> readFile (root </> "overlay/treasury.ttl")
                digests <- readFile (fixturesRoot </> "internal-movement-overlay-source.sha256")
                let blankForm = Text.unpack (writeBlank overlay)
                (code, out, _) <-
                    readCreateProcessWithExitCode (shell "sha256sum") blankForm
                code `shouldBe` ExitSuccess
                takeWhile (/= ' ') out `shouldBe` takeWhile (/= ' ') digests

        it "every other file of the package is the source file byte for byte" $
            withPackageCopy "internal-movement" $ \root -> do
                digestFile <- makeAbsolute (fixturesRoot </> "internal-movement-source.sha256")
                digests <- readFile digestFile
                length (lines digests) `shouldSatisfy` (> 20)
                (code, out, err) <-
                    readCreateProcessWithExitCode
                        (shell ("cd '" <> root <> "' && sha256sum -c '" <> digestFile <> "'"))
                        ""
                (code, err) `shouldBe` (ExitSuccess, "")
                length (lines out) `shouldBe` length (lines digests)

        it "the blank node form of its overlay compiles to the same statements" $
            withPackageCopy "internal-movement" $ \root -> do
                overlay <- Text.pack <$> readFile (root </> "overlay/treasury.ttl")
                iriForm <- compileBytes (TextEncoding.encodeUtf8 overlay)
                blankForm <- compileBytes (TextEncoding.encodeUtf8 (writeBlank overlay))
                case (iriForm, blankForm) of
                    (Right a, Right b) -> do
                        overlayTriples a `shouldSatisfy` ((> 20) . length)
                        overlayTriples a `shouldSatisfy` sameStatements (overlayTriples b)
                        overlayEntities a `shouldBe` overlayEntities b
                    (a, b) -> expectationFailure (show (either show (const "ok") a, either show (const "ok") b))

        it "the examples need the overlay: an overlay naming other scripts changes their outcome" $
            withPackageCopy "internal-movement" $ \root -> do
                let overlayPath = root </> "overlay/treasury.ttl"
                overlay <- TextIO.readFile overlayPath
                TextIO.writeFile overlayPath
                    $ Text.replace "5fbb3e5295c211c7595ddd23db2e0a0833131e0681cc7ea800f85d34" (hex28 '1')
                        . Text.replace "46746c64151c3733e6de91585785841a2d53422d2ee94ec51a3bbcb4" (hex28 '2')
                    $ overlay
                loadRuleSetPackage Nothing root >>= \case
                    Left refusal -> expectationFailure (Text.unpack (renderPackageRefusal refusal))
                    Right package ->
                        checkPackageExamples package `shouldNotSatisfy'` examplesHold

    describe "no-silent-identifier-drop" $ do
        let refused object expected = do
                let body = entity "alice" [object]
                refusedNaming [expected] (parsed body)
                (messageOf (parsed body) >>= lacksClaim) `shouldBe` Right ()
                lineOf (parsed body) `shouldBe` Right (bodyLine 0)
            lacksClaim message
                | noEmptyClaim `Text.isInfixOf` message = Left "claims no identifiers"
                | otherwise = Right ()

        it "a prefixed name object is refused naming it" $
            refused "ex:thing" "ex:thing"

        it "a string literal object is refused naming it" $
            refused "\"abc\"" "\"abc\""

        it "an integer object is refused naming it" $
            refused "42" "42"

        it "a string literal containing a quote is refused naming it as written" $
            refused "\"a\\\"b\"" "\"a\\\"b\""

        it "a blank identifier beside a string literal is refused, the literal is not dropped" $ do
            let body =
                    entity "alice" [blank "a", "\"dropped\""]
                        <> described (blank "a") "PaymentScript" hexA
            refusedNaming ["\"dropped\""] (parsed body)

        it "an IRI identifier beside a prefixed name is refused, the name is not dropped" $ do
            let body =
                    entity "alice" [nodeA, "ex:dropped"]
                        <> described nodeA "PaymentScript" hexA
            refusedNaming ["ex:dropped"] (parsed body)

        it "an entity whose only identifier is an IRI is never said to have none" $ do
            let body = entity "alice" [nodeA]
            (messageOf (parsed body) >>= \m -> if noEmptyClaim `Text.isInfixOf` m then Left (Text.unpack m) else Right ())
                `shouldBe` Right ()
            refusedNaming [nodeA] (parsed body)

        it "an entity with no identifier triple is told so, as before" $
            parsed (take 2 (entity "alice" []) <> ["  cardano:note \"x\" ."])
                `shouldBe` Left
                    ( ParserError
                        "<in-memory>"
                        (bodyLine 0)
                        "entity :alice has no 'cardano:hasIdentifier' triples"
                    )

    describe "unknown-iri-identifier-refused" $ do
        it "an IRI no subject describes is refused naming the IRI" $ do
            let body = entity "alice" [nodeA]
            refusedNaming [nodeA `without` "<>"] (parsed body)
            lineOf (parsed body) `shouldBe` Right (bodyLine 0)

        it "an IRI described but not typed cardano:Identifier is refused naming the IRI" $ do
            let body =
                    entity "alice" [nodeA]
                        <> [ nodeA <> " cardano:leafType \"PaymentScript\" ;"
                           , "  cardano:bytesHex \"" <> hexA <> "\" ."
                           ]
            refusedNaming [nodeA `without` "<>"] (parsed body)
            lineOf (parsed body) `shouldBe` Right (bodyLine 3)

        it "an IRI without a leafType is refused naming the IRI" $ do
            let body =
                    entity "alice" [nodeA]
                        <> [ nodeA <> " a cardano:Identifier ;"
                           , "  cardano:bytesHex \"" <> hexA <> "\" ."
                           ]
            refusedNaming [nodeA `without` "<>", "leafType"] (parsed body)

        it "an IRI without a bytesHex is refused naming the IRI" $ do
            let body =
                    entity "alice" [nodeA]
                        <> [ nodeA <> " a cardano:Identifier ;"
                           , "  cardano:leafType \"PaymentScript\" ."
                           ]
            refusedNaming [nodeA `without` "<>", "bytesHex"] (parsed body)

        it "an IRI with two bytesHex is refused naming the IRI" $ do
            let body =
                    entity "alice" [nodeA]
                        <> described nodeA "PaymentScript" hexA
                        <> ["", nodeA <> " cardano:bytesHex \"" <> hexA <> "\" ."]
            refusedNaming [nodeA `without` "<>", "bytesHex"] (parsed body)

        it "an IRI whose leafType is not a leaf type is refused naming the IRI" $ do
            let unknown = iri "Nonsense" hexA
                body = entity "alice" [unknown] <> described unknown "Nonsense" hexA
            refusedNaming [unknown `without` "<>", "Nonsense"] (parsed body)

    describe "iri-identifier-must-be-canonical" $ do
        let wrong =
                [ ("the bytes are not the bytesHex literal", iri "PaymentScript" hexB, "PaymentScript", hexA)
                , ("the leaf type is not the leafType literal", iri "PaymentKey" hexA, "PaymentScript", hexA)
                , ("the hex is written in upper case", iri "PaymentScript" (Text.toUpper hexA), "PaymentScript", hexA)
                , ("the IRI has no bytes", "<urn:cardano:id:PaymentScript>", "PaymentScript", hexA)
                , ("the IRI is not a urn:cardano:id IRI", "<https://example.com/id/" <> hexA <> ">", "PaymentScript", hexA)
                ]
            expectedIri = without (iri "PaymentScript" hexA) "<>"
            asWritten written message
                | namesAsWritten written expectedIri message = Right ()
                | otherwise = Left ("does not name the IRI as written: " <> Text.unpack message)

        forM_ wrong $ \(why, reference, leaf, hex) ->
            it ("is refused naming the IRI and the expected IRI when " <> Text.unpack why) $ do
                let body = entity "alice" [reference] <> described reference leaf hex
                (messageOf (parsed body) >>= asWritten (reference `without` "<>"))
                    `shouldBe` Right ()
                lineOf (parsed body) `shouldBe` Right (bodyLine 3)

        it "is refused on the file path the loaders take" $
            withSystemTempDirectory "iri-identifier" $ \dir -> do
                let reference = iri "PaymentScript" hexB
                    path = dir </> "rules.ttl"
                    body = entity "alice" [reference] <> described reference "PaymentScript" hexA
                BS.writeFile path (document body)
                loadRulesFile path >>= \case
                    Left (ParserError file line message) -> do
                        file `shouldBe` path
                        line `shouldBe` bodyLine 3
                        message `shouldSatisfy` namesAsWritten (reference `without` "<>") expectedIri
                    other -> expectationFailure ("expected a parser error, got " <> either show (const "a load") other)

        it "is refused when the overlay of a package is compiled" $ do
            let reference = iri "PaymentScript" hexB
                body = entity "alice" [reference] <> described reference "PaymentScript" hexA
            compiled body >>= \case
                Left refusal -> do
                    let text = renderPackageRefusal refusal
                    text `shouldSatisfy` namesAsWritten (reference `without` "<>") expectedIri
                Right _ -> expectationFailure "the overlay was accepted"

        it "the check on the refusal tells the IRI as written from the expected IRI it is a prefix of" $ do
            let written = "urn:cardano:id:PaymentScript"
                expected = "urn:cardano:id:PaymentScript:" <> hexA
            namesAsWritten written expected ("expected <" <> expected <> ">")
                `shouldBe` False
            namesAsWritten
                written
                expected
                ("<" <> written <> "> expected <" <> expected <> ">")
                `shouldBe` True
            namesAsWritten written expected ("<" <> written <> ">")
                `shouldBe` False

        it "accepts the canonical IRI beside the refused ones, so the check is not a blanket refusal" $
            identifiersOf (parsed (entity "alice" [nodeA] <> described nodeA "PaymentScript" hexA))
                `shouldBe` Right [[EntityIdentifier PaymentScript hexA]]

    describe "blank-node-form-unchanged" $ do
        let bnode = blank "b"
        it "an unknown blank node is refused as before" $
            parsed (entity "alice" [bnode])
                `shouldBe` Left
                    ( ParserError
                        "<in-memory>"
                        1
                        "entity :alice references unknown blank node _:b"
                    )
        it "an untyped blank node is refused as before" $
            parsed
                ( entity "alice" [bnode]
                    <> [ "_:b cardano:leafType \"PaymentScript\" ;"
                       , "  cardano:bytesHex \"" <> hexA <> "\" ."
                       ]
                )
                `shouldBe` Left
                    ( ParserError
                        "<in-memory>"
                        (bodyLine 3)
                        "blank node _:b (referenced by :alice) is not typed 'cardano:Identifier'"
                    )
        it "a blank node without a leafType is refused as before" $
            parsed
                ( entity "alice" [bnode]
                    <> ["_:b a cardano:Identifier ;", "  cardano:bytesHex \"" <> hexA <> "\" ."]
                )
                `shouldBe` Left
                    ( ParserError
                        "<in-memory>"
                        (bodyLine 3)
                        "blank node _:b is missing required 'cardano:leafType' triple"
                    )
        it "a blank node with two bytesHex is refused as before" $
            parsed
                ( entity "alice" [bnode]
                    <> described bnode "PaymentScript" hexA
                    <> [bnode <> " cardano:bytesHex \"" <> hexB <> "\" ."]
                )
                `shouldBe` Left
                    ( ParserError
                        "<in-memory>"
                        (bodyLine 3)
                        "blank node _:b has multiple 'cardano:bytesHex' triples"
                    )
        it "a blank node with an unknown leaf type is refused as before" $
            parsed (entity "alice" [bnode] <> described bnode "Nonsense" hexA)
                `shouldBe` Left
                    ( ParserError
                        "<in-memory>"
                        (bodyLine 3)
                        "blank node _:b has unknown cardano:leafType literal: \"Nonsense\""
                    )

    describe "overlay-docs" $ do
        let sectionBlocks = fencedBlocks . overlaySection . Text.pack <$> readFile page
            asBytes = TextEncoding.encodeUtf8
        it "every overlay the overlay section shows as accepted loads" $ do
            blocks <- plainOverlays <$> sectionBlocks
            length blocks `shouldSatisfy` (>= 2)
            results <- traverse (compileBytes . asBytes) blocks
            forM_ (zip blocks results) $ \(block, result) ->
                either
                    (\refusal -> expectationFailure (Text.unpack block <> "\n" <> Text.unpack (renderPackageRefusal refusal)))
                    (const (pure ()))
                    result
        it "the overlay section shows the same overlay with blank node identifiers and with IRI identifiers, and the two compile alike" $ do
            blocks <- plainOverlays <$> sectionBlocks
            let writtenWith kind =
                    [ block
                    | block <- blocks
                    , let objects = identifierObjects (asBytes block)
                    , not (null objects)
                    , all kind objects
                    ]
            case (writtenWith isBlankTerm, writtenWith isIriTerm) of
                (blankBlock : _, iriBlock : _) -> do
                    blankForm <- compileBytes (asBytes blankBlock)
                    iriForm <- compileBytes (asBytes iriBlock)
                    case (blankForm, iriForm) of
                        (Right a, Right b) -> do
                            overlayTriples a `shouldSatisfy` ((> 3) . length)
                            overlayTriples a `shouldSatisfy` sameStatements (overlayTriples b)
                            overlayEntities a `shouldBe` overlayEntities b
                        _ -> expectationFailure "an overlay of the section does not load"
                _ -> expectationFailure "the section does not show both a blank node form and an IRI form"
        it "every refusal the overlay section shows is the line the loader prints for the overlay above it" $ do
            pairs <- refusedOverlays <$> sectionBlocks
            length pairs `shouldSatisfy` (>= 4)
            forM_ pairs $ \(block, shown) ->
                compileBytes (asBytes block) >>= \case
                    Left refusal -> renderPackageRefusal refusal `shouldBe` shown
                    Right _ -> expectationFailure ("the overlay was accepted:\n" <> Text.unpack block)
        it "the refusals shown cover an undescribed IRI, a malformed node, a non-canonical IRI and an object that is not a reference" $ do
            shown <- map snd . refusedOverlays <$> sectionBlocks
            let covered phrases = any (\text -> any (`Text.isInfixOf` text) phrases) shown
            covered ["references unknown identifier"] `shouldBe` True
            covered ["is not typed", "is missing required", "has multiple"] `shouldBe` True
            covered ["is not the canonical IRI"] `shouldBe` True
            covered ["neither a blank node nor an IRI reference"] `shouldBe` True
  where
    without text chars = Text.filter (`notElem` Text.unpack chars) text
    shouldNotSatisfy' x p = x `shouldSatisfy` (not . p)

-- | An overlay with each IRI identifier written back as the blank node of its hex.
writeBlank :: Text -> Text
writeBlank = Text.unlines . map (rewrite "<urn:cardano:id:PaymentScript:" ">" "_:ps_") . Text.lines
  where
    rewrite open close replacement line =
        case Text.breakOn open line of
            (before, rest)
                | Text.null rest -> line
                | otherwise ->
                    let afterOpen = Text.drop (Text.length open) rest
                        (digest, after) = Text.breakOn close afterOpen
                     in rewrite open close replacement (before <> replacement <> digest <> Text.drop (Text.length close) after)
