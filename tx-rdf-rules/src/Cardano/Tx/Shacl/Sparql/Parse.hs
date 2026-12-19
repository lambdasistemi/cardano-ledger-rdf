-- | The parser of the SELECT subset.
module Cardano.Tx.Shacl.Sparql.Parse (
    parseQuery,
) where

import Cardano.Tx.Shacl.Bounds (Bound (..), Limits (..))
import Cardano.Tx.Shacl.Iri (resolveIri)
import Cardano.Tx.Shacl.Lexical
import Cardano.Tx.Shacl.Rdf
import Cardano.Tx.Shacl.Refusal (Reason (..))
import Cardano.Tx.Shacl.Sparql.Syntax
import Control.Monad (unless, void)
import Data.Char (isAlphaNum)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (catMaybes, isNothing)
import Data.Text (Text)
import Data.Text qualified as Text
import Text.Megaparsec
import Text.Megaparsec.Char

{- | Parses a query. Prefixes declared by @sh:prefixes@ are given; inline
@PREFIX@ lines override them. A refusal carries the line of the query it
arose on.
-}
parseQuery ::
    Limits ->
    Map Text Text ->
    Text ->
    Either (Int, Reason) Query
parseQuery limits declared text =
    case runLexical (query (maxNestingDepth limits) declared) text of
        Right parsed -> Right parsed
        Left (line, Left (Complaint what)) -> Left (line, Invalid what)
        Left (line, Left (NotSupported what)) ->
            Left (line, Unsupported what)
        Left (line, Left TooDeep) ->
            Left (line, LimitExceeded NestingDepth)
        Left (line, Right what) -> Left (line, Invalid what)

type Prefixes = Map Text Text

complain :: Text -> Parser a
complain = customFailure . Complaint

unsupported :: Text -> Parser a
unsupported = customFailure . NotSupported

-- | Refuses the construct that starts with one of these words.
refuseWords :: [(Text, Text)] -> Parser a
refuseWords constructs =
    choice
        [ keywordCI word *> unsupported name
        | (word, name) <- constructs
        ]

-- | Refuses the construct that starts with one of these signs.
refuseSigns :: [(Text, Text)] -> Parser a
refuseSigns constructs =
    choice
        [symbol sign *> unsupported name | (sign, name) <- constructs]

query :: Int -> Prefixes -> Parser Query
query room declared = do
    inline <- many prefixLine
    let prefixes = Map.union (Map.fromList inline) declared
    refuseWords (same ["BASE", "ASK", "CONSTRUCT", "DESCRIBE"])
        <|> keywordCI "SELECT"
    distinct <- option False (True <$ keywordCI "DISTINCT")
    refuseWords (same ["REDUCED"])
        <|> refuseSigns [("*", "SELECT *")]
        <|> pure ()
    projection <- some projected
    refuseSigns [("(", "expression")] <|> pure ()
    if "this" `notElem` projection
        then complain "SELECT does not project $this"
        else do
            refuseWords (same ["FROM"]) <|> pure ()
            _ <- optional (keywordCI "WHERE")
            body <- group room prefixes
            refuseWords
                [ ("ORDER", "ORDER BY")
                , ("GROUP", "GROUP BY")
                , ("HAVING", "HAVING")
                , ("LIMIT", "LIMIT")
                , ("OFFSET", "OFFSET")
                , ("VALUES", "VALUES")
                ]
                <|> pure (Query distinct projection body)
  where
    prefixLine = do
        keywordCI "PREFIX"
        (prefix, local) <- prefixedName
        unless (Text.null local) $
            complain
                ("malformed prefix declaration " <> prefix <> ":" <> local)
        namespace <- iriRef >>= absolute
        pure (prefix, namespace)
    projected =
        refuseSigns [("(", "expression")] <|> do
            name <- variable
            if name `elem` ["message", "path"]
                then unsupported ("?" <> name)
                else pure name

same :: [Text] -> [(Text, Text)]
same = map (\word -> (word, word))

variable :: Parser Var
variable = do
    name <- lexeme ((char '?' <|> char '$') *> varName)
    if name `elem` ["shapesGraph", "currentShape"]
        then unsupported ("$" <> name)
        else pure name

-- | A group, with room for that many nested ones, itself included.
group :: Int -> Prefixes -> Parser Group
group room prefixes = symbol "{" *> groupBody room prefixes <* symbol "}"

