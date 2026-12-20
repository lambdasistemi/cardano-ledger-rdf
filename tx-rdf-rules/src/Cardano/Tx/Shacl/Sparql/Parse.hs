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

-- | Refuses the construct that began at the given offset, there.
refuseFrom :: Int -> Text -> Parser a
refuseFrom start name = setOffset start *> unsupported name

-- | Refuses the construct that starts with one of these words.
refuseWords :: [(Text, Text)] -> Parser a
refuseWords constructs =
    choice
        [ do
            start <- getOffset
            keywordCI word
            refuseFrom start name
        | (word, name) <- constructs
        ]

-- | Refuses the construct that starts with one of these signs.
refuseSigns :: [(Text, Text)] -> Parser a
refuseSigns constructs =
    choice
        [ do
            start <- getOffset
            symbol sign
            refuseFrom start name
        | (sign, name) <- constructs
        ]

query :: Int -> Prefixes -> Parser Query
query room declared = do
    inline <- many prefixLine
    let prefixes = Map.union (Map.fromList inline) declared
    at <- getOffset
    refuseWords (same ["BASE", "ASK", "CONSTRUCT", "DESCRIBE"])
        <|> keywordCI "SELECT"
    found <- selectQuery "SELECT does not project $this" room prefixes
    maybe (pure found) (refuseFrom at) (scopeRefusal found)
  where
    prefixLine = do
        keywordCI "PREFIX"
        (prefix, local) <- prefixedName
        unless (Text.null local) $
            complain
                ("malformed prefix declaration " <> prefix <> ":" <> local)
        namespace <- iriRef >>= absolute
        pure (prefix, namespace)

-- | What a @SELECT@ projects.
data Item = Plain Var | Summed Total

{- | A SELECT query after its keyword; @missing@ is the complaint when it
does not project @$this@. A grouped query projects only the variables it
groups by and the totals it computes.
-}
selectQuery :: Text -> Int -> Prefixes -> Parser Query
selectQuery missing room prefixes = do
    distinct <- option False (True <$ keywordCI "DISTINCT")
    refuseWords (same ["REDUCED"])
        <|> refuseSigns [("*", "SELECT *")]
        <|> pure ()
    projectionAt <- getOffset
    items <- some projected
    let projection = map name items
        totals = [total | Summed total <- items]
        name = \case
            Plain var -> var
            Summed total -> totalAs total
    if "this" `notElem` [var | Plain var <- items]
        then complain missing
        else do
            refuseWords (same ["FROM"]) <|> pure ()
            _ <- optional (keywordCI "WHERE")
            body <- group room prefixes
            grouping <- option [] groupBy
            refuseWords
                [ ("ORDER", "ORDER BY")
                , ("HAVING", "HAVING")
                , ("LIMIT", "LIMIT")
                , ("OFFSET", "OFFSET")
                , ("VALUES", "VALUES")
                ]
                <|> pure ()
            -- reported where the projection starts, not where the query ends
            case [var | Plain var <- items, var `notElem` grouping] of
                var : _
                    | not (null totals && null grouping) ->
                        setOffset projectionAt
                            *> complain (named var <> " is not grouped")
                _ ->
                    case firstClash
                        ( "this"
                            : [var | Plain var <- items]
                                <> grouping
                                <> mentioned body
                        )
                        (map totalAs totals) of
                        Just alias ->
                            setOffset projectionAt
                                *> complain (named alias <> " is already in scope")
                        Nothing ->
                            pure (Query distinct projection totals grouping body)
  where
    projected = choice [aggregate, Plain <$> projectable]
    projectable = do
        found <- variable
        if found `elem` ["message", "path"]
            then unsupported ("?" <> found)
            else pure found
    aggregate = do
        start <- getOffset
        symbol "("
        -- a failure that goes back to @start@ must not be one alternative
        -- of a choice: the error that got farthest wins a choice
        sum' <-
            optional $
                refuseWords
                    ( same
                        ["COUNT", "AVG", "MIN", "MAX", "SAMPLE", "GROUP_CONCAT"]
                    )
                    <|> keywordCI "SUM"
        maybe (refuseFrom start "expression") (const (sumOf start)) sum'
    sumOf start = do
        symbol "("
        refuseWords [("DISTINCT", "SUM(DISTINCT)")] <|> pure ()
        summed <- expression prefixes >>= numeric
        symbol ")"
        optional (keywordCI "AS")
            >>= maybe (refuseFrom start "expression") pure
        alias <- projectable
        symbol ")"
        pure (Summed (Total summed alias))
    groupBy = do
        keywordCI "GROUP"
        keywordCI "BY"
        some (variable <|> expressionItem)
    expressionItem = do
        notFollowedBy . choice $
            map keywordCI ["HAVING", "ORDER", "LIMIT", "OFFSET", "VALUES"]
        start <- getOffset
        _ <- symbol "(" <|> try (functionName *> symbol "(")
        refuseFrom start "GROUP BY expression"

