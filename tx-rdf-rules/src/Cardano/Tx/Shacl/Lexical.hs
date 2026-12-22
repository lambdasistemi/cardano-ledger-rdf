{- | The terminals Turtle and SPARQL share: white space and comments,
IRI references, prefixed names, blank-node labels, strings, language
tags and numbers.
-}
module Cardano.Tx.Shacl.Lexical (
    Parser,
    Fault (..),
    runLexical,
    lexPrefix,
    bareWord,
    writeLocalName,
    sc,
    lexeme,
    symbol,
    keyword,
    keywordCI,
    iriRef,
    prefixedName,
    blankLabel,
    stringLiteral,
    languageTag,
    numericLiteral,
    varName,
    isVarStart,
    isPrefixName,
) where

import Cardano.Tx.Shacl.Rdf (xsd)
import Control.Monad (void, when)
import Data.Char (chr, isAsciiLower, isAsciiUpper, isDigit, isHexDigit)
import Data.List.NonEmpty qualified as NonEmpty
import Data.Maybe (isJust)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Read qualified as Read
import Text.Megaparsec
import Text.Megaparsec.Char

-- | A parser over a text, giving up with a 'Fault'.
type Parser = Parsec Fault Text

-- | Why a parser gave up, beyond not matching the grammar.
data Fault
    = -- | A problem described in words.
      Complaint Text
    | -- | A construct outside the subset, by name.
      NotSupported Text
    | -- | Nesting past the limit.
      TooDeep
    deriving stock (Eq, Ord, Show)

instance ShowErrorComponent Fault where
    showErrorComponent = \case
        Complaint what -> Text.unpack what
        NotSupported what -> "unsupported construct: " <> Text.unpack what
        TooDeep -> "nested too deeply"

{- | Runs a parser over a whole document. A failure carries the line it
happened on and either the fault raised or the grammar's complaint.
-}
runLexical ::
    Parser a -> Text -> Either (Int, Either Fault Text) a
runLexical parser input =
    case runParser (sc *> parser <* eof) "" input of
        Right value -> Right value
        Left bundle ->
            let (located, _) =
                    attachSourcePos
                        errorOffset
                        (bundleErrors bundle)
                        (bundlePosState bundle)
                (problem, position) = NonEmpty.head located
             in Left (unPos (sourceLine position), explain problem)
  where
    explain :: ParseError Text Fault -> Either Fault Text
    explain problem@(FancyError _ fancies) =
        case [fault | ErrorCustom fault <- Set.toList fancies] of
            fault : _ -> Left fault
            [] -> Right (oneLine problem)
    explain problem = Right (oneLine problem)
    oneLine =
        Text.intercalate "; "
            . Text.lines
            . Text.pack
            . parseErrorTextPretty

{- | Runs a terminal at the start of a text, for a reader that takes one
token at a time: the value, the text it took, white space and comments
after it included, and the text left.
-}
lexPrefix :: Parser a -> Text -> Maybe (a, Text, Text)
lexPrefix parser input =
    case runParser taking "" input of
        Right (value, taken, rest) ->
            Just (value, Text.take taken input, rest)
        Left _ -> Nothing
  where
    taking = (,,) <$> parser <*> getOffset <*> getInput

-- | A run of name characters that is no prefixed name.
bareWord :: Parser Text
bareWord = lexeme $ takeWhile1P Nothing isNameChar

{- | Reads white space, which is a space, a tab, a carriage return or a
newline, and comments, each from @#@ up to a carriage return or a
newline. It may read nothing.
-}
sc :: Parser ()
sc = skipMany (blank <|> comment)
  where
    blank = void (takeWhile1P Nothing (`elem` [' ', '\t', '\r', '\n']))
    comment =
        void (char '#' *> takeWhileP Nothing (\c -> c /= '\n' && c /= '\r'))

{- | Reads what the given parser reads, then the white space and comments
after it.
-}
lexeme :: Parser a -> Parser a
lexeme = (<* sc)

{- | Reads exactly this text, whatever follows it, then the white space
and comments after it.
-}
symbol :: Text -> Parser ()
symbol = lexeme . void . string

-- | A case-sensitive word that is not the start of a longer name.
keyword :: Text -> Parser ()
keyword word = lexeme . try $ string word *> notInName

