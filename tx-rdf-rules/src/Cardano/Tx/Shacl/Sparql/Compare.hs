{- | The comparisons of a filter. A comparison is answered, is a type
error (which makes the filter false), or lies outside the subset.
-}
module Cardano.Tx.Shacl.Sparql.Compare (
    compareTerms,
    integerOf,
    integerTerm,
) where

import Cardano.Tx.Shacl.Rdf
import Cardano.Tx.Shacl.Refusal (Reason (..))
import Cardano.Tx.Shacl.Sparql.Syntax (Comparison (..))
import Data.Char (isDigit)
import Data.List (find)
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Data.Text qualified as Text

-- | What a literal denotes, as far as this subset knows.
data Value
    = Number Integer
    | Truth Bool
    | -- | a plain or language-tagged string
      Words
    | -- | a value space this subset does not implement
      Foreign Text
    | -- | an unknown datatype or an ill-formed lexical form
      Opaque

{- | The integer a term denotes, where @what@ names the operation in the
refusal: @Nothing@ is a type error, a decimal, a floating point number
or any other value space this subset does not implement refuses.
-}
integerOf :: Text -> Term -> Either Reason (Maybe Integer)
integerOf what = \case
    Lit literal -> case value literal of
        Number n -> Right (Just n)
        Foreign datatype ->
            Left (Unsupported (what <> " <" <> datatype <> "> literals"))
        _ -> Right Nothing
    _ -> Right Nothing

-- | The @xsd:integer@ literal of an integer, in canonical lexical form.
integerTerm :: Integer -> Term
integerTerm n = Lit (Literal (Text.pack (show n)) (xsd "integer") Nothing)

-- | Whether the comparison holds; a type error does not hold.
compareTerms :: Comparison -> Term -> Term -> Either Reason Bool
compareTerms = \case
    Equal -> \a b -> fromMaybe False <$> equal a b
    NotEqual -> \a b -> maybe False not <$> equal a b
    Less -> ordered (<)
    LessOrEqual -> ordered (<=)
    Greater -> ordered (>)
    GreaterOrEqual -> ordered (>=)

-- | 'Nothing' is a type error.
equal :: Term -> Term -> Either Reason (Maybe Bool)
equal a b
    | a == b, Lit l <- a, floating l = outside (literalDatatype l)
    | a == b = Right (Just True)
    | Lit x <- a
    , Lit y <- b =
        case (value x, value y) of
            (Foreign datatype, _) -> outside datatype
            (_, Foreign datatype) -> outside datatype
            (Opaque, _) -> Right Nothing
            (_, Opaque) -> Right Nothing
            (Number m, Number n) -> Right (Just (m == n))
            (Truth p, Truth q) -> Right (Just (p == q))
            _ -> Right (Just False)
    | otherwise = Right (Just False)
  where
    floating l =
        literalDatatype l `elem` [xsd "float", xsd "double"]

ordered ::
    (Integer -> Integer -> Bool) -> Term -> Term -> Either Reason Bool
ordered holds a b =
    case (a, b) of
        (Lit x, Lit y) ->
            case (value x, value y) of
                (Number m, Number n) -> Right (holds m n)
                _ | a == b -> outside (literalDatatype x)
                (Opaque, _) -> Right False
                (_, Opaque) -> Right False
                (Number _, Words) -> Right False
                (Words, Number _) -> Right False
                (Number _, Truth _) -> Right False
                (Truth _, Number _) -> Right False
                (Number _, _) -> outside (literalDatatype y)
                _ -> outside (literalDatatype x)
        _
            | a == b ->
                Left (Unsupported "comparison ordering IRIs or blank nodes")
            | otherwise -> Right False

outside :: Text -> Either Reason a
outside datatype =
    Left (Unsupported ("comparison of <" <> datatype <> "> literals"))

value :: Literal -> Value
value (Literal lexical datatype _)
    | datatype == xsd "string" || datatype == rdfLangString = Words
    | datatype == xsd "boolean" =
        spelled $ \case
            "true" -> Just (Truth True)
            "1" -> Just (Truth True)
            "false" -> Just (Truth False)
            "0" -> Just (Truth False)
            _ -> Nothing
    | Just range <- lookup datatype integerTypes =
        spelled $ \text -> do
            n <- integer text
            if range n then Just (Number n) else Nothing
    | Just _ <- find ((== datatype) . xsd) unimplemented =
        Foreign datatype
    | otherwise = Opaque
  where
    -- white space around a number is collapsed by some engines
    spelled reading =
        case reading lexical of
            Just found -> found
            Nothing
                | Just _ <- reading (Text.strip lexical) ->
                    Foreign datatype
                | otherwise -> Opaque
    unimplemented =
        [ "decimal"
        , "float"
        , "double"
        , "dateTime"
        , "dateTimeStamp"
        , "date"
        , "time"
        , "duration"
        , "yearMonthDuration"
        , "dayTimeDuration"
        , "gYear"
        , "gYearMonth"
        , "gMonth"
        , "gMonthDay"
        , "gDay"
        ]

integer :: Text -> Maybe Integer
integer text =
    case Text.uncons text of
        Just ('-', rest) -> negate <$> digits rest
        Just ('+', rest) -> digits rest
        _ -> digits text
  where
    digits found
        | not (Text.null found)
        , Text.all isDigit found =
            Just (Text.foldl' step 0 found)
        | otherwise = Nothing
    step n c = n * 10 + toInteger (fromEnum c - fromEnum '0')

integerTypes :: [(Text, Integer -> Bool)]
integerTypes =
    [ (xsd "integer", const True)
    , (xsd "long", within 63)
    , (xsd "int", within 31)
    , (xsd "short", within 15)
    , (xsd "byte", within 7)
    , (xsd "nonNegativeInteger", (>= 0))
    , (xsd "positiveInteger", (> 0))
    , (xsd "nonPositiveInteger", (<= 0))
    , (xsd "negativeInteger", (< 0))
    , (xsd "unsignedLong", below 64)
    , (xsd "unsignedInt", below 32)
    , (xsd "unsignedShort", below 16)
    , (xsd "unsignedByte", below 8)
    ]
  where
    within :: Int -> Integer -> Bool
    within bits n = n >= negate (2 ^ bits) && n < 2 ^ bits
    below :: Int -> Integer -> Bool
    below bits n = n >= 0 && n < 2 ^ bits
