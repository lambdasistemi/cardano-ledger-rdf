{- |
Module      : Cardano.Tx.RuleSet.Manifest
Description : The manifest @rule-set.json@ of a rule set package.
License     : Apache-2.0

One UTF-8 JSON object. Unknown keys, repeated keys, missing keys and
values of the wrong form are refused, naming the key; a @format@ other
than @1@ is refused as an unknown format version; every path is a
relative path inside the package.
-}
module Cardano.Tx.RuleSet.Manifest (
    manifestFileName,
    Manifest (..),
    RuleEntry (..),
    ExampleEntry (..),
    parseManifest,
) where

import Cardano.Tx.RuleSet.Types (
    EvidenceName (..),
    PackageRefusal (..),
    RefusalFile (..),
    RefusalReason (..),
    evidenceNames,
    quoteText,
 )
import Control.Monad (forM, forM_, unless, when, zipWithM)
import Data.Aeson (Value (..))
import Data.Aeson qualified as Aeson
import Data.Aeson.Decoding (toEitherValue)
import Data.Aeson.Decoding.ByteString (bsToTokens)
import Data.Aeson.Decoding.Tokens (
    TkArray (..),
    TkRecord (..),
    Tokens (..),
 )
import Data.Aeson.Key (Key)
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap (KeyMap)
import Data.Aeson.KeyMap qualified as KeyMap
import Data.Bifunctor (first)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as LBS
import Data.Char (isAsciiLower, isDigit, isPrint)
import Data.Foldable (toList)
import Data.List (sort)
import Data.Maybe (fromMaybe)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding

-- | The manifest of a package, at its root.
manifestFileName :: FilePath
manifestFileName = "rule-set.json"

-- | A manifest after every check that needs no other file.
data Manifest = Manifest
    { manifestName :: Text
    -- ^ lowercase letters, digits and @-@
    , manifestVersion :: Text
    -- ^ non-empty
    , manifestVocabulary :: (Text, Text)
    -- ^ ontology IRI and version
    , manifestEvidence :: [EvidenceName]
    -- ^ distinct, in manifest order
    , manifestOverlay :: Maybe FilePath
    -- ^ package-relative path
    , manifestBlueprints :: [(Text, FilePath)]
    -- ^ script hash (56 lowercase hex digits) and blueprint path
    , manifestRules :: [RuleEntry]
    -- ^ at least one
    }
    deriving stock (Eq, Show)

-- | One entry of @rules@.
data RuleEntry = RuleEntry
    { ruleEntryFile :: FilePath
    -- ^ ends in @.shacl.ttl@
    , ruleEntryViolating :: [ExampleEntry]
    -- ^ non-empty
    , ruleEntrySatisfying :: [ExampleEntry]
    -- ^ non-empty
    }
    deriving stock (Eq, Show)

-- | One example of a rule.
data ExampleEntry = ExampleEntry
    { exampleEntryTransaction :: FilePath
    -- ^ the transaction file
    , exampleEntryProducers :: [FilePath]
    -- ^ transaction files whose outputs resolve its inputs
    }
    deriving stock (Eq, Show)

type Parse = Either RefusalReason

malformed :: Text -> Parse a
malformed = Left . MalformedManifest

-- | Reads the manifest bytes. A refusal names the manifest file.
parseManifest :: ByteString -> Either PackageRefusal Manifest
parseManifest bytes =
    first (PackageRefusal (AtFile manifestFileName)) (parse bytes)

