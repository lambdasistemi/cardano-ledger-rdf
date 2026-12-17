{- | Reference resolution of RFC 3986, section 5, as Turtle's @\@base@
requires it.
-}
module Cardano.Tx.Shacl.Iri (
    resolveIri,
    isAbsoluteIri,
) where

import Control.Applicative ((<|>))
import Data.Char (isAsciiLower, isAsciiUpper, isDigit)
import Data.Text (Text)
import Data.Text qualified as Text

data Parts = Parts
    { scheme :: Maybe Text
    , authority :: Maybe Text
    , path :: Text
    , query :: Maybe Text
    , fragment :: Maybe Text
    }

split :: Text -> Parts
split reference =
    Parts schemePart authorityPart pathPart queryPart fragmentPart
  where
    (beforeFragment, fragmentRest) = Text.breakOn "#" reference
    fragmentPart = Text.stripPrefix "#" fragmentRest
    (beforeQuery, queryRest) = Text.breakOn "?" beforeFragment
    queryPart = Text.stripPrefix "?" queryRest
    (schemePart, hierarchical) =
        case Text.breakOn ":" beforeQuery of
            (candidate, rest)
                | not (Text.null rest)
                , isScheme candidate ->
                    (Just candidate, Text.drop 1 rest)
            _ -> (Nothing, beforeQuery)
    (authorityPart, pathPart) =
        case Text.stripPrefix "//" hierarchical of
            Just rest ->
                let (found, after) = Text.break (== '/') rest
                 in (Just found, after)
            Nothing -> (Nothing, hierarchical)
    isScheme text = case Text.uncons text of
        Just (first, rest) ->
            isLetter first
                && Text.all
                    (\c -> isLetter c || isDigit c || c `elem` ['+', '-', '.'])
                    rest
        Nothing -> False
    isLetter c = isAsciiLower c || isAsciiUpper c

join :: Parts -> Text
join (Parts s a p q f) =
    maybe "" (<> ":") s
        <> maybe "" ("//" <>) a
        <> p
        <> maybe "" ("?" <>) q
        <> maybe "" ("#" <>) f

{- | An absolute IRI is returned as written. A relative one is resolved
against the base; without a base there is no answer.
-}
resolveIri :: Maybe Text -> Text -> Maybe Text
resolveIri base reference
    | Just _ <- scheme parts = Just reference
    | otherwise = join . against . split <$> base
  where
    parts = split reference
    against from
        | Just _ <- authority parts =
            parts{scheme = scheme from, path = dotless (path parts)}
        | Text.null (path parts) =
            from
                { query = query parts <|> query from
                , fragment = fragment parts
                }
        | otherwise =
            parts
                { scheme = scheme from
                , authority = authority from
                , path = dotless (merged from)
                }
    merged from
        | "/" `Text.isPrefixOf` path parts = path parts
        | Just _ <- authority from
        , Text.null (path from) =
            "/" <> path parts
        | otherwise =
            Text.dropWhileEnd (/= '/') (path from) <> path parts

-- | Removes @.@ and @..@ segments.
dotless :: Text -> Text
dotless whole = Text.intercalate "/" (go [] (Text.splitOn "/" whole))
  where
    -- the list of kept segments is reversed
    go kept = \case
        [] -> reverse kept
        "." : rest -> go (closing rest kept) rest
        ".." : rest -> go (closing rest (up kept)) rest
        segment : rest -> go (segment : kept) rest
    up [""] = [""]
    up kept = drop 1 kept
    closing [] kept = "" : kept
    closing _ kept = kept

-- | Whether a text is an IRI that has a scheme.
isAbsoluteIri :: Text -> Bool
isAbsoluteIri text =
    Text.all allowed text && resolveIri Nothing text == Just text
  where
    allowed c = c > ' ' && c `notElem` ("<>\"{}|^`\\" :: String)
