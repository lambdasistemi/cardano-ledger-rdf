{- |
Module      : Cardano.Tx.Graph.Rules.Load.Parse.Turtle
Description : Structural Turtle parser for the operator-authored rules subset.
License     : Apache-2.0

Parses a canonical @rules.ttl@ byte blob into an in-memory
@['EntityDecl']@ list — the same shape the YAML compiler produces.
Downstream, the loader feeds the list to the existing serializer
('Cardano.Tx.Graph.Rules.Load.Emit.Overlay.emitOverlay'), which
re-emits the canonical Turtle byte stream. Authoring the same content
as YAML or as Turtle therefore produces byte-equal serializer output
— the co-equality requirement (spec SC-005).

== Subset supported (FR-003 + research R1)

In scope:

* @\@prefix \<pfx\>: \<iri\> .@ declarations.
* @\@base \<iri\> .@: relative IRIs are resolved against it. Names are
  compared by what they resolve to, escapes decoded, so a term or a node
  is the same however it is written.
* White space, comments, prefixed names, blank-node labels and language
  tags are read by the graph reader's own functions
  ("Cardano.Tx.Shacl.Lexical"), so the two readers take the same texts for
  the same names.
* Prefixed names @pfx:localname@ and full IRI references @\<iri\>@.
* Blank-node references @_:name@.
* String literals @\"…\"@ with @\\\"@ escapes only.
* Integer literals @123@, kept as written.
* Language tagged strings @\"…\"\@en@ and typed literals
  @\"…\"^^xsd:integer@ (the datatype a prefixed name or an IRI
  reference). Every literal property of an entity, but its label, is
  kept (issue 127).
* Statement terminators @.@, @;@, @,@.
* Comments @#@ to end-of-line.
* @owl:imports@ triples are recognized; following the target is
  T007's surface.

Out of scope (rejected with 'ParserError'):

* Collections @( … )@.
* Blank-node property lists @[ … ]@.
* Multiline strings @\"\"\"…\"\"\"@.
* Boolean literals @true@ / @false@.

== Pipeline

1. __Lex__ — produce a @[(Token, Int)]@ stream from the input text;
   each tuple carries the 1-based source line where the token began.
2. __Parse__ — walk tokens; recognize @\@prefix@ declarations into a
   prefix table; recognize statement runs; produce @[Triple]@.
3. __Group__ — group triples by subject.
4. __Reshape__ — find each subject typed @cardano:Entity@; follow its
   @cardano:hasIdentifier@ references (blank node or IRI) to the
   @cardano:Identifier@ subject; produce an 'EntityDecl', with every
   literal property of the entity but its label.

The operator-chosen blank-node names are discarded; the YAML
compiler's deterministic naming algorithm runs downstream when the
serializer emits the overlay, so any operator-authored Turtle is
normalized to the canonical form.

== Source-line provenance (T009)

The lexer tracks the current line as it advances through the input
and emits a 'TokLoc' wrapper carrying every 'Token' together with
its 1-based source line. Every structural error producer site uses
the offending token's line so the @tx-graph@ CLI and a future LSP
can render hyperlinked diagnostics. Errors that surface at end-of-
input (e.g. unterminated string, unterminated IRI) carry the line
where the offending token began.
-}
module Cardano.Tx.Graph.Rules.Load.Parse.Turtle (
    parseRulesTurtleText,
    parseRulesTurtleImports,
    parseRulesTurtleImportsWithFile,
    parsePackageOverlay,
    requireSeen,
) where

import Cardano.Tx.Graph.Rules.Load.Types (
    EntityDecl (..),
    EntityIdentifier (..),
    EntityLiteral (..),
    LeafType (..),
    LiteralForm (..),
    RulesLoadError (..),
 )
import Cardano.Tx.Quote (quoteText)
import Cardano.Tx.Shacl.Iri (resolveIri)
import Cardano.Tx.Shacl.Lexical (
    Parser,
    bareWord,
    blankLabel,
    iriRef,
    languageTag,
    lexPrefix,
    prefixedName,
    runLexical,
    sc,
    symbol,
 )
import Cardano.Tx.Shacl.Rdf (
    Literal (..),
    Term (..),
    Triple (..),
    rdfLangString,
    rdfType,
    xsd,
 )

import Control.Monad (forM_, when)
import Data.ByteString (ByteString)
import Data.Char (isDigit)
import Data.Either (fromRight)
import Data.List (sort)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, listToMaybe, mapMaybe)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Data.Text.Encoding.Error (lenientDecode)

{- | The placeholder file path used when the caller drives the in-memory
@parseRulesTurtleText@ / @parseRulesTurtleImports@ entry points with
no file path. The 'Cardano.Tx.Graph.Rules.Load.loadRulesFile'
entrypoint threads the real path through
'parseRulesTurtleImportsWithFile'.
-}
inMemoryFile :: FilePath
inMemoryFile = "<in-memory>"

{- | The default line for tokens whose source position has been lost
(should not happen for normal authoring — every lexer site sets a
real line). The fallback is 1 (start of document).
-}
topLevelLine :: Int
topLevelLine = 1

----------------------------------------------------------------------
-- Public entry point
----------------------------------------------------------------------

{- | Parse a @rules.ttl@ byte blob into the in-memory entity list.

Returns @Right []@ for an empty document. Otherwise:

* tokenizes the input, tracking the 1-based source line of every
  token;
* gathers @\@prefix@ declarations into a prefix table;
* parses the remaining statements into a triple set;
* groups triples by subject;
* extracts every subject typed @cardano:Entity@ into an 'EntityDecl'
  (preserving source order), resolving its
  @cardano:hasIdentifier@ references, blank node or
  @urn:cardano:id:\<leaf type\>:\<hex\>@ IRI, to the matching
  @cardano:Identifier@ subject.

Out-of-scope Turtle constructs and any structural failure surface
as 'RulesLoadError' via 'Left'.

The in-memory entry point uses @\<in-memory\>@ as the source file in
every error. For real file-path provenance, drive
'Cardano.Tx.Graph.Rules.Load.loadRulesFile' (which threads the file
path through 'parseRulesTurtleImportsWithFile').
-}
parseRulesTurtleText :: ByteString -> Either RulesLoadError [EntityDecl]
parseRulesTurtleText = fmap snd . parseRulesTurtleImports

{- | Parse a @rules.ttl@ byte blob into both the @owl:imports@ targets
(in source order) and the in-memory entity list. Used by the imports
resolver (see "Cardano.Tx.Graph.Rules.Load.Resolve.Imports") so a
single parse pass produces both the dependency edges and the
entities the DFS resolver flattens. Uses the placeholder
@\<in-memory\>@ file path — see 'parseRulesTurtleImportsWithFile'
for the file-aware variant the resolver actually calls.

Returns @Right ([], [])@ for an empty document. Each element of the
returned import list is the raw operator-authored IRI body (without
the angle brackets) — the resolver applies its own absolute / HTTPS
/ missing-file checks.

@owl:imports@ triples whose object is a prefixed name rather than a
full IRI reference are rejected with a 'ParserError' (the canonical
authoring form uses @\<relative-path.ttl\>@).
-}
parseRulesTurtleImports ::
    ByteString -> Either RulesLoadError ([Text], [EntityDecl])
parseRulesTurtleImports = parseRulesTurtleImportsWithFile inMemoryFile

