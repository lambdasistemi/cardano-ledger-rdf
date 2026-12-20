{- |
Module      : Cardano.Tx.Shacl.Shapes
Description : Reads a checked rule set from shape files
License     : Apache-2.0

= Supported shapes

A shape has one or more targets, each an @sh:targetSubjectsOf@ predicate or
an @sh:targetClass@ class, and one or more @sh:sparql@ constraints; it may
carry @sh:severity@ (@sh:Violation@, @sh:Warning@ or @sh:Info@), the type
@sh:NodeShape@, @rdfs:label@ and @rdfs:comment@. A constraint has exactly one @sh:select@ and one plain
string @sh:message@, in which @{?var}@ and @{$this}@ are replaced by the
projected values; it may carry @sh:prefixes@, the type
@sh:SPARQLConstraint@ and @sh:severity@.

The severity of a result is the shape's, or @sh:Violation@. That is what
Apache Jena reports: it ignores a severity written on the constraint. So
a constraint severity is accepted only when it says the same, and refused
otherwise rather than silently ignored.

Every statement of every shape file must be part of this structure.
-}
module Cardano.Tx.Shacl.Shapes (
    ShapeSet (..),
    Shape (..),
    Constraint (..),
    Chunk (..),
    loadShapes,
) where

import Cardano.Tx.Shacl.Bounds (Bound (..), Limits (..))
import Cardano.Tx.Shacl.Iri (isAbsoluteIri)
import Cardano.Tx.Shacl.Lexical (isPrefixName)
import Cardano.Tx.Shacl.Rdf
import Cardano.Tx.Shacl.Refusal
import Cardano.Tx.Shacl.Report (Severity (..))
import Cardano.Tx.Shacl.Sparql (Query, parseQuery)
import Cardano.Tx.Shacl.Turtle (parseTurtle)
import Control.Monad (foldM, forM, unless, when)
import Data.ByteString (ByteString)
import Data.ByteString qualified as ByteString
import Data.Containers.ListUtils (nubOrd)
import Data.List (sortOn)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, isNothing)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text

-- | The shapes of a rule set, all of them checked.
newtype ShapeSet = ShapeSet [Shape]

-- | A node shape.
data Shape = Shape
    { shapeNode :: Term
    -- ^ the shape's IRI or blank node
    , shapeTargets :: [Term]
    -- ^ predicates whose subjects are focus nodes
    , shapeClasses :: [Term]
    -- ^ classes whose instances, and those of their subclasses, are focus
    -- nodes; the focus nodes of a shape are the union of its targets
    , shapeSeverity :: Severity
    -- ^ the severity of its results
    , shapeConstraints :: [Constraint]
    -- ^ its SPARQL constraints
    }

-- | A SPARQL constraint.
data Constraint = Constraint
    { constraintNode :: Term
    -- ^ the constraint's node
    , constraintQuery :: Query
    -- ^ the parsed SELECT
    , constraintMessage :: [Chunk]
    -- ^ the message template
    , constraintFile :: FilePath
    -- ^ the file the query is written in
    , constraintLine :: Int
    -- ^ the line the query starts on
    }

-- | A piece of a message template.
data Chunk
    = -- | Text copied as it is.
      Verbatim Text
    | -- | A variable, and the placeholder as written.
      Slot Text Text

data Site = Site
    { siteOrder :: Int
    , siteFile :: FilePath
    , siteLine :: Int
    }

data Statement = Statement
    { statement :: Triple
    , site :: Site
    }

data Role = ShapeNode | ConstraintNode | PrefixSet | Declaration
    deriving stock (Eq, Ord)

{- | Reads shape files, given as path and contents, into one rule set.
Any refusal refuses the whole set.
-}
loadShapes ::
    Limits -> [(FilePath, ByteString)] -> Either Refusal ShapeSet
loadShapes _ [] =
    Left (Refusal (Invalid "no shape file given") Nothing Nothing)
loadShapes limits sources = do
    let sizes =
            scanl1 (+) [ByteString.length bytes | (_, bytes) <- sources]
    mapM_
        (\(path, _) -> refuseFile path (LimitExceeded InputBytes))
        ( take 1 $
            [ source
            | (source, total) <- zip sources sizes
            , total > maxInputBytes limits
            ]
        )
    statements <-
        fmap concat $
            forM (zip [0 ..] sources) $ \(order, (path, bytes)) -> do
                parsed <- parseTurtle limits path bytes
                when (null parsed) $
                    refuseFile path (Invalid "no statement in a shape file")
                pure
                    [ Statement
                        (scoped order triple)
                        (Site order path line)
                    | (triple, line) <- parsed
                    ]
    let graph = graphFromList (map statement statements)
        roles = rolesOf statements
    checkStatements roles statements
    mapM_
        (\(node, at) -> declaration graph at node)
        [ (node, at)
        | (node, Declaration) <- roleList statements
        , at <- take 1 [site s | s <- statements, tripleObject (statement s) == node]
        ]
    shapes <-
        mapM
            (readShape limits graph statements)
            (nubOrd [n | (n, ShapeNode) <- roleList statements])
    when (null shapes) $
        mapM_
            (\(path, _) -> refuseFile path (Invalid "no shape in the rule set"))
            sources
    pure (ShapeSet shapes)
  where
    refuseFile path reason = Left (Refusal reason (Just path) Nothing)

