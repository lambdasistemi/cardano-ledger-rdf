{- |
Module      : Cardano.Tx.View.TurtleSpec
Description : Reader coverage for the [] anonymous-bnode shorthand (#61).
License     : Apache-2.0

Regression coverage for issue #61 bug 2: the in-repo Turtle reader
behind 'Cardano.Tx.View.renderView' must accept the W3C Turtle §2.6
blank-node-property-list forms — @[] predicateObjectList .@ and the
inline @[ predicateObjectList ] .@ — because the rules overlay emitter
writes off-chain attestations as @[] a treasury:Attestation ; … .@.
Before the fix the reader rejected the leading @[@ with
@malformed Turtle graph: unexpected character: [@, which broke
@tx-graph --rules … | tx-view@.

The reader is a hidden library module, so the regression is exercised
through the public 'renderView' surface — the same entry point
@tx-view@ uses — rather than by importing the parser directly.
-}
module Cardano.Tx.View.TurtleSpec (spec) where

import Data.ByteString (ByteString)
import Data.ByteString.Char8 qualified as BS8
import Data.Text (Text)
import Data.Text qualified as Text
import Test.Hspec (
    Spec,
    describe,
    expectationFailure,
    it,
    shouldBe,
    shouldSatisfy,
 )
import Test.QuickCheck (
    Gen,
    arbitrary,
    elements,
    forAll,
    frequency,
    listOf,
    property,
    (===),
 )

import Cardano.Tx.Graph.Emit qualified as Emit
import Cardano.Tx.View (
    ViewName (CliTree),
    renderView,
 )
import Cardano.Tx.View.Turtle qualified as Reader

spec :: Spec
spec =
    describe
        ( "Cardano.Tx.View — [] blank-node-property-list reader "
            <> "(#61 bug 2)"
        )
        $ do
            it
                ( "accepts the [] a treasury:Attestation ; … . block the "
                    <> "overlay emitter produces"
                )
                $ shouldParse attestationTtl

            it
                ( "accepts two [] blocks in one document (distinct "
                    <> "anonymous subjects, no collision)"
                )
                $ shouldParse twoAttestationsTtl

            it "accepts the inline [ predicateObjectList ] . form" $
                shouldParse inlineBracketTtl

            it
                ( "still rejects a stray ] with no opening bracket "
                    <> "(the reader did not turn permissive)"
                )
                $ renderView CliTree Nothing strayCloseTtl `shouldSatisfy` isLeft

            escapedLiteralSpec

----------------------------------------------------------------------
-- Escaped string literals (#131)
----------------------------------------------------------------------

{- | A literal the emitter wrote with @escapeTurtleString@ must read
back as the text it was written from.
-}
escapedLiteralSpec :: Spec
escapedLiteralSpec =
    describe "escaped string literals (#131)" $ do
        it
            ( "escaped-quote-read: the literal of a mismatched-datum "
                <> "graph reads as the unescaped string"
            )
            $ literalOf decodeErrorTtl
                `shouldBe` Right (Just "BlueprintDataTypeMismatch \"bytes\"")

        it "escaped-quote-read: a plain literal still reads as before" $
            literalOf plainTtl `shouldBe` Right (Just "plain text")

        it "every-echar-read: each Turtle 1.1 ECHAR reads as its character" $
            mapM_
                ( \(escape, character) ->
                    (escape, literalOf (literalTtl ("a" <> escape <> "b")))
                        `shouldBe` ( escape
                                   , Right (Just (Text.pack ['a', character, 'b']))
                                   )
                )
                echars

        it
            ( "emitter-round-trip: the emitter's escaping read back "
                <> "is the original string"
            )
            $ property
            $ forAll literalText
            $ \original ->
                literalOf (emitted original) === Right (Just original)

        it
            ( "bad-escape-refused: a backslash before any other "
                <> "character is refused, naming the escape"
            )
            $ mapM_
                ( \bad -> case literalOf (literalTtl ("a" <> bad <> "b")) of
                    Left err ->
                        err `shouldSatisfy` Text.isInfixOf (Text.take 2 bad)
                    Right got ->
                        expectationFailure
                            ( "expected a refusal of "
                                <> Text.unpack bad
                                <> ", read "
                                <> show got
                            )
                )
                ["\\q", "\\u0041", "\\x", "\\0", "\\ ", "\\."]

        it
            ( "bad-escape-refused: a graph ending right after a "
                <> "backslash is refused, the message showing where it stopped"
            )
            $ literalOf (mkTtl [":subject cardano:decodeError \"abc\\"])
                `shouldSatisfy` either ("abc\\" `Text.isInfixOf`) (const False)

        it
            ( "bad-escape-refused: an escape that swallows the "
                <> "statement's terminator is refused, naming it"
            )
            $ literalOf (mkTtl [":subject cardano:decodeError \"abc\\."])
                `shouldSatisfy` either ("\\." `Text.isInfixOf`) (const False)

        it "bad-escape-refused: an unterminated literal is still refused" $
            literalOf (mkTtl [":subject cardano:decodeError \"abc ."])
                `shouldSatisfy` isLeft

-- | The Turtle 1.1 @ECHAR@ escapes and the characters they stand for.
echars :: [(Text, Char)]
echars =
    [ ("\\t", '\t')
    , ("\\b", '\b')
    , ("\\n", '\n')
    , ("\\r", '\r')
    , ("\\f", '\f')
    , ("\\\"", '"')
    , ("\\'", '\'')
    , ("\\\\", '\\')
    ]

-- | Strings rich in the characters the escaping is about.
literalText :: Gen Text
literalText =
    Text.pack
        <$> listOf
            ( frequency
                [ (3, elements "\\\"'\n\r\t\b\f .;")
                , (1, arbitrary)
                ]
            )

{- | The string object of the @cardano:decodeError@ statement of a graph,
if there is one.
-}
literalOf :: ByteString -> Either Text (Maybe Text)
literalOf ttl = do
    graph <- Reader.parseTurtle ttl
    pure $
        case Reader.findFirstObject
            (Reader.SIri ":subject")
            (Reader.PIri "cardano:decodeError")
            graph of
            Just (Reader.OStringLit s) -> Just s
            _ -> Nothing

-- | A graph holding one literal, written by the emitter.
emitted :: Text -> ByteString
emitted literal =
    Emit.serialize
        Emit.Turtle
        "turtle-reader-spec"
        Emit.EmittedGraph
            { Emit.graphPrefixes = []
            , Emit.graphOverlayTurtle = ""
            , Emit.graphBody =
                [ Emit.BodySection
                    "Transaction body"
                    [ Emit.SubjectBlock
                        (Emit.SIri ":subject")
                        [
                            ( Emit.PIri "cardano:decodeError"
                            , Emit.OStringLit literal
                            )
                        ]
                    ]
                ]
            }

-- | A graph whose one literal has the given (already escaped) source text.
literalTtl :: Text -> ByteString
literalTtl source =
    mkTtl
        [":subject cardano:decodeError \"" <> Text.unpack source <> "\" ."]

-- | The graph of issue 131: the decode error of a mismatched datum.
decodeErrorTtl :: ByteString
decodeErrorTtl =
    mkTtl
        [ ":subject a cardano:Datum ;"
        , "  cardano:decodeError \"BlueprintDataTypeMismatch \\\"bytes\\\"\" ."
        ]

plainTtl :: ByteString
plainTtl = literalTtl "plain text"

----------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------

-- | Assert the canonical-Turtle reader accepts the input (no parse error).
shouldParse :: ByteString -> IO ()
shouldParse ttl = case renderView CliTree Nothing ttl of
    Right _ -> pure ()
    Left err ->
        expectationFailure
            ("expected a clean parse, got: " <> show err)

isLeft :: Either a b -> Bool
isLeft = either (const True) (const False)

----------------------------------------------------------------------
-- Fixtures
----------------------------------------------------------------------

prefixes :: [String]
prefixes =
    [ "@prefix cardano: <https://example.org/cardano#> ."
    , "@prefix treasury: <https://example.org/treasury#> ."
    , "@prefix rdfs: <http://www.w3.org/2000/01/rdf-schema#> ."
    ]

mkTtl :: [String] -> ByteString
mkTtl body = BS8.pack (unlines (prefixes <> body))

attestationTtl :: ByteString
attestationTtl =
    mkTtl
        [ "[] a treasury:Attestation ;"
        , "  rdfs:label \"Invoice INV-635\" ;"
        , "  treasury:attests :amaru.antithesis ;"
        , "  treasury:ipfs <ipfs://bafyfoo> ."
        ]

twoAttestationsTtl :: ByteString
twoAttestationsTtl =
    mkTtl
        [ "[] a treasury:Attestation ;"
        , "  rdfs:label \"first\" ."
        , ""
        , "[] a treasury:Attestation ;"
        , "  rdfs:label \"second\" ."
        ]

inlineBracketTtl :: ByteString
inlineBracketTtl =
    mkTtl ["[ a treasury:Attestation ; rdfs:label \"x\" ] ."]

strayCloseTtl :: ByteString
strayCloseTtl = mkTtl ["] a treasury:Attestation ."]