-- | A variable as the query writes it.
named :: Var -> Text
named var
    | var == "this" = "$this"
    | otherwise = "?" <> var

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
    | otherwise = elements False [] [] []
  where
    -- the lists are reversed; @open@ says a pattern awaits its '.'
    elements open subqueries patterns filters =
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
            , do
                start <- getOffset
                keywordCI "SELECT"
                -- the bare form is the whole of a group
                if null subqueries && null patterns && null filters
                    then (\found -> Group [found] [] []) <$> subquery
                    else
                        setOffset start
                            *> complain "a subquery beside other patterns needs braces"
            , nested subqueries patterns filters
            , do
                found <- filterClause (room - 1) prefixes
                _ <- optional (symbol ".")
                elements False subqueries patterns (found : filters)
            , do
                subject <- optional (lookAhead patternStart)
                case subject of
                    Just () | not open -> do
                        found <- triplesSameSubject prefixes
                        dot <- optional (symbol ".")
                        elements
                            (isNothing dot)
                            subqueries
                            (reverse found <> patterns)
                            filters
                    _ ->
                        pure . Group (reverse subqueries) (reverse patterns) $
                            reverse filters
            ]
    patternStart =
        void (oneOf ['?', '$', '<', '"', '\'', '[', '('])
            <|> void (string "_:")
            <|> void prefixedName
            <|> void numericLiteral
    subquery = selectQuery "subquery does not project $this" (room - 1) prefixes
    -- a group inside a group is not supported: name what it is part of
    nested subqueries patterns filters = do
        symbol "{"
        optional (keywordCI "SELECT") >>= \case
            Just () -> do
                found <- subquery
                symbol "}"
                _ <- optional (symbol ".")
                elements False (found : subqueries) patterns filters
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

{- | [111] @ConditionalOrExpression@, left associative. Each operand of a
@||@ must be a comparison, or another disjunction.
-}
conditionalOrExpression :: Prefixes -> Parser Value
conditionalOrExpression prefixes = do
    first <- operandAt
    rest <- many (symbol "||" *> operandAt)
    case rest of
        [] -> pure (snd first)
        _ -> Condition . foldl1 Or <$> traverse condition (first : rest)
  where
    operandAt = (,) <$> getOffset <*> conditionalAndExpression prefixes
    condition = \case
        (_, Condition found) -> pure found
        (at, Calculation _) -> refuseFrom at "expression without a comparison"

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
    start <- getOffset
    name <- try $ functionName <* symbol "("
    refuseFrom start name

{- | The name of a function, as written: an IRI or a prefixed name, read
as an operand is, or a built-in word.
-}
functionName :: Parser Text
functionName =
    (bracketed <$> iriRef)
        <|> (joined <$> prefixedName)
        <|> lexeme
            ( takeWhile1P
                (Just "function name")
                (\c -> isAlphaNum c || c == '_')
            )
  where
    bracketed written = "<" <> written <> ">"
    joined (prefix, local) = prefix <> ":" <> local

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

-- | The first of the names that is already taken, or taken by one before.
firstClash :: [Var] -> [Var] -> Maybe Var
firstClash taken = \case
    [] -> Nothing
    name : more
        | name `elem` taken -> Just name
        | otherwise -> firstClash (name : taken) more

{- | The variables a group mentions: its patterns, filters and what its
subqueries project.
-}
mentioned :: Group -> [Var]
mentioned (Group subqueries patterns filters) =
    concatMap queryProjection subqueries
        <> patternVariables patterns
        <> concatMap inFilter filters
  where
    inFilter = \case
        Compare _ left right -> exprVariables left <> exprVariables right
        NotExists inner -> mentioned inner
        Or left right -> inFilter left <> inFilter right

patternVariables :: [Pattern] -> [Var]
patternVariables patterns =
    concat [concatMap termVariables [s, p, o] | Pattern s p o <- patterns]

termVariables :: PTerm -> [Var]
termVariables = \case
    Variable name -> [name]
    Fixed _ -> []

exprVariables :: Expr -> [Var]
exprVariables = \case
    Operand term -> termVariables term
    Binary _ left right -> exprVariables left <> exprVariables right

-- | Every occurrence of a variable in a query, subqueries included.
occurrences :: Query -> [Var]
occurrences query' =
    queryProjection query'
        <> queryGrouping query'
        <> concatMap (exprVariables . totalOf) (queryTotals query')
        <> inGroup (queryWhere query')

inGroup :: Group -> [Var]
inGroup (Group subqueries patterns filters) =
    concatMap occurrences subqueries
        <> patternVariables patterns
        <> concatMap inFilter filters
  where
    inFilter = \case
        Compare _ left right -> exprVariables left <> exprVariables right
        NotExists inner -> inGroup inner
        Or left right -> inFilter left <> inFilter right

{- | What a whole query does that evaluating its subqueries one by one, with
only the focus node bound, cannot answer as SPARQL does.

A subquery under @NOT EXISTS@ that projects a variable the query mentions
outside that @NOT EXISTS@ would have to see the outer binding, which it does
not. A total whose variable is also in a triple pattern of an enclosing
group is a join on a value the subquery computed.
-}
scopeRefusal :: Query -> Maybe Text
scopeRefusal top =
    case (correlated, joined) of
        (_ : _, _) -> Just "correlated subquery under NOT EXISTS"
        (_, _ : _) -> Just "aggregate alias joined with a pattern"
        _ -> Nothing
  where
    everywhere = occurrences top
    correlated =
        [ name
        | inner <- notExistsGroups (queryWhere top)
        , sub <- subqueriesIn inner
        , name <- queryProjection sub
        , name /= "this"
        , times name everywhere > times name (inGroup inner)
        ]
    times name = length . filter (== name)
    notExistsGroups (Group subqueries _ filters) =
        concatMap (notExistsGroups . queryWhere) subqueries
            <> concat [inner : notExistsGroups inner | NotExists inner <- filters]
    subqueriesIn (Group subqueries _ filters) =
        concat [sub : subqueriesIn (queryWhere sub) | sub <- subqueries]
            <> concat [subqueriesIn inner | NotExists inner <- filters]
    joined = within [] (queryWhere top)
    within outer (Group subqueries patterns filters) =
        [ alias
        | sub <- subqueries
        , alias <- map totalAs (queryTotals sub)
        , alias `elem` here
        ]
            <> concat [within here (queryWhere sub) | sub <- subqueries]
            <> concat [within here inner | NotExists inner <- filters]
      where
        here = outer <> patternVariables patterns