{- | Variant of 'parseRulesTurtleImports' that takes the source 'FilePath'
so every 'RulesLoadError' carries real (file, line) provenance. Used
by 'Cardano.Tx.Graph.Rules.Load.Resolve.Imports.resolveImports'.
-}
parseRulesTurtleImportsWithFile ::
    FilePath ->
    ByteString ->
    Either RulesLoadError ([Text], [EntityDecl])
parseRulesTurtleImportsWithFile file =
    fmap snd . readDocument file

{- | The checks of this reader on the overlay of a rule set package: those
of 'parseRulesTurtleImportsWithFile', and every node typed
@cardano:Identifier@, referenced by an entity or not, has one
@cardano:leafType@ and one @cardano:bytesHex@, each a plain string. The same
statement written twice is one value here; a node an entity references is
also held to writing each once.

The result is every statement the checks read, as an RDF triple, as often
as it is written. The package compares them with the statements that join
the graph.
-}
parsePackageOverlay ::
    FilePath -> ByteString -> Either RulesLoadError [Triple]
parsePackageOverlay file blob = do
    (document, _) <- readDocument file blob
    requireIdentifierValues file (pdStatements document)
    pure (pdTriples document)

{- | The entity checks have their own reader. What joins the graph is what
they read: the same statements, each as often as it is written. Otherwise a
rule of the format would be judged on other statements than the graph's.
-}
requireSeen :: [Triple] -> [(Triple, Int)] -> Either Text ()
requireSeen checked written
    | sort checked == sort (map fst written) = Right ()
    | otherwise = Left $ case unread of
        (Triple node _ _, line) : _ ->
            "line "
                <> Text.pack (show line)
                <> ": the entity checks do not read the statement of "
                <> quoteText (nodeName node)
                <> " that joins the graph"
        [] ->
            "the entity checks read other statements than the ones that \
            \join the graph"
  where
    unread = filter ((`Set.notMember` seen) . fst) written
    seen = Set.fromList checked
    nodeName = \case
        Iri iri -> iri
        Blank label -> "_:" <> label
        Lit found -> literalLexical found

-- | The document, and the imports and entities it declares.
readDocument ::
    FilePath ->
    ByteString ->
    Either RulesLoadError (ParsedDocument, ([Text], [EntityDecl]))
readDocument file blob = do
    let txt = TextEncoding.decodeUtf8With lenientDecode blob
    tokens <- lexTurtle file txt
    parsed <- parseDocument file tokens
    imports <- extractOwlImports file (pdStatements parsed)
    entities <- reshapeEntities file parsed
    pure (parsed, (imports, entities))

{- | Walk the statements and extract every @owl:imports@ object as an IRI
body, as it is written: the resolver reads it as a path relative to the
importing file, and applies its own absolute / HTTPS / missing-file checks.
-}
extractOwlImports ::
    FilePath -> [Statement] -> Either RulesLoadError [Text]
extractOwlImports file = traverse step . filter isOwlImports
  where
    isOwlImports s =
        statementPredicate s == PredPrefixed "owl" "imports"
    step s = case statementWritten s of
        ObjIri iri -> Right iri
        _ ->
            Left $
                ParserError
                    file
                    (statementLine s)
                    ( "owl:imports target must be an IRI reference"
                        <> " <relative-path.ttl>; got: "
                        <> Text.pack (show (statementObject s))
                    )

----------------------------------------------------------------------
-- Token stream
----------------------------------------------------------------------

{- | Lexical tokens the Turtle subset emits. Out-of-scope tokens
(@(@, @)@, @[@, @]@, @^^@, language tags, triple-quoted strings,
boolean literals) are emitted explicitly so the structural parser
can reject them with a precise error.
-}
data Token
    = -- | @\@prefix@ directive keyword.
      TokPrefixKw
    | -- | @\@base@ directive keyword.
      TokBaseKw
    | -- | Bare identifier (e.g. @PaymentKey@) — only appears in error
      -- contexts; the canonical Turtle subset does not use them.
      TokIdent !Text
    | -- | Full IRI reference, e.g. @\<https://…\>@. The carried text is
      -- the IRI body without the angle brackets.
      TokIri !Text
    | -- | Prefixed name @pfx:local@ (empty @pfx@ ↦ default @:@).
      TokPrefixed !Text !Text
    | -- | Blank-node reference @_:name@.
      TokBnode !Text
    | -- | String literal @\"…\"@ (with @\\\"@ escapes resolved).
      TokString !Text
    | -- | Integer literal @123@, kept as written.
      TokInteger !Text
    | -- | The @a@ keyword (= @rdf:type@).
      TokA
    | -- | Statement terminator @.@.
      TokDot
    | -- | Predicate-list separator @;@.
      TokSemicolon
    | -- | Object-list separator @,@.
      TokComma
    | -- | Triple-quoted string opener (rejected).
      TokTripleQuote
    | -- | Datatype suffix @^^@ (rejected).
      TokCaretCaret
    | -- | Language tag @\@en@ (rejected).
      TokLangTag !Text
    | -- | Open paren @(@ — collection opener (rejected).
      TokLParen
    | -- | Close paren @)@ — collection closer (rejected).
      TokRParen
    | -- | Open bracket @[@ — blank-node prop-list opener (rejected).
      TokLBracket
    | -- | Close bracket @]@ — blank-node prop-list closer (rejected).
      TokRBracket
    deriving stock (Eq, Show)

{- | A token annotated with its 1-based source line. The lexer
maintains a current-line counter as it advances through the input
and stamps every emitted token; the structural parser then threads
the line through to every 'RulesLoadError' producer site.
-}
data TokLoc = TokLoc {tokLine :: !Int, tokValue :: !Token}
    deriving stock (Eq, Show)