-- | Blank nodes of different files are different nodes.
scoped :: Int -> Triple -> Triple
scoped order (Triple s p o) = Triple (node s) p (node o)
  where
    node = \case
        Blank label ->
            Blank ("f" <> Text.pack (show order) <> ":" <> label)
        other -> other

roleList :: [Statement] -> [(Term, Role)]
roleList =
    concatMap (roles . statement)
  where
    roles (Triple s p o)
        | p == sh "targetSubjectsOf" = [(s, ShapeNode)]
        | p == sh "targetClass" = [(s, ShapeNode)]
        | p == sh "sparql" = [(s, ShapeNode), (o, ConstraintNode)]
        | p == rdfType, o == sh "NodeShape" = [(s, ShapeNode)]
        | p == sh "prefixes" = [(o, PrefixSet)]
        | p == sh "declare" = [(s, PrefixSet), (o, Declaration)]
        | otherwise = []

rolesOf :: [Statement] -> Map Term (Set.Set Role)
rolesOf statements =
    Map.fromListWith
        Set.union
        [(n, Set.singleton role) | (n, role) <- roleList statements]

-- | Whether a node in this role may carry this statement.
allows :: Role -> Term -> Term -> Bool
allows role predicate object
    | predicate == rdfsTerm "label" = True
    | predicate == rdfsTerm "comment" = True
    | predicate == rdfType = object == typeOf role
    | otherwise = predicate `elem` predicatesOf role
  where
    rdfsTerm = Iri . ("http://www.w3.org/2000/01/rdf-schema#" <>)
    typeOf = \case
        ShapeNode -> sh "NodeShape"
        ConstraintNode -> sh "SPARQLConstraint"
        PrefixSet -> Iri "http://www.w3.org/2002/07/owl#Ontology"
        Declaration -> sh "PrefixDeclaration"
    predicatesOf = \case
        ShapeNode ->
            [ sh "targetSubjectsOf"
            , sh "targetClass"
            , sh "sparql"
            , sh "severity"
            ]
        ConstraintNode ->
            [sh "select", sh "message", sh "severity", sh "prefixes"]
        PrefixSet -> [sh "declare"]
        Declaration -> [sh "prefix", sh "namespace"]

{- | Every statement must belong to the structure. Of those that do not,
the one named is a SHACL or OWL construct if there is one, on a node that
is not itself part of another such statement, first by file and line.
-}
checkStatements ::
    Map Term (Set.Set Role) -> [Statement] -> Either Refusal ()
checkStatements roles statements =
    case sortOn rank outside of
        [] -> pure ()
        Statement (Triple _ p o) at : _ -> refuseAt at (named p o)
  where
    outside = filter (not . fits . statement) statements
    fits (Triple s p o) =
        any
            (\role -> allows role p o)
            (Set.toList (Map.findWithDefault Set.empty s roles))
    nestedUnder = Set.fromList (map (tripleObject . statement) outside)
    rank (Statement (Triple s p _) at) =
        ( isNothing (vocabularyName p)
        , s `Set.member` nestedUnder
        , siteOrder at
        , siteLine at
        )
    named p o = case vocabularyName p of
        Just name -> Unsupported name
        Nothing
            | p == rdfType ->
                Invalid ("unexpected statement: rdf:type " <> renderTerm o)
            | otherwise ->
                Invalid ("unexpected statement: " <> renderTerm p)
    vocabularyName = \case
        Iri iri
            | Just local <-
                Text.stripPrefix "http://www.w3.org/ns/shacl#" iri ->
                Just ("sh:" <> local)
            | iri == "http://www.w3.org/2002/07/owl#imports" ->
                Just "owl:imports"
        _ -> Nothing

refuseAt :: Site -> Reason -> Either Refusal a
refuseAt (Site _ path line) reason =
    Left (Refusal reason (Just path) (Just line))

-- | The objects of a node's statements with one predicate.
valuesOf :: Graph -> Term -> Term -> [Term]
valuesOf graph subject predicate =
    [o | Triple _ _ o <- matchTriples (Just subject) (Just predicate) Nothing graph]

readShape ::
    Limits -> Graph -> [Statement] -> Term -> Either Refusal Shape
readShape limits graph statements node = do
    let own = [s | s <- statements, tripleSubject (statement s) == node]
    here <- case own of
        first : _ -> pure (site first)
        [] ->
            Left (Refusal (Invalid "a shape without statements") Nothing Nothing)
    case [s | s <- own, siteOrder (site s) /= siteOrder here] of
        second : _ ->
            refuseAt (site second) (Invalid "the same shape in two files")
        [] -> pure ()
    let predicates = valuesOf graph node (sh "targetSubjectsOf")
        classes = valuesOf graph node (sh "targetClass")
        constraints = valuesOf graph node (sh "sparql")
    when (null predicates && null classes) $
        refuseAt here (Invalid "a shape without a target")
    unless (all isIri predicates) $
        refuseAt here (Invalid "sh:targetSubjectsOf takes an IRI")
    unless (all isIri classes) $
        refuseAt here (Invalid "sh:targetClass takes an IRI")
    when (null constraints) $
        refuseAt here (Invalid "a shape without a constraint")
    severity <- severityAt here (valuesOf graph node (sh "severity"))
    let effective = fromMaybe Violation severity
    Shape node predicates classes effective
        <$> mapM
            (readConstraint limits graph statements here effective)
            constraints
  where
    isIri = \case
        Iri _ -> True
        _ -> False

