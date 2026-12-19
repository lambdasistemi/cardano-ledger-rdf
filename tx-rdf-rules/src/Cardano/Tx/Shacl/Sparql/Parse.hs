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
import Data.Char (isAlphaNum, isDigit)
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

{- | A FILTER, SPARQL 1.1 production [68] @Constraint@, after the keyword.
The expression of the constraint is read through the productions
[110] to [120] below, one parser for each, and refuses the alternatives
the subset leaves out where the grammar holds them.
-}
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
        , brackettedExpression prefixes >>= \case
            Condition found -> pure found
            Calculation _ -> unsupported "expression without a comparison"
        ]

-- | What an expression denotes: a number, or a comparison.
data Value
    = Calculation Expr
    | Condition Filter

-- | A value used as an operand of arithmetic or of a comparison.
numeric :: Value -> Parser Expr
numeric = \case
    Calculation expr -> pure expr
    Condition _ -> unsupported "comparison as an arithmetic operand"

-- | [120] @BrackettedExpression@.
brackettedExpression :: Prefixes -> Parser Value
brackettedExpression prefixes =
    symbol "(" *> expression prefixes <* symbol ")"

-- | [110] @Expression@.
expression :: Prefixes -> Parser Value
expression = conditionalOrExpression

-- | [111] @ConditionalOrExpression@: @||@ is refused.
conditionalOrExpression :: Prefixes -> Parser Value
conditionalOrExpression prefixes = do
    found <- conditionalAndExpression prefixes
    refuseSigns [("||", "||")] <|> pure found

-- | [112] @ConditionalAndExpression@: @&&@ is refused.
conditionalAndExpression :: Prefixes -> Parser Value
conditionalAndExpression prefixes = do
    found <- valueLogical prefixes
    refuseSigns [("&&", "&&")] <|> pure found

-- | [113] @ValueLogical@.
valueLogical :: Prefixes -> Parser Value
valueLogical = relationalExpression

{- | [114] @RelationalExpression@: a numeric expression, and a comparison
with another. @IN@ and @NOT IN@ are refused.
-}
relationalExpression :: Prefixes -> Parser Value
relationalExpression prefixes = do
    left <- numericExpression prefixes
    choice
        [ do
            operator <- comparison
            right <- numericExpression prefixes
            Condition
                <$> (Compare operator <$> numeric left <*> numeric right)
        , refuseWords [("IN", "IN"), ("NOT", "NOT IN")]
        , pure left
        ]

-- | [115] @NumericExpression@.
numericExpression :: Prefixes -> Parser Value
numericExpression = additiveExpression

{- | [116] @AdditiveExpression@, left associative. A signed number after
an operand is that number added, with the factors that follow it:
@?a -2 * ?b@ is @?a + (-2 * ?b)@.
-}
additiveExpression :: Prefixes -> Parser Value
additiveExpression prefixes =
    multiplicativeExpression prefixes >>= more
  where
    more left =
        choice
            [ do
                try (lookAhead signedNumber)
                (lexical, datatype) <- numericLiteral
                let number =
                        Operand . Fixed . Lit $
                            Literal lexical datatype Nothing
                term <- factors number
                step Add left term
            , symbol "+" *> multiplicativeExpression prefixes >>= step Add left
            , symbol "-"
                *> multiplicativeExpression prefixes
                >>= step Subtract left
            , pure left
            ]
    step operator left right = do
        a <- numeric left
        b <- numeric right
        more (Calculation (Binary operator a b))
    -- the products that continue a signed number
    factors first =
        choice
            [ do
                symbol "*"
                next <- unaryExpression prefixes >>= numeric
                factors (Binary Multiply first next)
            , refuseSigns [("/", "division")]
            , pure (Calculation first)
            ]
    signedNumber =
        void (oneOf ['+', '-'])
            *> void (satisfy (\c -> isDigit c || c == '.'))

{- | [117] @MultiplicativeExpression@, left associative: @/@ is refused,
for it would give a decimal.
-}
multiplicativeExpression :: Prefixes -> Parser Value
multiplicativeExpression prefixes =
    unaryExpression prefixes >>= more
  where
    more left =
        choice
            [ do
                symbol "*"
                right <- unaryExpression prefixes
                a <- numeric left
                b <- numeric right
                more (Calculation (Binary Multiply a b))
            , refuseSigns [("/", "division")]
            , pure left
            ]

{- | [118] @UnaryExpression@: @!@, and @+@ or @-@ before anything but a
number, are refused.
-}
unaryExpression :: Prefixes -> Parser Value
unaryExpression prefixes =
    choice
        [ refuseSigns [("!", "!")]
        , do
            try . lookAhead $
                oneOf ['+', '-'] *> notFollowedBy (satisfy numberStart)
            refuseSigns [("+", "unary arithmetic"), ("-", "unary arithmetic")]
        , primaryExpression prefixes
        ]
  where
    numberStart c = isDigit c || c == '.'

{- | [119] @PrimaryExpression@: a bracketted expression, a number, a
term or a variable. A function call is refused, named.
-}
primaryExpression :: Prefixes -> Parser Value
primaryExpression prefixes =
    choice
        [ brackettedExpression prefixes
        , functionCall
        , Calculation . Operand <$> operand prefixes
        ]

-- | A function call, built-in or not, which the subset refuses by name.
functionCall :: Parser a
functionCall = do
    name <- try $ functionName <* symbol "("
    unsupported name
  where
    functionName =
        lexeme $
            takeWhile1P
                (Just "function name")
                (\c -> isAlphaNum c || c == '_' || c == ':')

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