parse :: ByteString -> Parse Manifest
parse bytes = do
    (value, repeated) <- either malformed Right (readJson bytes)
    forM_ (take 1 repeated) $ \key ->
        malformed ("repeated key " <> quoteText (Key.toText key))
    top <- case value of
        Object object -> Right object
        _ -> malformed "the manifest is not a JSON object"
    forM_ (KeyMap.lookup "format" top) $ \format ->
        unless (format == Number 1) . Left . UnknownFormatVersion $
            renderValue format
    fields <-
        keys
            ""
            ["format", "name", "version", "vocabulary", "evidence", "rules"]
            ["overlay", "blueprints"]
            top
    name <- text "name" (field fields "name") >>= validName
    version <- text "version" (field fields "version") >>= nonEmpty "version"
    vocabulary <- vocabularyOf (field fields "vocabulary")
    evidence <- evidenceOf (field fields "evidence")
    overlay <- traverse (path "overlay") (KeyMap.lookup "overlay" top)
    when (OverlayEvidence `elem` evidence && null overlay) $
        malformed "evidence: \"overlay\" needs an \"overlay\" file"
    blueprints <- case KeyMap.lookup "blueprints" top of
        Nothing -> Right []
        Just (Array entries) ->
            zipWithM blueprintEntry [0 :: Int ..] (toList entries)
        Just _ -> malformed "blueprints: not a list"
    forM_ (firstRepeated (map fst blueprints)) $ \script ->
        malformed ("blueprints: the script " <> quoteText script <> " is given two blueprints")
    rules <- case field fields "rules" of
        Array entries -> do
            when (null entries) $ malformed "rules: empty, a package needs at least one rule"
            zipWithM ruleEntry [0 :: Int ..] (toList entries)
        _ -> malformed "rules: not a list"
    forM_ (firstRepeated (map ruleEntryFile rules)) $ \file ->
        malformed ("rules: the file " <> quoteText (Text.pack file) <> " is listed twice")
    pure
        Manifest
            { manifestName = name
            , manifestVersion = version
            , manifestVocabulary = vocabulary
            , manifestEvidence = evidence
            , manifestOverlay = overlay
            , manifestBlueprints = blueprints
            , manifestRules = rules
            }
  where
    field fields key = fromMaybe Null (KeyMap.lookup (Key.fromText key) fields)
    validName name
        | not (Text.null name)
            && Text.all (\c -> isAsciiLower c || isDigit c || c == '-') name =
            Right name
        | otherwise =
            malformed "name: lowercase letters, digits and - only, and not empty"

-- | Checks the keys of an object: none unknown, none missing.
keys :: Text -> [Text] -> [Text] -> KeyMap Value -> Parse (KeyMap Value)
keys context required optional object = do
    let present = sort (map Key.toText (KeyMap.keys object))
        known = required <> optional
    mapM_
        (\key -> malformed (here <> "unknown key " <> quoteText key))
        (take 1 [key | key <- present, key `notElem` known])
    mapM_
        (\key -> malformed (here <> "missing key " <> quoteText key))
        (take 1 [key | key <- required, key `notElem` present])
    pure object
  where
    here = if Text.null context then "" else context <> ": "

text :: Text -> Value -> Parse Text
text context = \case
    String value -> Right value
    _ -> malformed (context <> ": not a text")

nonEmpty :: Text -> Text -> Parse Text
nonEmpty context value
    | Text.null value = malformed (context <> ": empty")
    | otherwise = Right value

vocabularyOf :: Value -> Parse (Text, Text)
vocabularyOf = \case
    Object object -> do
        fields <- keys "vocabulary" ["iri", "version"] [] object
        iri <- text "vocabulary.iri" (get fields "iri")
        version <- text "vocabulary.version" (get fields "version")
        pure (iri, version)
    _ -> malformed "vocabulary: not an object with iri and version"
  where
    get fields key = fromMaybe Null (KeyMap.lookup key fields)

evidenceOf :: Value -> Parse [EvidenceName]
evidenceOf = \case
    Array items -> do
        names <- forM (toList items) $ \case
            String name -> case lookup name evidenceNames of
                Just evidence -> Right (name, evidence)
                Nothing ->
                    malformed ("evidence: unknown name " <> quoteText name)
            _ -> malformed "evidence: a name is not a text"
        mapM_
            (\name -> malformed ("evidence: repeated name " <> quoteText name))
            (take 1 (firstRepeated (map fst names)))
        pure (map snd names)
    _ -> malformed "evidence: not a list"

blueprintEntry :: Int -> Value -> Parse (Text, FilePath)
blueprintEntry index = \case
    Object object -> do
        fields <- keys context ["script", "file"] [] object
        script <- text (context <> ".script") (get fields "script")
        unless (Text.length script == 56 && Text.all lowerHex script) $
            malformed (context <> ".script: 56 lowercase hex digits expected")
        file <- path (context <> ".file") (get fields "file")
        pure (script, file)
    _ -> malformed (context <> ": not an object")
  where
    context = "blueprints[" <> Text.pack (show index) <> "]"
    get fields key = fromMaybe Null (KeyMap.lookup key fields)