-- | A case-insensitive word that is not the start of a longer name.
keywordCI :: Text -> Parser ()
keywordCI word = lexeme . try $ string' word *> notInName

notInName :: Parser ()
notInName =
    notFollowedBy (satisfy (\c -> isNameChar c || c == ':'))

isBaseChar :: Char -> Bool
isBaseChar c =
    isAsciiUpper c
        || isAsciiLower c
        || any
            (\(from, to) -> c >= from && c <= to)
            [ ('\x00C0', '\x00D6')
            , ('\x00D8', '\x00F6')
            , ('\x00F8', '\x02FF')
            , ('\x0370', '\x037D')
            , ('\x037F', '\x1FFF')
            , ('\x200C', '\x200D')
            , ('\x2070', '\x218F')
            , ('\x2C00', '\x2FEF')
            , ('\x3001', '\xD7FF')
            , ('\xF900', '\xFDCF')
            , ('\xFDF0', '\xFFFD')
            , ('\x10000', '\xEFFFF')
            ]

isStartChar :: Char -> Bool
isStartChar c = isBaseChar c || c == '_'

isNameChar :: Char -> Bool
isNameChar c =
    isStartChar c
        || c == '-'
        || isDigit c
        || c == '\x00B7'
        || (c >= '\x0300' && c <= '\x036F')
        || (c >= '\x203F' && c <= '\x2040')

-- | @<…>@, with @\\u@ escapes decoded. The result may be relative.
iriRef :: Parser Text
iriRef = lexeme $ do
    _ <- char '<'
    parts <-
        many $
            takeWhile1P Nothing allowed
                <|> do
                    _ <- char '\\'
                    c <- unicodeEscape
                    if allowed c
                        then pure (Text.singleton c)
                        else fail "escaped character not allowed in an IRI"
    _ <- char '>'
    pure (Text.concat parts)
  where
    allowed c = c > ' ' && c `notElem` ("<>\"{}|^`\\" :: String)

unicodeEscape :: Parser Char
unicodeEscape = hexed 'u' 4 <|> hexed 'U' 8
  where
    hexed marker size = do
        _ <- char marker
        digits <- count size (satisfy isHexDigit)
        case Read.hexadecimal (Text.pack digits) of
            Right (code, _)
                | code <= (0x10FFFF :: Integer)
                , code < 0xD800 || code > 0xDFFF ->
                    pure (chr (fromInteger code))
            _ -> fail "not a Unicode scalar value"

-- | @prefix:local@, as the two parts, escapes in the local part decoded.
prefixedName :: Parser (Text, Text)
prefixedName = lexeme $ do
    prefix <- try (option "" prefixPart <* char ':')
    local <- option "" localPart
    pure (prefix, local)
  where
    prefixPart = do
        first <- satisfy isBaseChar
        rest <- dotted (takeWhile1P Nothing isNameChar)
        pure (Text.cons first rest)
    localPart = do
        first <-
            unit (\c -> isStartChar c || isDigit c || c == ':')
        rest <- dotted (unit (\c -> isNameChar c || c == ':'))
        pure (first <> rest)
    unit accept =
        (Text.singleton <$> satisfy accept) <|> percent <|> escaped
    percent = do
        _ <- char '%'
        high <- satisfy isHexDigit
        low <- satisfy isHexDigit
        pure (Text.pack ['%', high, low])
    escaped = do
        _ <- char '\\'
        Text.singleton <$> satisfy (`elem` localEscapes)

-- | What a local name may hold after a backslash.
localEscapes :: String
localEscapes = "_~.-!$&'()*+,;=/?#@%"

{- | A local name as a prefixed name writes it: 'prefixedName' reads the
result back as the name. A character is escaped only where Turtle asks for
it, so a name of letters, digits, @_@, inner @-@ and inner @.@ is itself.
-}
writeLocalName :: Text -> Text
writeLocalName local =
    Text.concat (zipWith write [0 ..] (Text.unpack local))
  where
    end = Text.length local - 1
    write position c
        | c == '%' && percentAt position = Text.singleton c
        | c == '.' && position /= 0 && position /= end = Text.singleton c
        | c == ':' || isStartChar c || isDigit c = Text.singleton c
        | position /= 0 && isNameChar c = Text.singleton c
        | c `elem` localEscapes = Text.pack ['\\', c]
        | otherwise = Text.singleton c
    percentAt position =
        let digits = Text.take 2 (Text.drop (position + 1) local)
         in Text.length digits == 2 && Text.all isHexDigit digits