-- | What is between the braces of a group.
groupBody :: Int -> Prefixes -> Parser Group
groupBody room prefixes
    | room <= 0 = customFailure TooDeep
    | otherwise = elements False [] []
  where
    -- the lists are reversed; @open@ says a pattern awaits its '.'
    elements open patterns filters =
        choice
            [ refuseWords
                ( same
                    [ "OPTIONAL"
                    , "UNION"
                    , "MINUS"
                    , "BIND"
                    , "VALUES"
                    , "SERVICE"
                    , "GRAPH"
                    ]
                )
            , nested
            , do
                found <- filterClause (room - 1) prefixes
                _ <- optional (symbol ".")
                elements False patterns (found : filters)
            , do
                subject <- optional (lookAhead patternStart)
                case subject of
                    Just () | not open -> do
                        found <- triplesSameSubject prefixes
                        dot <- optional (symbol ".")
                        elements
                            (isNothing dot)
                            (reverse found <> patterns)
                            filters
                    _ -> pure (Group (reverse patterns) (reverse filters))
            ]
    patternStart =
        void (oneOf ['?', '$', '<', '"', '\'', '[', '('])
            <|> void (string "_:")
            <|> void prefixedName
            <|> void numericLiteral
    -- a group inside a group is not supported: name what it is part of
    nested = do
        symbol "{"
        optional (keywordCI "SELECT") >>= \case
            Just () -> unsupported "subquery"
            Nothing -> do
                _ <- groupBody (room - 1) prefixes
                symbol "}"
                refuseWords (same ["UNION"])
                    <|> unsupported "nested group"

filterClause :: Int -> Prefixes -> Parser Filter
filterClause room prefixes = do
    keywordCI "FILTER"
    choice
        [ do
            keywordCI "NOT"
            keywordCI "EXISTS"
            NotExists <$> group room prefixes
        , refuseWords (same ["EXISTS"])
        , functionCall
        , do
            symbol "("
            left <- filterOperand
            operator <- refuseAfterOperand <|> comparison
            right <- filterOperand
            refuseAfterOperand <|> symbol ")"
            pure (Compare operator left right)
        ]
  where
    filterOperand =
        refuseSigns [("!", "!"), ("(", "nested expression")]
            <|> functionCall
            <|> operand prefixes
    functionCall = do
        name <- try $ functionName <* symbol "("
        unsupported name
    functionName =
        lexeme $
            takeWhile1P
                (Just "function name")
                (\c -> isAlphaNum c || c == '_' || c == ':')
    refuseAfterOperand =
        refuseSigns
            [ ("&&", "&&")
            , ("||", "||")
            , ("+", "arithmetic")
            , ("-", "arithmetic")
            , ("*", "arithmetic")
            , ("/", "arithmetic")
            ]
            <|> refuseWords [("IN", "IN"), ("NOT", "NOT IN")]

comparison :: Parser Comparison
comparison =
    choice
        [ Equal <$ symbol "="
        , NotEqual <$ symbol "!="
        , LessOrEqual <$ symbol "<="
        , GreaterOrEqual <$ symbol ">="
        , Less <$ symbol "<"
        , Greater <$ symbol ">"
        ]

triplesSameSubject :: Prefixes -> Parser [Pattern]
triplesSameSubject prefixes = do
    subject <- operand prefixes
    first <- predicate subject
    rest <- many (symbol ";" *> optional (predicate subject))
    pure (concat (first : catMaybes rest))
  where
    predicate subject = do
        verb <- verbTerm
        objects <- sepBy1 (operand prefixes) (symbol ",")
        pure [Pattern subject verb object | object <- objects]
    verbTerm = do
        refuseSigns
            [ ("^", "property path")
            , ("!", "property path")
            , ("(", "property path")
            ]
            <|> pure ()
        verb <-
            choice
                [ Fixed rdfType <$ keyword "a"
                , Variable <$> variable
                , Fixed . Iri <$> iri prefixes
                ]
        path <- optional (lookAhead pathSign)
        case path of
            Just () -> unsupported "property path"
            Nothing -> pure verb
    -- what may follow a predicate only in a property path; "+1" is a
    -- number and "?x" a variable
    pathSign =
        void (oneOf ['/', '|', '*'])
            <|> try (char '+' *> notFollowedBy digitChar)
            <|> try (char '?' *> notFollowedBy (satisfy isVarStart))

operand :: Prefixes -> Parser PTerm
operand prefixes =
    choice
        [ refuseSigns [("[", "blank node"), ("(", "collection")]
        , string "_:" *> unsupported "blank node"
        , Variable <$> variable
        , Fixed <$> constant
        ]
  where
    constant =
        choice
            [ quoted
            , uncurry literal
                <$> numericLiteral
            , literal "true" (xsd "boolean") <$ keyword "true"
            , literal "false" (xsd "boolean") <$ keyword "false"
            , Iri <$> iri prefixes
            ]
    literal lexical datatype = Lit (Literal lexical datatype Nothing)
    quoted = do
        lexical <- stringLiteral
        choice
            [ Lit . Literal lexical rdfLangString . Just <$> languageTag
            , symbol "^^" *> (literal lexical <$> iri prefixes)
            , pure (literal lexical (xsd "string"))
            ]

iri :: Prefixes -> Parser Text
iri prefixes =
    (iriRef >>= absolute)
        <|> do
            (prefix, local) <- prefixedName
            case Map.lookup prefix prefixes of
                Just namespace -> pure (namespace <> local)
                Nothing ->
                    complain ("undeclared prefix " <> prefix <> ":")

absolute :: Text -> Parser Text
absolute written =
    case resolveIri Nothing written of
        Just full -> pure full
        Nothing -> complain ("relative IRI <" <> written <> ">")