severityAt :: Site -> [Term] -> Either Refusal (Maybe Severity)
severityAt at = \case
    [] -> pure Nothing
    [found]
        | found == sh "Violation" -> pure (Just Violation)
        | found == sh "Warning" -> pure (Just Warning)
        | found == sh "Info" -> pure (Just Info)
    _ ->
        refuseAt
            at
            (Invalid "sh:severity is one of sh:Violation, sh:Warning, sh:Info")

readConstraint ::
    Limits ->
    Graph ->
    [Statement] ->
    Site ->
    Severity ->
    Term ->
    Either Refusal Constraint
readConstraint limits graph statements shapeSite effective node = do
    let written predicate =
            [ site s
            | s <- statements
            , tripleSubject (statement s) == node
            , triplePredicate (statement s) == predicate
            ]
        here = case written (sh "select") <> written (sh "message") of
            first : _ -> first
            [] -> shapeSite
        oneString predicate name =
            case valuesOf graph node predicate of
                [Lit (Literal text datatype Nothing)]
                    | datatype == xsd "string" -> pure text
                [_] ->
                    refuseAt here (Invalid (name <> " takes a plain string"))
                _ ->
                    refuseAt
                        here
                        (Invalid ("a constraint needs exactly one " <> name))
    select <- oneString (sh "select") "sh:select"
    message <- oneString (sh "message") "sh:message"
    severity <- severityAt here (valuesOf graph node (sh "severity"))
    when (maybe False (/= effective) severity) $
        refuseAt
            (fromMaybe here (lastOf (written (sh "severity"))))
            (Unsupported "sh:severity on the constraint")
    declared <-
        foldM
            (declare here)
            Map.empty
            [ d
            | set <- valuesOf graph node (sh "prefixes")
            , d <- valuesOf graph set (sh "declare")
            ]
    let at = fromMaybe here (lastOf (written (sh "select")))
    query <- case parseQuery limits declared select of
        Right parsed -> pure parsed
        Left (line, reason) ->
            refuseAt at{siteLine = siteLine at + line - 1} reason
    pure
        Constraint
            { constraintNode = node
            , constraintQuery = query
            , constraintMessage = template message
            , constraintFile = siteFile at
            , constraintLine = siteLine at
            }
  where
    lastOf = foldl (const Just) Nothing
    declare at known node' = do
        (prefix, namespace) <- declaration graph at node'
        unless (Map.findWithDefault namespace prefix known == namespace) $
            refuseAt at (Invalid ("prefix " <> prefix <> " declared twice"))
        pure (Map.insert prefix namespace known)

{- | The prefix and namespace of a @sh:declare@ node, refused unless they
are a prefix name and an absolute IRI.
-}
declaration ::
    Graph -> Site -> Term -> Either Refusal (Text, Text)
declaration graph at node =
    case (valuesOf graph node (sh "prefix"), valuesOf graph node (sh "namespace")) of
        ([Lit (Literal prefix prefixType Nothing)], [Lit (Literal namespace namespaceType Nothing)])
            | prefixType /= xsd "string" || not (isPrefixName prefix) ->
                malformed ("\"" <> prefix <> "\" is not a prefix name")
            | namespaceType `notElem` [xsd "string", xsd "anyURI"]
                || not (isAbsoluteIri namespace) ->
                malformed
                    ( "the namespace of prefix \""
                        <> prefix
                        <> "\" is not an absolute IRI"
                    )
            | otherwise -> pure (prefix, namespace)
        _ ->
            malformed "sh:declare needs one sh:prefix and one sh:namespace literal"
  where
    malformed what =
        refuseAt at (Invalid ("malformed prefix declaration: " <> what))

-- | Splits a message at its @{?var}@ and @{$var}@ placeholders.
template :: Text -> [Chunk]
template message =
    case Text.breakOn "{" message of
        (before, rest)
            | Text.null rest -> [Verbatim before]
            | Just (slot, after) <- placeholder rest ->
                Verbatim before : slot : template after
            | otherwise ->
                Verbatim (before <> "{") : template (Text.drop 1 rest)
  where
    placeholder text = do
        inside <- Text.stripPrefix "{" text
        (sigil, body) <- Text.uncons inside
        let (name, closing) = Text.break (== '}') body
        after <- Text.stripPrefix "}" closing
        if (sigil == '?' || sigil == '$')
            && not (Text.null name)
            && Text.all isNameChar name
            then Just (Slot name (Text.cons '{' (Text.cons sigil name) <> "}"), after)
            else Nothing
    isNameChar c = c `notElem` [' ', '\t', '\r', '\n', '{', '?', '$']