{- | Tokenize a Turtle text blob into a 'TokLoc' stream. Returns
'Left' (a 'ParserError') on a malformed string literal or an
unterminated IRI; in those cases the error's line is the one
where the offending token began.
-}
lexTurtle :: FilePath -> Text -> Either RulesLoadError [TokLoc]
lexTurtle file = go 1
  where
    -- Walk @t@ keeping the current 1-based source line. Whitespace
    -- (including the line breaks comments produce) is consumed in
    -- step, and 'skipWhitespace' returns the updated line count.
    go :: Int -> Text -> Either RulesLoadError [TokLoc]
    go !ln t =
        let (ln', t') = skipWhitespace ln t
         in if Text.null t'
                then Right []
                else case Text.uncons t' of
                    Nothing -> Right []
                    Just (c, rest)
                        | c == '<' -> do
                            (iri, rest', ln'') <- takeIri file ln' rest
                            let (ln''', rest''') = skipWhitespace ln'' rest'
                            (TokLoc ln' (TokIri iri) :) <$> go ln''' rest'''
                        | c == '"' ->
                            if "\"\"" `Text.isPrefixOf` rest
                                then
                                    Left $
                                        ParserError
                                            file
                                            ln'
                                            "triple-quoted strings are not supported"
                                else do
                                    (lit, rest', ln'') <-
                                        takeString file ln' rest
                                    let (ln''', rest''') =
                                            skipWhitespace ln'' rest'
                                    (TokLoc ln' (TokString lit) :)
                                        <$> tagged ln''' rest'''
                        | c == '.' && not (startsDigit rest) -> do
                            let (ln'', rest'') = skipWhitespace ln' rest
                            (TokLoc ln' TokDot :) <$> go ln'' rest''
                        | c == ';' -> do
                            let (ln'', rest'') = skipWhitespace ln' rest
                            (TokLoc ln' TokSemicolon :) <$> go ln'' rest''
                        | c == ',' -> do
                            let (ln'', rest'') = skipWhitespace ln' rest
                            (TokLoc ln' TokComma :) <$> go ln'' rest''
                        | c == '(' -> do
                            let (ln'', rest'') = skipWhitespace ln' rest
                            (TokLoc ln' TokLParen :) <$> go ln'' rest''
                        | c == ')' -> do
                            let (ln'', rest'') = skipWhitespace ln' rest
                            (TokLoc ln' TokRParen :) <$> go ln'' rest''
                        | c == '[' -> do
                            let (ln'', rest'') = skipWhitespace ln' rest
                            (TokLoc ln' TokLBracket :) <$> go ln'' rest''
                        | c == ']' -> do
                            let (ln'', rest'') = skipWhitespace ln' rest
                            (TokLoc ln' TokRBracket :) <$> go ln'' rest''
                        | c == '^' && Text.isPrefixOf "^" rest -> do
                            let (ln'', rest'') =
                                    skipWhitespace ln' (Text.tail rest)
                            (TokLoc ln' TokCaretCaret :) <$> go ln'' rest''
                        | c == '@'
                        , Just (_, ln'', rest'') <-
                            lexed ln' (symbol "@prefix") t' ->
                            (TokLoc ln' TokPrefixKw :) <$> go ln'' rest''
                        | c == '@'
                        , Just (_, ln'', rest'') <-
                            lexed ln' (symbol "@base") t' ->
                            (TokLoc ln' TokBaseKw :) <$> go ln'' rest''
                        | c == '@' -> tagged ln' t'
                        | c == '_' && Text.isPrefixOf ":" rest ->
                            case lexed ln' blankLabel t' of
                                Just (name, ln'', rest'') ->
                                    (TokLoc ln' (TokBnode name) :)
                                        <$> go ln'' rest''
                                Nothing ->
                                    Left $
                                        ParserError
                                            file
                                            ln'
                                            "blank-node prefix '_:' must be followed by a label"
                        | isDigit c || (c == '-' && startsDigit rest) -> do
                            let (numTxt, rest') = spanNumber t'
                            case readInteger numTxt of
                                Just _ -> do
                                    let (ln'', rest'') =
                                            skipWhitespace ln' rest'
                                    (TokLoc ln' (TokInteger numTxt) :)
                                        <$> go ln'' rest''
                                Nothing ->
                                    Left $
                                        ParserError
                                            file
                                            ln'
                                            ( "invalid numeric literal: "
                                                <> numTxt
                                            )
                        | Just ((pfx, local), ln'', rest'') <-
                            lexed ln' prefixedName t' ->
                            (TokLoc ln' (TokPrefixed pfx local) :)
                                <$> go ln'' rest''
                        | Just (word, ln'', rest'') <-
                            lexed ln' bareWord t' ->
                            case word of
                                "a" ->
                                    (TokLoc ln' TokA :) <$> go ln'' rest''
                                _
                                    | word `elem` ["true", "false"] ->
                                        Left $
                                            ParserError
                                                file
                                                ln'
                                                "boolean literals are not supported"
                                    | otherwise ->
                                        (TokLoc ln' (TokIdent word) :)
                                            <$> go ln'' rest''
                        | otherwise ->
                            Left $
                                ParserError
                                    file
                                    ln'
                                    ( "unexpected character in Turtle input: "
                                        <> Text.pack [c]
                                    )

    -- a language tag, if the text starts with one, kept as written
    tagged :: Int -> Text -> Either RulesLoadError [TokLoc]
    tagged ln t
        | not ("@" `Text.isPrefixOf` t) = go ln t
        | Just (tag, ln', rest) <- lexed ln languageTag t =
            let written = Text.take (Text.length tag) (Text.drop 1 t)
             in (TokLoc ln (TokLangTag written) :) <$> go ln' rest
        | otherwise =
            Left $
                ParserError file ln "no language tag after '@'"

    startsDigit s = case Text.uncons s of
        Just (c, _) -> isDigit c
        Nothing -> False

{- | What one of the graph reader's terminals reads at the start of the
text, the line after it and the text left.
-}
lexed :: Int -> Parser a -> Text -> Maybe (a, Int, Text)
lexed !ln parser t = do
    (value, taken, rest) <- lexPrefix parser t
    pure (value, ln + Text.count "\n" taken, rest)

{- | Skip the white space and comments the graph reader skips, counting
lines.
-}
skipWhitespace :: Int -> Text -> (Int, Text)
skipWhitespace ln t = case lexed ln sc t of
    Just (_, ln', rest) -> (ln', rest)
    Nothing -> (ln, t)

-- | The number at the start of the text, without a final dot.
spanNumber :: Text -> (Text, Text)
spanNumber t =
    let (number, _) = Text.span isNumChar t
        body = Text.dropWhileEnd (== '.') number
     in (body, Text.drop (Text.length body) t)

-- | True for digits and the '-' / '.' that can appear inside numerics.
isNumChar :: Char -> Bool
isNumChar c = isDigit c || c == '-' || c == '.'

readInteger :: Text -> Maybe Integer
readInteger t = case reads (Text.unpack t) of
    [(n, "")] -> Just n
    _ -> Nothing

{- | Take a @\<...\>@ IRI. Returns the body without the brackets, the
remaining input, and the updated line counter (the body may contain
newlines if the IRI spans multiple lines — uncommon but tolerated).
-}
takeIri :: FilePath -> Int -> Text -> Either RulesLoadError (Text, Text, Int)
takeIri file ln t =
    let (body, rest) = Text.break (== '>') t
     in case Text.uncons rest of
            Just ('>', rest') ->
                Right (body, rest', ln + Text.count "\n" body)
            _ ->
                Left $
                    ParserError
                        file
                        ln
                        "unterminated IRI reference"

{- | Take a @\"...\"@ string literal, honoring @\\\"@ as an escaped
double quote. Returns the unescaped body, the remaining input, and
the updated line counter (string literals may span lines under the
loose grammar; this is rejected upstream for the canonical surface
but tracked here for accurate diagnostics).
-}
takeString ::
    FilePath -> Int -> Text -> Either RulesLoadError (Text, Text, Int)
takeString file startLn = go Text.empty startLn
  where
    go acc !ln t = case Text.uncons t of
        Nothing ->
            Left $
                ParserError
                    file
                    startLn
                    "unterminated string literal"
        Just ('"', rest) -> Right (acc, rest, ln)
        Just ('\\', rest) -> case Text.uncons rest of
            Just ('"', rest') -> go (acc <> "\"") ln rest'
            Just ('\\', rest') -> go (acc <> "\\") ln rest'
            _ ->
                Left $
                    ParserError
                        file
                        ln
                        "unsupported escape in string literal"
        Just ('\n', rest) -> go (Text.snoc acc '\n') (ln + 1) rest
        Just (c, rest) -> go (Text.snoc acc c) ln rest

----------------------------------------------------------------------
-- Structural parse
----------------------------------------------------------------------

{- | A parsed subject — what appears on the left of a triple. Subjects
that the structural parser does not recognize (collections, blank-node
property lists) are rejected before they reach this type.
-}
data Subject
    = -- | @pfx:local@ or @:local@ (empty pfx ↦ default).
      SubjPrefixed !Text !Text
    | -- | @\<iri\>@.
      SubjIri !Text
    | -- | @_:name@.
      SubjBnode !Text
    deriving stock (Eq, Ord, Show)

{- | A parsed predicate. The canonical surface uses either a prefixed
name or the @a@ keyword (which we treat as the special-cased predicate
'a').
-}
data Predicate
    = -- | The @a@ keyword (= @rdf:type@).
      PredA
    | -- | @pfx:local@ predicate.
      PredPrefixed !Text !Text
    | -- | @\<iri\>@ predicate (rare).
      PredIri !Text
    deriving stock (Eq, Ord, Show)

{- | The datatype of a typed literal, as written: a prefixed name or an
IRI reference.
-}
data Datatype
    = DatatypePrefixed !Text !Text
    | DatatypeIri !Text
    deriving stock (Eq, Ord, Show)

{- | A parsed object — string literal, integer, typed or language tagged
string, prefixed name, IRI, or bnode reference.
-}
data Object
    = ObjString !Text
    | -- | A bare integer, as written.
      ObjInteger !Text
    | -- | A string with a datatype.
      ObjTyped !Text !Datatype
    | -- | A string with a language tag.
      ObjLanguage !Text !Text
    | ObjPrefixed !Text !Text
    | ObjIri !Text
    | ObjBnode !Text
    deriving stock (Eq, Ord, Show)

{- | A flat triple, annotated with the 1-based source line of the
subject's first token. Lets the reshape phase surface entity-scoped
errors at the entity's declaration line.
-}
data LocTriple = LocTriple !Int !Subject !Predicate !Object
    deriving stock (Eq, Ord, Show)

-- | The base and the prefixes in force where a name is written.
data Scope = Scope
    { scopeBase :: !(Maybe Text)
    , scopePrefixes :: !(Map Text Text)
    }
    deriving stock (Eq, Show)

{- | The IRI a written one names: its escapes decoded, and a relative one
resolved against the base. Without a base a relative one is kept.
-}
fullIri :: Scope -> Text -> Text
fullIri scope written =
    fromMaybe decoded (resolveIri (scopeBase scope) decoded)
  where
    decoded =
        fromRight written $
            runLexical iriRef ("<" <> written <> ">")

{- | A triple as the reshape phase reads it: by what its names resolve to
where they are written, with the written forms the format asks about.
-}
data Statement = Statement
    { statementLine :: !Int
    , statementNode :: !Subject
    -- ^ the subject, by its resolved name
    , statementSubject :: !Subject
    -- ^ the subject as written
    , statementPredicate :: !Predicate
    , statementObject :: !Object
    -- ^ the object, by its resolved name
    , statementWritten :: !Object
    -- ^ the object as written
    }
    deriving stock (Eq, Show)

resolveTriple :: Scope -> LocTriple -> Statement
resolveTriple scope (LocTriple ln subject predicate object) =
    Statement
        ln
        (subjectNode scope subject)
        subject
        (canonicalPredicate scope predicate)
        (canonicalObject scope object)
        object

{- | The node a written subject is. A name with a prefix the document did
not declare stays as written.
-}
subjectNode :: Scope -> Subject -> Subject
subjectNode scope = \case
    SubjIri iri -> SubjIri (fullIri scope iri)
    written@(SubjPrefixed pfx local) ->
        maybe
            written
            (SubjIri . (<> local))
            (Map.lookup pfx (scopePrefixes scope))
    written -> written

{- | The RDF triple a written statement is, with the base and prefixes in
force where it is written. A statement with an undeclared prefix is none.
-}
rdfTriple :: Scope -> LocTriple -> Maybe Triple
rdfTriple scope (LocTriple _ subject predicate object) =
    Triple <$> subjectTerm <*> predicateTerm <*> objectTerm
  where
    subjectTerm = case subject of
        SubjIri iri -> full iri
        SubjPrefixed pfx local -> expand pfx local
        SubjBnode name -> Just (Blank name)
    predicateTerm = case predicate of
        PredA -> Just rdfType
        PredIri iri -> full iri
        PredPrefixed pfx local -> expand pfx local
    objectTerm = case object of
        ObjIri iri -> full iri
        ObjPrefixed pfx local -> expand pfx local
        ObjBnode name -> Just (Blank name)
        ObjString s -> typed s (xsd "string")
        ObjInteger lexical -> typed lexical (xsd "integer")
        ObjLanguage s tag ->
            Just (Lit (Literal s rdfLangString (Just (Text.toLower tag))))
        ObjTyped s datatype -> case datatype of
            DatatypeIri iri -> typed s (fullIri scope iri)
            DatatypePrefixed pfx local ->
                typed s . (<> local) =<< namespace pfx
    full = Just . Iri . fullIri scope
    expand pfx local = Iri . (<> local) <$> namespace pfx
    namespace pfx = Map.lookup pfx (scopePrefixes scope)
    typed lexical datatype = Just (Lit (Literal lexical datatype Nothing))

{- | The parsed document: the statements (in source order), and the literal
objects with their predicates and datatypes resolved where they were
written. The reshape phase consumes both. The statements are also kept as
RDF triples.
-}
data ParsedDocument = ParsedDocument
    { pdStatements :: ![Statement]
    , pdLiterals :: ![LocLiteral]
    , pdTriples :: ![Triple]
    }
    deriving stock (Eq, Show)

{- | Walk the token stream. Recognizes @\@prefix@ and @\@base@
directives at the top level; everything else is a triple block.
-}
parseDocument ::
    FilePath -> [TokLoc] -> Either RulesLoadError ParsedDocument
parseDocument file =
    go (Scope Nothing Map.empty) (ParsedDocument [] [] [])
  where
    go _ acc [] =
        Right
            acc
                { pdStatements = reverse (pdStatements acc)
                , pdLiterals = reverse (pdLiterals acc)
                , pdTriples = reverse (pdTriples acc)
                }
    go scope acc (TokLoc _ TokPrefixKw : rest) = do
        (pfx, iri, rest') <- parsePrefixDecl file rest
        let prefixes =
                Map.insert pfx (fullIri scope iri) (scopePrefixes scope)
        go scope{scopePrefixes = prefixes} acc rest'
    go scope acc (TokLoc _ TokBaseKw : rest) = do
        (iri, rest') <- parseBaseDecl file rest
        go scope{scopeBase = Just (fullIri scope iri)} acc rest'
    go scope acc toks = do
        (triples, rest) <- parseTripleBlock file toks
        let found = literalsIn scope triples
            statements = map (resolveTriple scope) triples
        go
            scope
            acc
                { pdStatements = reverse statements ++ pdStatements acc
                , pdLiterals = reverse found ++ pdLiterals acc
                , pdTriples =
                    reverse (mapMaybe (rdfTriple scope) triples)
                        ++ pdTriples acc
                }
            rest

{- | Parse a @\@prefix \<pfx\>: \<iri\> .@ directive. Returns the prefix
text (without the trailing colon), the IRI body (without the angle
brackets), and the remaining token stream.
-}
parsePrefixDecl ::
    FilePath -> [TokLoc] -> Either RulesLoadError (Text, Text, [TokLoc])
parsePrefixDecl file = \case
    TokLoc ln (TokPrefixed pfx local)
        : TokLoc _ (TokIri iri)
        : TokLoc _ TokDot
        : rest
            | Text.null local -> Right (pfx, iri, rest)
            | otherwise ->
                Left $
                    ParserError
                        file
                        ln
                        ( "@prefix declaration has unexpected local part: "
                            <> pfx
                            <> ":"
                            <> local
                        )
    other ->
        Left $
            ParserError
                file
                (firstLine other)
                ( "malformed @prefix declaration; got: "
                    <> tokenSnippet other
                )

-- | Parse a @\@base \<iri\> .@ directive.
parseBaseDecl ::
    FilePath -> [TokLoc] -> Either RulesLoadError (Text, [TokLoc])
parseBaseDecl file = \case
    TokLoc _ (TokIri iri) : TokLoc _ TokDot : rest -> Right (iri, rest)
    other ->
        Left $
            ParserError
                file
                (firstLine other)
                ( "malformed @base declaration; got: "
                    <> tokenSnippet other
                )

{- | Parse a single triple block: @S P1 O1, O2 ; P2 O3 .@. Returns the
flat located-triple list (in source order) and the remaining token
stream after the closing @.@.
-}
parseTripleBlock ::
    FilePath -> [TokLoc] -> Either RulesLoadError ([LocTriple], [TokLoc])
parseTripleBlock file toks = do
    (subj, subjLn, rest1) <- parseSubject file toks
    parsePredicateObjectList file subj subjLn [] rest1

parseSubject ::
    FilePath -> [TokLoc] -> Either RulesLoadError (Subject, Int, [TokLoc])
parseSubject file = \case
    TokLoc ln (TokPrefixed pfx local) : rest ->
        Right (SubjPrefixed pfx local, ln, rest)
    TokLoc ln (TokIri iri) : rest -> Right (SubjIri iri, ln, rest)
    TokLoc ln (TokBnode name) : rest -> Right (SubjBnode name, ln, rest)
    TokLoc ln TokLBracket : _ ->
        Left $
            ParserError
                file
                ln
                "blank-node property lists '[ ... ]' are not supported"
    TokLoc ln TokLParen : _ ->
        Left $
            ParserError
                file
                ln
                "collection syntax '( ... )' is not supported"
    other ->
        Left $
            ParserError
                file
                (firstLine other)
                ( "expected subject (prefixed name, IRI, or blank node); got: "
                    <> tokenSnippet other
                )

{- | Walk the predicate-object list of a single subject. Re-enters
itself on @;@; the closing @.@ ends the block.
-}
parsePredicateObjectList ::
    FilePath ->
    Subject ->
    Int ->
    [LocTriple] ->
    [TokLoc] ->
    Either RulesLoadError ([LocTriple], [TokLoc])
parsePredicateObjectList file subj subjLn acc toks = do
    (pred_, rest1) <- parsePredicate file toks
    (objs, rest2) <- parseObjectList file [] rest1
    let triples = [LocTriple subjLn subj pred_ o | o <- objs]
        acc' = acc ++ triples
    case rest2 of
        TokLoc _ TokSemicolon : rest3 ->
            parsePredicateObjectList file subj subjLn acc' rest3
        TokLoc _ TokDot : rest3 -> Right (acc', rest3)
        other ->
            Left $
                ParserError
                    file
                    (firstLine other)
                    ( "expected ';' or '.' after object list; got: "
                        <> tokenSnippet other
                    )

parsePredicate ::
    FilePath -> [TokLoc] -> Either RulesLoadError (Predicate, [TokLoc])
parsePredicate file = \case
    TokLoc _ TokA : rest -> Right (PredA, rest)
    TokLoc _ (TokPrefixed pfx local) : rest ->
        Right (PredPrefixed pfx local, rest)
    TokLoc _ (TokIri iri) : rest -> Right (PredIri iri, rest)
    other ->
        Left $
            ParserError
                file
                (firstLine other)
                ( "expected predicate; got: "
                    <> tokenSnippet other
                )

{- | Parse a comma-separated object list. Returns the objects in source
order plus the remaining tokens (starting at the @;@ or @.@ that
terminates the list).
-}
parseObjectList ::
    FilePath ->
    [Object] ->
    [TokLoc] ->
    Either RulesLoadError ([Object], [TokLoc])
parseObjectList file acc toks = do
    (obj, rest) <- parseObject file toks
    let acc' = acc ++ [obj]
    case rest of
        TokLoc _ TokComma : rest' -> parseObjectList file acc' rest'
        _ -> Right (acc', rest)

parseObject ::
    FilePath -> [TokLoc] -> Either RulesLoadError (Object, [TokLoc])
parseObject file = \case
    TokLoc _ (TokString lit) : TokLoc _ (TokLangTag tag) : rest ->
        Right (ObjLanguage lit tag, rest)
    TokLoc _ (TokString lit) : TokLoc _ TokCaretCaret : TokLoc _ (TokPrefixed pfx local) : rest ->
        Right (ObjTyped lit (DatatypePrefixed pfx local), rest)
    TokLoc _ (TokString lit) : TokLoc _ TokCaretCaret : TokLoc _ (TokIri iri) : rest ->
        Right (ObjTyped lit (DatatypeIri iri), rest)
    TokLoc ln (TokString lit) : TokLoc _ TokCaretCaret : _ ->
        Left $
            ParserError
                file
                ln
                ( "the datatype of a string literal must be a prefixed name "
                    <> "or an IRI reference (literal "
                    <> renderShortLiteral lit
                    <> ")"
                )
    TokLoc _ (TokString lit) : rest -> Right (ObjString lit, rest)
    TokLoc _ (TokInteger lexical) : rest -> Right (ObjInteger lexical, rest)
    TokLoc _ (TokPrefixed pfx local) : rest ->
        Right (ObjPrefixed pfx local, rest)
    TokLoc _ (TokIri iri) : rest -> Right (ObjIri iri, rest)
    TokLoc _ (TokBnode name) : rest -> Right (ObjBnode name, rest)
    TokLoc ln TokLParen : _ ->
        Left $
            ParserError
                file
                ln
                "collection syntax '( ... )' is not supported"
    TokLoc ln TokLBracket : _ ->
        Left $
            ParserError
                file
                ln
                "blank-node property lists '[ ... ]' are not supported"
    other ->
        Left $
            ParserError
                file
                (firstLine other)
                ( "expected object; got: "
                    <> tokenSnippet other
                )

----------------------------------------------------------------------
-- Reshape: triples to EntityDecl
----------------------------------------------------------------------

{- | Group the parsed located triples by subject and reshape every
@cardano:Entity@-typed subject into an 'EntityDecl'.

The transform proceeds in three phases:

1. Build a per-subject map @{Subject -> [(Predicate, Object)]}@,
   preserving source order both across subjects and within a
   subject's predicate-object list. A second map records the
   first-seen line of every subject so error messages can point
   at the subject's declaration.
2. Walk the subject map; for every subject that has an
   @a cardano:Entity@ triple, extract its @rdfs:label@ and
   @cardano:hasIdentifier@ references.
3. For every reference (blank node or IRI), look up the
   @cardano:Identifier@ subject in the same map, extract its
   @cardano:leafType@ and @cardano:bytesHex@ literals, and emit one
   'EntityIdentifier'. Any other object is refused by name; an IRI
   that is not the canonical IRI of its own literals is refused.
-}
reshapeEntities ::
    FilePath -> ParsedDocument -> Either RulesLoadError [EntityDecl]
reshapeEntities file doc =
    let statements = pdStatements doc
        groups = groupBySubject statements
        entitySubjects =
            filter (isEntitySubject groups) (subjectsInOrder statements)
     in traverse
            ( buildEntity
                file
                (pdLiterals doc)
                (subjectFirstLines statements)
                groups
            )
            entitySubjects

{- | List subjects in first-occurrence source order. The Turtle
canonical form authors each subject's full statement contiguously, so
the first-occurrence index doubles as the document order.
-}
subjectsInOrder :: [Statement] -> [Subject]
subjectsInOrder = go [] . map statementNode
  where
    go acc [] = reverse acc
    go acc (s : rest)
        | s `elem` acc = go acc rest
        | otherwise = go (s : acc) rest

groupBySubject :: [Statement] -> Map Subject [Statement]
groupBySubject = foldl' step Map.empty
  where
    step acc statement =
        Map.insertWith
            (flip (<>))
            (statementNode statement)
            [statement]
            acc

{- | Record the 1-based source line of every subject's first
appearance. Used by 'buildEntity' so entity-scoped errors point at
the entity's own line, not at the document.
-}
subjectFirstLines :: [Statement] -> Map Subject Int
subjectFirstLines = foldl' step Map.empty
  where
    step acc statement =
        Map.insertWith
            (\_new old -> old)
            (statementNode statement)
            (statementLine statement)
            acc

isEntitySubject :: Map Subject [Statement] -> Subject -> Bool
isEntitySubject m s =
    any (typedAs "Entity") (Map.findWithDefault [] s m)

-- | Whether a statement gives its subject this class of the vocabulary.
typedAs :: Text -> Statement -> Bool
typedAs name statement =
    statementPredicate statement == PredA
        && objIsPrefixed "cardano" name (statementObject statement)

predicateObjects :: [Statement] -> [(Predicate, Object)]
predicateObjects =
    map (\s -> (statementPredicate s, statementObject s))

objIsPrefixed :: Text -> Text -> Object -> Bool
objIsPrefixed pfx local (ObjPrefixed p l) = p == pfx && l == local
objIsPrefixed _ _ _ = False

{- | Build an 'EntityDecl' from a known @cardano:Entity@ subject by
locating its @rdfs:label@ and walking its @cardano:hasIdentifier@
references. The entity slug is the IRI local part for prefixed
subjects (no slugify pass — the operator authored a valid Turtle
local name). Entity-scoped errors point at the entity's first source
line, looked up via @subjectLines@.
-}
buildEntity ::
    FilePath ->
    [LocLiteral] ->
    Map Subject Int ->
    Map Subject [Statement] ->
    Subject ->
    Either RulesLoadError EntityDecl
buildEntity file literalObjects subjectLines groups subj = do
    let ln = Map.findWithDefault topLevelLine subj subjectLines
        statements = Map.findWithDefault [] subj groups
        pairs = predicateObjects statements
    -- every statement that types the entity writes a prefixed name, and
    -- the first one names it
    slugs <-
        traverse
            (subjectSlug file ln . statementSubject)
            (filter (typedAs "Entity") statements)
    slug <- case slugs of
        first : _ -> Right first
        [] -> subjectSlug file ln subj
    name <- requireLabel file ln slug pairs
    references <- collectHasIdentifiers file ln slug statements
    idents <-
        traverse
            (resolveIdentifier file ln subjectLines groups slug)
            references
    literals <- collectLiterals file ln slug subj literalObjects
    pure
        EntityDecl
            { entityName = name
            , entitySlug = slug
            , entityIdentifiers = idents
            , -- The YAML-only sugar of issues #100 and #105 stays empty:
              -- a Turtle @cardano:bech32@, @treasury:role@ or other
              -- literal is kept as it was written, in 'entityLiterals'.
              entityBech32 = Nothing
            , entityRole = Nothing
            , entityPaidVia = Nothing
            , entitySourceFile = file
            , entityLiterals = literals
            }

-- | The slug for a subject. Only prefixed-name subjects are supported.
subjectSlug ::
    FilePath -> Int -> Subject -> Either RulesLoadError Text
subjectSlug file ln = \case
    SubjPrefixed _ local
        | Text.null local ->
            Left $
                ParserError
                    file
                    ln
                    "entity subject has empty local part"
        | otherwise -> Right local
    SubjIri iri ->
        Left $
            ParserError
                file
                ln
                ( "entity subjects must use a prefixed name; got IRI: <"
                    <> iri
                    <> ">"
                )
    SubjBnode name ->
        Left $
            ParserError
                file
                ln
                ( "entity subjects must use a prefixed name; got blank node: _:"
                    <> name
                )

-- | Extract the single @rdfs:label \"…\"@ predicate from a subject's pairs.
requireLabel ::
    FilePath ->
    Int ->
    Text ->
    [(Predicate, Object)] ->
    Either RulesLoadError Text
requireLabel file ln slug pairs = case mapMaybe isLabel pairs of
    [ObjString lbl] -> Right lbl
    [object] ->
        Left $
            ParserError
                file
                ln
                ( "entity :"
                    <> slug
                    <> " has an 'rdfs:label' that is not a plain string literal: "
                    <> renderObject object
                )
    [] ->
        Left $
            ParserError
                file
                ln
                ( "entity :"
                    <> slug
                    <> " is missing the required 'rdfs:label' triple"
                )
    _ ->
        Left $
            ParserError
                file
                ln
                ( "entity :"
                    <> slug
                    <> " has multiple 'rdfs:label' triples"
                )
  where
    isLabel (PredPrefixed "rdfs" "label", object) = Just object
    isLabel _ = Nothing

{- | Collect every @cardano:hasIdentifier@ statement of the entity (in
source order), whatever its object. The resolver refuses every object that
is not a reference, so none is dropped here.
-}
collectHasIdentifiers ::
    FilePath ->
    Int ->
    Text ->
    [Statement] ->
    Either RulesLoadError [Statement]
collectHasIdentifiers file ln slug statements =
    case filter isReference statements of
        [] ->
            Left $
                ParserError
                    file
                    ln
                    ( "entity :"
                        <> slug
                        <> " has no 'cardano:hasIdentifier' triples"
                    )
        xs -> Right xs
  where
    isReference s =
        statementPredicate s
            == PredPrefixed "cardano" "hasIdentifier"

{- | The node a @cardano:hasIdentifier@ object names: a blank node, or
the IRI of the identifier.
-}
data Reference
    = BlankReference !Text
    | IriReference !Text

referenceSubject :: Reference -> Subject
referenceSubject = \case
    BlankReference name -> SubjBnode name
    IriReference iri -> SubjIri iri

-- | How diagnostics name the node, as the author wrote it.
referenceLabel :: Reference -> Text
referenceLabel = \case
    BlankReference name -> "blank node _:" <> name
    IriReference iri -> "identifier <" <> iri <> ">"

{- | Resolve a @cardano:hasIdentifier@ object into an 'EntityIdentifier'.
A blank node and an IRI are the two ways to name the
@cardano:Identifier@ subject; any other object is refused naming it as
written.
-}
resolveIdentifier ::
    FilePath ->
    Int ->
    Map Subject Int ->
    Map Subject [Statement] ->
    Text ->
    Statement ->
    Either RulesLoadError EntityIdentifier
resolveIdentifier file entityLine subjectLines groups owningSlug statement =
    case statementWritten statement of
        ObjBnode name ->
            resolve topLevelLine (BlankReference name)
        ObjIri _
            | Just iri <- objectIri (statementObject statement) ->
                resolve entityLine (IriReference iri)
        _ ->
            Left $
                ParserError
                    file
                    entityLine
                    ( "entity :"
                        <> owningSlug
                        <> " has a 'cardano:hasIdentifier' object that is"
                        <> " neither a blank node nor an IRI reference: "
                        <> renderObject (statementObject statement)
                    )
  where
    resolve unknownLine =
        resolveReference
            file
            unknownLine
            subjectLines
            groups
            owningSlug

-- | The IRI of a resolved object that was written as one.
objectIri :: Object -> Maybe Text
objectIri = \case
    ObjIri iri -> Just iri
    ObjPrefixed name local ->
        (<> local) <$> lookup name knownNamespaces
    _ -> Nothing

{- | Resolve a referenced node by looking up its own predicate-object
list. Requires the node to be typed @cardano:Identifier@ and to carry
exactly one @cardano:leafType \"…\"@ and one @cardano:bytesHex \"…\"@
pair; an IRI node must also be the canonical IRI of those two literals.
@unknownLine@ is the line given to a reference no subject describes.
-}
resolveReference ::
    FilePath ->
    Int ->
    Map Subject Int ->
    Map Subject [Statement] ->
    Text ->
    Reference ->
    Either RulesLoadError EntityIdentifier
resolveReference file unknownLine subjectLines groups owningSlug reference =
    let subject = referenceSubject reference
        label = referenceLabel reference
        nodeLine = Map.findWithDefault topLevelLine subject subjectLines
     in case predicateObjects <$> Map.lookup subject groups of
            Nothing ->
                Left $
                    ParserError
                        file
                        unknownLine
                        ( "entity :"
                            <> owningSlug
                            <> " references unknown "
                            <> label
                        )
            Just pairs -> do
                requireIdentifierType file nodeLine owningSlug label pairs
                leafTypeText <-
                    requireSingleLiteral
                        file
                        nodeLine
                        "cardano:leafType"
                        pairs
                        label
                        "leafType"
                leafType <- parseLeafType file nodeLine label leafTypeText
                bytesHex <-
                    requireSingleLiteral
                        file
                        nodeLine
                        "cardano:bytesHex"
                        pairs
                        label
                        "bytesHex"
                requireCanonicalIri file nodeLine reference leafTypeText bytesHex
                pure (EntityIdentifier leafType bytesHex)

{- | An IRI identifier is the node the transaction graph gives the same
identifier: @urn:cardano:id:\<leafType\>:\<bytesHex\>@. Any other IRI
would silently match nothing there, so it is refused.
-}
requireCanonicalIri ::
    FilePath ->
    Int ->
    Reference ->
    Text ->
    Text ->
    Either RulesLoadError ()
requireCanonicalIri file ln reference leafTypeText bytesHex =
    case reference of
        BlankReference _ -> Right ()
        IriReference iri
            | iri == expected -> Right ()
            | otherwise ->
                Left $
                    ParserError
                        file
                        ln
                        ( referenceLabel reference
                            <> " is not the canonical IRI of its"
                            <> " cardano:leafType and cardano:bytesHex;"
                            <> " expected <"
                            <> expected
                            <> ">"
                        )
  where
    expected = "urn:cardano:id:" <> leafTypeText <> ":" <> bytesHex

requireIdentifierType ::
    FilePath ->
    Int ->
    Text ->
    Text ->
    [(Predicate, Object)] ->
    Either RulesLoadError ()
requireIdentifierType file ln owningSlug label pairs =
    if any isIdentifierType pairs
        then Right ()
        else
            Left $
                ParserError
                    file
                    ln
                    ( label
                        <> " (referenced by :"
                        <> owningSlug
                        <> ") is not typed 'cardano:Identifier'"
                    )
  where
    isIdentifierType (PredA, ObjPrefixed "cardano" "Identifier") = True
    isIdentifierType _ = False

{- | Extract exactly one @cardano:\<localPart\>@ string literal from a
subject's predicate-object list. The @label@ names the subject and the
@localPart@ the predicate in diagnostics.
-}
requireSingleLiteral ::
    FilePath ->
    Int ->
    Text ->
    [(Predicate, Object)] ->
    Text ->
    Text ->
    Either RulesLoadError Text
requireSingleLiteral file ln _predLabel pairs label localPart =
    case filter (not . isPlain) (mapMaybe other pairs) of
        object : _ ->
            Left $
                ParserError
                    file
                    ln
                    ( label
                        <> " has a 'cardano:"
                        <> localPart
                        <> "' that is not a plain string literal: "
                        <> renderObject object
                    )
        [] -> case mapMaybe pick pairs of
            [lit] -> Right lit
            [] ->
                Left $
                    ParserError
                        file
                        ln
                        ( label
                            <> " is missing required 'cardano:"
                            <> localPart
                            <> "' triple"
                        )
            _ ->
                Left $
                    ParserError
                        file
                        ln
                        ( label
                            <> " has multiple 'cardano:"
                            <> localPart
                            <> "' triples"
                        )
  where
    -- every object of the field, whatever its form: a typed or a language
    -- tagged literal must not be passed over as if it were not there
    other (PredPrefixed "cardano" l, object)
        | l == localPart = Just object
    other _ = Nothing
    isPlain = \case
        ObjString _ -> True
        _ -> False
    pick (PredPrefixed "cardano" l, ObjString s)
        | l == localPart = Just s
    pick _ = Nothing

{- | Every node typed @cardano:Identifier@ has one @cardano:leafType@ and
one @cardano:bytesHex@, each a plain string.
-}
requireIdentifierValues ::
    FilePath -> [Statement] -> Either RulesLoadError ()
requireIdentifierValues file statements =
    forM_ (Map.toList (groupBySubject statements)) $ \(node, own) ->
        when (any (typedAs "Identifier") own) $
            forM_ ["leafType", "bytesHex"] $ \field ->
                let values =
                        Set.fromList
                            [ object
                            | (PredPrefixed "cardano" l, object) <-
                                predicateObjects own
                            , l == field
                            ]
                 in case Set.toList values of
                        [ObjString _] -> Right ()
                        _ ->
                            Left $
                                ParserError
                                    file
                                    (firstStatementLine own)
                                    ( "the identifier node "
                                        <> quoteText (nodeName node)
                                        <> " does not have exactly one "
                                        <> quoteText ("cardano:" <> field)
                                        <> " that is a plain string"
                                    )
  where
    firstStatementLine =
        maybe topLevelLine statementLine . listToMaybe
    nodeName = \case
        SubjIri iri -> iri
        SubjBnode name -> "_:" <> name
        SubjPrefixed pfx local -> pfx <> ":" <> local

-- | Map a leafType literal to a 'LeafType' enum. Pinned by FR-013.
parseLeafType ::
    FilePath -> Int -> Text -> Text -> Either RulesLoadError LeafType
parseLeafType file ln label = \case
    "PaymentKey" -> Right PaymentKey
    "PaymentScript" -> Right PaymentScript
    "StakeKey" -> Right StakeKey
    "StakeScript" -> Right StakeScript
    "AssetClass" -> Right AssetClass
    "Policy" -> Right Policy
    "PoolId" -> Right PoolId
    "DRepKey" -> Right DRepKey
    "DRepScript" -> Right DRepScript
    "CommitteeColdKey" -> Right CommitteeColdKey
    "CommitteeColdScript" -> Right CommitteeColdScript
    "CommitteeHotKey" -> Right CommitteeHotKey
    "CommitteeHotScript" -> Right CommitteeHotScript
    "TxId" -> Right LtTxId
    "GovActionId" -> Right LtGovActionId
    "AnchorDataHash" -> Right LtAnchorDataHash
    "VrfKeyHash" -> Right LtVrfKeyHash
    "PoolMetadataHash" -> Right LtPoolMetadataHash
    other ->
        Left $
            ParserError
                file
                ln
                ( label
                    <> " has unknown cardano:leafType literal: "
                    <> renderShortLiteral other
                )

----------------------------------------------------------------------
-- Diagnostics
----------------------------------------------------------------------

{- | Render a short, human-readable diagnostic snippet for a token list.
Used in the @got: …@ tail of structural errors.
-}
tokenSnippet :: [TokLoc] -> Text
tokenSnippet [] = "<end of input>"
tokenSnippet (t : _) = Text.pack (show (tokValue t))

-- | The 1-based source line of the first token in @toks@, or 1 if empty.
firstLine :: [TokLoc] -> Int
firstLine [] = topLevelLine
firstLine (t : _) = tokLine t

{- | Render a string literal back into its source-like @\"…\"@ form,
truncating to 32 characters for diagnostics.
-}
renderShortLiteral :: Text -> Text
renderShortLiteral t =
    let trimmed
            | Text.length t > 32 = Text.take 32 t <> "..."
            | otherwise = t
     in "\"" <> trimmed <> "\""

-- | Render a datatype the way it was written, for diagnostics.
renderDatatype :: Datatype -> Text
renderDatatype = \case
    DatatypePrefixed pfx local -> pfx <> ":" <> local
    DatatypeIri iri -> "<" <> iri <> ">"

-- | Render an object the way it was written, for diagnostics.
renderObject :: Object -> Text
renderObject = \case
    ObjString s -> "\"" <> Text.replace "\"" "\\\"" s <> "\""
    ObjInteger n -> n
    ObjTyped s datatype -> "\"" <> Text.replace "\"" "\\\"" s <> "\"^^" <> renderDatatype datatype
    ObjLanguage s tag -> "\"" <> Text.replace "\"" "\\\"" s <> "\"@" <> tag
    ObjPrefixed pfx local -> pfx <> ":" <> local
    ObjIri iri -> "<" <> iri <> ">"
    ObjBnode name -> "_:" <> name

----------------------------------------------------------------------
-- Vocabulary terms by their IRI
----------------------------------------------------------------------

{- | The vocabularies whose terms the loader reads, with the prefix name each
is known by in the parsed document.
-}
knownNamespaces :: [(Text, Text)]
knownNamespaces =
    [ ("cardano", "https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#")
    , ("rdfs", "http://www.w3.org/2000/01/rdf-schema#")
    , ("owl", "http://www.w3.org/2002/07/owl#")
    ]

rdfTypeIri :: Text
rdfTypeIri = "http://www.w3.org/1999/02/22-rdf-syntax-ns#type"

{- | The term of a known vocabulary an IRI is: the prefix name the document
parser knows the vocabulary by, and the local name.
-}
knownTerm :: Text -> Maybe (Text, Text)
knownTerm iri =
    listToMaybe
        [ (name, local)
        | (name, namespace) <- knownNamespaces
        , Just local <- [Text.stripPrefix namespace iri]
        , not (Text.null local)
        ]

{- | Predicates and objects are rewritten, as each block of the document is
read with the base and prefixes in force, to the one form the reshape phase
matches: a term of a known vocabulary is a prefixed name with the prefix
name the parser knows the vocabulary by, whatever the document wrote (a
prefixed name, a full or relative IRI, another prefix bound to the
namespace). A name written with the prefix of a known vocabulary that the
document bound to another namespace becomes an IRI, so it is not mistaken
for the term. A name with a prefix the document did not declare is left as
written.
-}
canonicalPredicate :: Scope -> Predicate -> Predicate
canonicalPredicate scope = \case
    PredA -> PredA
    PredIri iri -> fromIri (fullIri scope iri)
    written@(PredPrefixed pfx local) ->
        case Map.lookup pfx (scopePrefixes scope) of
            Nothing -> written
            Just namespace -> case fromIri (namespace <> local) of
                PredIri iri
                    | pfx `elem` map fst knownNamespaces -> PredIri iri
                PredIri _ -> written
                term -> term
  where
    fromIri iri
        | iri == rdfTypeIri = PredA
        | Just (name, local) <- knownTerm iri = PredPrefixed name local
        | otherwise = PredIri iri

canonicalObject :: Scope -> Object -> Object
canonicalObject scope = \case
    ObjIri iri ->
        let full = fullIri scope iri
         in maybe (ObjIri full) (uncurry ObjPrefixed) (knownTerm full)
    written@(ObjPrefixed pfx local) ->
        case Map.lookup pfx (scopePrefixes scope) of
            Nothing -> written
            Just namespace ->
                case knownTerm (namespace <> local) of
                    Just (name, known) -> ObjPrefixed name known
                    Nothing
                        | pfx `elem` map fst knownNamespaces ->
                            ObjIri (namespace <> local)
                        | otherwise -> written
    written -> written

----------------------------------------------------------------------
-- Literal properties
----------------------------------------------------------------------

{- | A literal object in the document: the subject it describes, whether
it is the @rdfs:label@ of that subject, and the literal with its predicate
and datatype resolved, or the name of the prefix the document had not
declared where the name is written.

A prefixed name is resolved with the binding in force where it appears, so
the literals are resolved while the document is read, before a later
@\@prefix@ declaration can rebind a prefix.
-}
data LocLiteral
    = LocLiteral !Subject !Bool !(Either Text EntityLiteral)
    deriving stock (Eq, Show)

{- | The literal objects of a block of triples, resolved through the base
and prefixes declared so far.
-}
literalsIn :: Scope -> [LocTriple] -> [LocLiteral]
literalsIn scope = mapMaybe $ \(LocTriple _ subject predicate object) ->
    fmap
        ( LocLiteral
            (subjectNode scope subject)
            (isLabel predicate object)
            . resolveLiteral predicate
        )
        (literalOf object)
  where
    isLabel predicate (ObjString _) =
        canonicalPredicate scope predicate
            == PredPrefixed "rdfs" "label"
    isLabel _ _ = False
    literalOf = \case
        ObjString s -> Just (Right (s, PlainString))
        ObjInteger n -> Just (Right (n, Datatyped (xsd "integer")))
        ObjLanguage s tag -> Just (Right (s, Language tag))
        ObjTyped s datatype ->
            Just (fmap (\iri -> (s, Datatyped iri)) (datatypeIri datatype))
        _ -> Nothing
    resolveLiteral predicate parts = do
        iri <- predicateIri predicate
        (lexical, form) <- parts
        pure (EntityLiteral iri lexical form)
    predicateIri = \case
        PredA -> Right (rdf "type")
        PredIri iri -> Right (fullIri scope iri)
        PredPrefixed pfx local -> expand pfx local
    datatypeIri = \case
        DatatypeIri iri -> Right (fullIri scope iri)
        DatatypePrefixed pfx local -> expand pfx local
    expand pfx local = case Map.lookup pfx (scopePrefixes scope) of
        Just namespace -> Right (namespace <> local)
        Nothing -> Left pfx
    rdf = ("http://www.w3.org/1999/02/22-rdf-syntax-ns#" <>)

{- | Every literal property of an entity but its label, in source order:
the predicate as an IRI, the lexical form, and the datatype or the
language tag. Objects that are not literals are not properties kept
here. A prefix the document had not declared where it was used is refused
naming it.
-}
collectLiterals ::
    FilePath ->
    Int ->
    Text ->
    Subject ->
    [LocLiteral] ->
    Either RulesLoadError [EntityLiteral]
collectLiterals file ln slug subject literals =
    traverse
        (either undeclared Right)
        [ literal
        | LocLiteral s False literal <- literals
        , s == subject
        ]
  where
    undeclared pfx =
        Left $
            ParserError
                file
                ln
                ( "entity :"
                    <> slug
                    <> " uses the prefix "
                    <> pfx
                    <> ": which the document does not declare"
                )