ruleEntry :: Int -> Value -> Parse RuleEntry
ruleEntry index = \case
    Object object -> do
        fields <- keys context ["file", "examples"] [] object
        file <- path (context <> ".file") (get fields "file")
        unless (".shacl.ttl" `Text.isSuffixOf` Text.pack file) $
            malformed (context <> ".file: a rule file ends in .shacl.ttl")
        (violating, satisfying) <- case get fields "examples" of
            Object examples -> do
                kinds <-
                    keys
                        (context <> ".examples")
                        ["violating", "satisfying"]
                        []
                        examples
                (,)
                    <$> exampleList (context <> ".examples.violating") (get kinds "violating")
                    <*> exampleList (context <> ".examples.satisfying") (get kinds "satisfying")
            _ -> malformed (context <> ".examples: not an object")
        pure (RuleEntry file violating satisfying)
    _ -> malformed (context <> ": not an object")
  where
    context = "rules[" <> Text.pack (show index) <> "]"
    get fields key = fromMaybe Null (KeyMap.lookup key fields)

exampleList :: Text -> Value -> Parse [ExampleEntry]
exampleList context = \case
    Array items
        | null items -> malformed (context <> ": empty, at least one example")
        | otherwise ->
            zipWithM exampleEntry [0 :: Int ..] (toList items)
    _ -> malformed (context <> ": not a list")
  where
    exampleEntry index = \case
        Object object -> do
            let here = context <> "[" <> Text.pack (show index) <> "]"
            fields <- keys here ["transaction"] ["producers"] object
            transaction <-
                path (here <> ".transaction") (get fields "transaction")
            producers <- case KeyMap.lookup "producers" fields of
                Nothing -> Right []
                Just (Array files) ->
                    forM (toList files) (path (here <> ".producers"))
                Just _ -> malformed (here <> ".producers: not a list")
            pure (ExampleEntry transaction producers)
        _ -> malformed (context <> ": an example is not an object")
    get fields key = fromMaybe Null (KeyMap.lookup key fields)

{- | A relative path with @/@ separators: no empty, @.@ or @..@ segment, no
leading @/@, no backslash and no unprintable character. Anything else
leaves the package.
-}
path :: Text -> Value -> Parse FilePath
path context = \case
    String value
        | relativePath value -> Right (Text.unpack value)
        | otherwise -> Left (PathEscapesPackage value)
    _ -> malformed (context <> ": not a path text")
  where
    relativePath value =
        not (Text.null value)
            && Text.all (\c -> isPrint c && c /= '\\') value
            && all (`notElem` ["", ".", ".."]) (Text.splitOn "/" value)

lowerHex :: Char -> Bool
lowerHex c = c `elem` ("0123456789abcdef" :: String)

firstRepeated :: (Ord a) => [a] -> [a]
firstRepeated = go Set.empty
  where
    go _ [] = []
    go seen (x : rest)
        | x `Set.member` seen = [x]
        | otherwise = go (Set.insert x seen) rest

renderValue :: Value -> Text
renderValue = TextEncoding.decodeUtf8 . LBS.toStrict . Aeson.encode

{- | The JSON value of the bytes and the keys an object repeats, which the
value cannot show (it keeps the last).
-}
readJson :: ByteString -> Either Text (Value, [Key])
readJson bytes = do
    let tokens = bsToTokens bytes
    (value, rest) <- first Text.pack (toEitherValue tokens)
    unless (BS.all (`elem` [0x20, 0x09, 0x0a, 0x0d]) rest) $
        Left "text after the JSON value"
    (repeated, _) <- first Text.pack (repeatedKeys tokens)
    pure (value, repeated)

-- | Every key an object of the token stream writes twice.
repeatedKeys :: Tokens k String -> Either String ([Key], k)
repeatedKeys = \case
    TkLit _ k -> Right ([], k)
    TkText _ k -> Right ([], k)
    TkNumber _ k -> Right ([], k)
    TkArrayOpen items -> inArray items
    TkRecordOpen pairs -> inRecord Set.empty [] pairs
    TkErr problem -> Left problem
  where
    inArray = \case
        TkItem item -> do
            (found, rest) <- repeatedKeys item
            (more, k) <- inArray rest
            Right (found <> more, k)
        TkArrayEnd k -> Right ([], k)
        TkArrayErr problem -> Left problem
    inRecord seen found = \case
        TkPair key value -> do
            (inner, rest) <- repeatedKeys value
            let again = [key | key `Set.member` seen]
            inRecord (Set.insert key seen) (found <> again <> inner) rest
        TkRecordEnd k -> Right (found, k)
        TkRecordErr problem -> Left problem
