{- |
Module      : Cardano.Tx.Shacl.Rdf
Description : RDF terms with full IRIs, triples and an indexed graph
License     : Apache-2.0

Term identity is RDF term identity: two terms are equal when they are of
the same kind and have the same components. @\"1\"^^xsd:integer@ and
@\"01\"^^xsd:integer@ are different terms. A plain string literal is an
@xsd:string@ literal, and language tags are held in lower case.
-}
module Cardano.Tx.Shacl.Rdf (
    -- * Terms
    Term (..),
    Literal (..),
    Triple (..),
    renderTerm,

    -- * Graphs
    Graph,
    graphFromList,
    graphTriples,
    matchTriples,

    -- * Vocabulary
    rdfType,
    rdfLangString,
    xsd,
    sh,
) where

import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text

-- | An RDF term.
data Term
    = -- | An absolute IRI.
      Iri Text
    | -- | A blank node; its label is scoped to the document it came from.
      Blank Text
    | -- | A literal.
      Lit Literal
    deriving stock (Eq, Ord, Show)

-- | The components of a literal.
data Literal = Literal
    { literalLexical :: Text
    -- ^ lexical form, exactly as written
    , literalDatatype :: Text
    -- ^ datatype IRI
    , literalLanguage :: Maybe Text
    -- ^ language tag, in lower case, for language-tagged strings
    }
    deriving stock (Eq, Ord, Show)

-- | One statement.
data Triple = Triple
    { tripleSubject :: Term
    -- ^ subject
    , triplePredicate :: Term
    -- ^ predicate
    , tripleObject :: Term
    -- ^ object
    }
    deriving stock (Eq, Ord, Show)

-- | A set of triples, indexed by subject and by predicate.
data Graph = Graph
    { triples :: Set Triple
    , bySubject :: Map Term (Map Term (Set Term))
    , byPredicate :: Map Term (Map Term (Set Term))
    }

-- | Builds a graph; repeated statements are one statement.
graphFromList :: [Triple] -> Graph
graphFromList list =
    Graph
        { triples = Set.fromList list
        , bySubject =
            index [(s, p, o) | Triple s p o <- list]
        , byPredicate =
            index [(p, o, s) | Triple s p o <- list]
        }
  where
    index entries =
        Map.fromListWith
            (Map.unionWith Set.union)
            [(a, Map.singleton b (Set.singleton c)) | (a, b, c) <- entries]

-- | The statements of a graph, in term order.
graphTriples :: Graph -> [Triple]
graphTriples = Set.toList . triples

{- | The statements matching a pattern, 'Nothing' matching every term.
The list is produced lazily.
-}
matchTriples :: Maybe Term -> Maybe Term -> Maybe Term -> Graph -> [Triple]
matchTriples subject predicate object graph =
    case (subject, predicate, object) of
        (Just s, _, _) ->
            [ Triple s p o
            | (p, objects) <- entries predicate (lookupAll s (bySubject graph))
            , o <- members object objects
            ]
        (Nothing, Just p, _) ->
            [ Triple s p o
            | (o, subjects) <- entries object (lookupAll p (byPredicate graph))
            , s <- Set.toList subjects
            ]
        (Nothing, Nothing, _) ->
            [ t
            | t@(Triple _ _ o) <- graphTriples graph
            , maybe True (== o) object
            ]
  where
    lookupAll = Map.findWithDefault Map.empty
    entries key table = case key of
        Nothing -> Map.toList table
        Just k -> [(k, found) | Just found <- [Map.lookup k table]]
    members wanted set = case wanted of
        Nothing -> Set.toList set
        Just o -> [o | o `Set.member` set]

-- | A term in N-Triples syntax.
renderTerm :: Term -> Text
renderTerm = \case
    Iri iri -> "<" <> iri <> ">"
    Blank label -> "_:" <> label
    Lit (Literal lexical datatype language) ->
        "\""
            <> Text.concatMap escape lexical
            <> "\""
            <> case language of
                Just tag -> "@" <> tag
                Nothing
                    | datatype == xsd "string" -> ""
                    | otherwise -> "^^<" <> datatype <> ">"
  where
    escape = \case
        '"' -> "\\\""
        '\\' -> "\\\\"
        '\n' -> "\\n"
        '\r' -> "\\r"
        c -> Text.singleton c

-- | @rdf:type@.
rdfType :: Term
rdfType = Iri "http://www.w3.org/1999/02/22-rdf-syntax-ns#type"

-- | The datatype IRI of language-tagged strings.
rdfLangString :: Text
rdfLangString =
    "http://www.w3.org/1999/02/22-rdf-syntax-ns#langString"

-- | A datatype IRI of XML Schema, by local name.
xsd :: Text -> Text
xsd = ("http://www.w3.org/2001/XMLSchema#" <>)

-- | A term of the SHACL vocabulary, by local name.
sh :: Text -> Term
sh = Iri . ("http://www.w3.org/ns/shacl#" <>)