-- | Name characters in which dots may appear, but not at the end.
dotted :: Parser Text -> Parser Text
dotted unit =
    Text.concat
        <$> many
            ( try
                ( (<>)
                    <$> takeWhileP Nothing (== '.')
                    <*> unit
                )
            )

-- | @_:label@.
blankLabel :: Parser Text
blankLabel = lexeme $ do
    _ <- string "_:"
    first <- satisfy (\c -> isStartChar c || isDigit c)
    rest <- dotted (takeWhile1P Nothing isNameChar)
    pure (Text.cons first rest)

-- | A string in any of the four quoting forms, escapes decoded.
stringLiteral :: Parser Text
stringLiteral =
    lexeme $
        long '"' <|> long '\'' <|> short '"' <|> short '\''
  where
    long q = do
        let fence = Text.replicate 3 (Text.singleton q)
        _ <- string fence
        parts <-
            many $
                takeWhile1P Nothing (\c -> c /= q && c /= '\\')
                    <|> (Text.singleton <$> escape)
                    <|> try
                        ( Text.pack
                            <$> count' 1 2 (char q)
                            <* lookAhead (satisfy (/= q))
                        )
        _ <- string fence
        pure (Text.concat parts)
    short q = do
        _ <- char q
        parts <-
            many $
                takeWhile1P
                    Nothing
                    (\c -> c /= q && c `notElem` ['\\', '\n', '\r'])
                    <|> (Text.singleton <$> escape)
        _ <- char q
        pure (Text.concat parts)
    escape = do
        _ <- char '\\'
        choice
            [ '\t' <$ char 't'
            , '\b' <$ char 'b'
            , '\n' <$ char 'n'
            , '\r' <$ char 'r'
            , '\f' <$ char 'f'
            , '"' <$ char '"'
            , '\'' <$ char '\''
            , '\\' <$ char '\\'
            , unicodeEscape
            ]

-- | @\@tag@, in lower case.
languageTag :: Parser Text
languageTag = lexeme $ do
    _ <- char '@'
    first <- takeWhile1P Nothing isLetter
    rest <-
        many $
            Text.cons
                <$> char '-'
                <*> takeWhile1P Nothing (\c -> isLetter c || isDigit c)
    pure (Text.toLower (Text.concat (first : rest)))
  where
    isLetter c = isAsciiUpper c || isAsciiLower c

-- | An integer or decimal shorthand, as lexical form and datatype.
numericLiteral :: Parser (Text, Text)
numericLiteral = lexeme $ do
    (sign, whole, fraction) <- try $ do
        sign <- option "" (string "+" <|> string "-")
        whole <- takeWhileP Nothing isDigit
        fraction <-
            optional . try $
                char '.' *> takeWhile1P Nothing isDigit
        if Text.null whole && null fraction
            then empty
            else pure (sign, whole, fraction)
    exponent' <-
        optional . try . lookAhead $
            oneOf ['e', 'E'] *> optional (oneOf ['+', '-']) *> digitChar
    when (isJust exponent') $
        customFailure (NotSupported "double literal")
    pure $ case fraction of
        Nothing -> (sign <> whole, xsd "integer")
        Just digits -> (sign <> whole <> "." <> digits, xsd "decimal")

-- | The name of a SPARQL variable, without its @?@ or @$@.
varName :: Parser Text
varName =
    Text.cons
        <$> satisfy isVarStart
        <*> takeWhileP Nothing (\c -> isNameChar c && c /= '-')

-- | Whether a variable name may start with this character.
isVarStart :: Char -> Bool
isVarStart c = isStartChar c || isDigit c

-- | Whether a text is a prefix name; the empty prefix is one.
isPrefixName :: Text -> Bool
isPrefixName name = case Text.uncons name of
    Nothing -> True
    Just (first, rest) ->
        isBaseChar first
            && Text.all (\c -> isNameChar c || c == '.') rest
            && not ("." `Text.isSuffixOf` name)
