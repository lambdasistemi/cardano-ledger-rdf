{- |
Module      : Cardano.Tx.Shacl.Turtle
Description : Reader for the Turtle that shape files and data graphs use
License     : Apache-2.0

The grammar read here is this part of Turtle; anything outside it is
refused with the file and line.

@
document    ::= statement*
statement   ::= directive | triples \'.\'
directive   ::= \'\@prefix\' PNAME_NS IRIREF \'.\'
              | \'PREFIX\' PNAME_NS IRIREF
              | \'\@base\' IRIREF \'.\'
triples     ::= subject predicates
              | propertyList predicates?
subject     ::= iri | BLANK_NODE_LABEL | \'[\' \']\'
predicates  ::= verb objects (\';\' (verb objects)?)*
verb        ::= \'a\' | iri
objects     ::= object (\',\' object)*
object      ::= iri | BLANK_NODE_LABEL | \'[\' \']\' | propertyList | literal
propertyList ::= \'[\' predicates \']\'
iri         ::= IRIREF | prefixedName
literal     ::= string (LANGTAG | \'^^\' iri)?
              | INTEGER | DECIMAL | \'true\' | \'false\'
string      ::= short or triple-quoted, with \" or \'
@

Comments run from @#@ to the end of the line. Escapes are those of
Turtle, including @\\u@ and @\\U@. A relative IRI needs an earlier
@\@base@ and is resolved as RFC 3986 says.
-}
module Cardano.Tx.Shacl.Turtle (
    readTurtleGraph,
    parseTurtle,
) where

import Cardano.Tx.Shacl.Bounds (Bound (..), Limits (..))
import Cardano.Tx.Shacl.Iri (resolveIri)
import Cardano.Tx.Shacl.Lexical
import Cardano.Tx.Shacl.Rdf
import Cardano.Tx.Shacl.Refusal
import Control.Monad (when)
import Data.ByteString (ByteString)
import Data.ByteString qualified as ByteString
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (catMaybes)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding (decodeUtf8')
import Text.Megaparsec

{- | Reads a Turtle document. The path is used only to name the document
in a refusal.
-}
readTurtleGraph ::
    Limits -> FilePath -> ByteString -> Either Refusal Graph
readTurtleGraph limits path bytes =
    graphFromList . map fst <$> parseTurtle limits path bytes

{- | Reads a Turtle document into its statements, each with the line it
is written on. Blank nodes written @_:x@ are labelled @x@; anonymous ones
get labels no written label of the document has.
-}
parseTurtle ::
    Limits -> FilePath -> ByteString -> Either Refusal [(Triple, Int)]
parseTurtle limits path bytes = do
    when (ByteString.length bytes > maxInputBytes limits) $
        refuse Nothing (LimitExceeded InputBytes)
    text <-
        either
            (const (refuse Nothing (Invalid "not valid UTF-8")))
            Right
            (decodeUtf8' bytes)
    statements <-
        case runLexical (many (statement room)) text of
            Right parsed -> Right parsed
            Left (line, problem) ->
                refuse (Just line) $ case problem of
                    Left (Complaint what) -> Invalid what
                    Left (NotSupported what) -> Unsupported what
                    Left TooDeep -> LimitExceeded NestingDepth
                    Right what -> Invalid what
    elaborate path statements
  where
    room = maxNestingDepth limits
    refuse line reason = Left (Refusal reason (Just path) line)

-- Syntax -------------------------------------------------------------

data Name = Full Text | Prefixed Text Text

data Node
    = Named Name
    | Labelled Text
    | PropertyList [Property]
    | Literal' Text Datatype

data Datatype = Plain Text | Tagged Text | Typed Name

data Property = Property Int Name Node

data Statement
    = PrefixDirective Int Text Text
    | BaseDirective Int Text
    | Triples Int Node [Property]

lineNumber :: Parser Int
lineNumber = unPos . sourceLine <$> getSourcePos

-- | A statement, with room for that many nested property lists.
statement :: Int -> Parser Statement
statement room =
    choice
        [ lineNumber >>= \line ->
            symbol "@prefix" *> prefixDirective line <* symbol "."
        , BaseDirective
            <$> lineNumber
            <*> (symbol "@base" *> iriRef <* symbol ".")
        , lineNumber >>= \line ->
            keywordCI "PREFIX" *> prefixDirective line
        , keywordCI "BASE" *> unsupported "BASE"
        , triples room <* symbol "."
        ]
  where
    prefixDirective line = do
        (prefix, local) <- prefixedName
        if Text.null local
            then PrefixDirective line prefix <$> iriRef
            else fail "a prefix declaration ends in ':'"

triples :: Int -> Parser Statement
triples room = do
    line <- lineNumber
    subject <- node room
    case subject of
        Literal' _ _ -> fail "a literal cannot be a subject"
        PropertyList properties@(_ : _) ->
            Triples line (PropertyList properties)
                <$> option [] (predicates room)
        _ -> Triples line subject <$> predicates room

predicates :: Int -> Parser [Property]
predicates room = do
    first <- objects
    rest <- many (symbol ";" *> optional objects)
    pure (concat (first : catMaybes rest))
  where
    objects = do
        predicate <- Named (Full rdfTypeIri) <$ keyword "a" <|> Named <$> name
        case predicate of
            Named verb ->
                sepBy1
                    (flip Property verb <$> lineNumber <*> node room)
                    (symbol ",")
            _ -> fail "a predicate is an IRI"
    rdfTypeIri = case rdfType of
        Iri iri -> iri
        _ -> ""

name :: Parser Name
name = Full <$> iriRef <|> uncurry Prefixed <$> prefixedName

node :: Int -> Parser Node
node room =
    choice
        [ symbol "(" *> unsupported "RDF collection"
        , Labelled <$> blankLabel
        , PropertyList <$> (symbol "[" *> inside <* symbol "]")
        , quoted
        , (\(lexical, datatype) -> Literal' lexical (Plain datatype))
            <$> numericLiteral
        , Literal' "true" (Plain (xsd "boolean")) <$ keyword "true"
        , Literal' "false" (Plain (xsd "boolean")) <$ keyword "false"
        , Named <$> name
        ]
  where
    inside
        | room <= 0 = customFailure TooDeep
        | otherwise = option [] (predicates (room - 1))
    quoted = do
        lexical <- stringLiteral
        Literal' lexical
            <$> choice
                [ Tagged <$> languageTag
                , Typed <$> (symbol "^^" *> name)
                , pure (Plain (xsd "string"))
                ]

unsupported :: Text -> Parser a
unsupported = customFailure . NotSupported

-- Elaboration --------------------------------------------------------

data Scope = Scope
    { base :: Maybe Text
    , prefixes :: Map Text Text
    , anonymous :: Int
    , fresh :: Text
    -- ^ the start of labels no written one has
    , emitted :: [(Triple, Int)]
    -- ^ in reverse
    }

elaborate :: FilePath -> [Statement] -> Either Refusal [(Triple, Int)]
elaborate path statements =
    go (Scope Nothing Map.empty 0 unused []) statements
  where
    unused =
        until
            (\start -> not (any (start `Text.isPrefixOf`) labels))
            (<> "x")
            "anon"
    labels = concatMap inStatement statements
    inStatement = \case
        Triples _ subject properties ->
            inNode subject <> concatMap inProperty properties
        _ -> []
    inProperty (Property _ _ object) = inNode object
    inNode = \case
        Labelled given -> [given]
        PropertyList properties -> concatMap inProperty properties
        _ -> []

    go scope [] = Right (reverse (emitted scope))
    go scope (next : rest) = do
        after <- step scope next
        go after rest

    step scope = \case
        PrefixDirective line prefix iri -> do
            full <- absolute line scope iri
            pure scope{prefixes = Map.insert prefix full (prefixes scope)}
        BaseDirective line iri -> do
            full <- absolute line scope iri
            pure scope{base = Just full}
        Triples line subject properties -> do
            (term, scoped) <- resolve line scope subject
            foldProperties term scoped properties

    foldProperties _ scope [] = Right scope
    foldProperties subject scope (Property line verb object : rest) = do
        predicate <- expand line scope verb
        (term, scoped) <- resolve line scope object
        foldProperties
            subject
            scoped
                { emitted =
                    (Triple subject (Iri predicate) term, line)
                        : emitted scoped
                }
            rest

    resolve line scope = \case
        Named written -> (,scope) . Iri <$> expand line scope written
        Labelled written -> Right (Blank written, scope)
        PropertyList properties -> do
            let node' =
                    Blank (fresh scope <> Text.pack (show (anonymous scope)))
            scoped <-
                foldProperties
                    node'
                    scope{anonymous = anonymous scope + 1}
                    properties
            pure (node', scoped)
        Literal' lexical datatype -> do
            term <- case datatype of
                Plain iri -> Right (Literal lexical iri Nothing)
                Tagged tag ->
                    Right (Literal lexical rdfLangString (Just tag))
                Typed written -> do
                    iri <- expand line scope written
                    pure (Literal lexical iri Nothing)
            pure (Lit term, scope)

    expand line scope = \case
        Full iri -> absolute line scope iri
        Prefixed prefix local ->
            case Map.lookup prefix (prefixes scope) of
                Just namespace -> Right (namespace <> local)
                Nothing ->
                    invalid line ("undeclared prefix " <> prefix <> ":")

    absolute line scope iri =
        maybe
            ( invalid
                line
                ("relative IRI <" <> iri <> "> without @base")
            )
            Right
            (resolveIri (base scope) iri)

    invalid line what =
        Left
            ( Refusal
                (Invalid what)
                (Just path)
                (Just line)
            )
