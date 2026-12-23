{-# LANGUAGE AllowAmbiguousTypes #-}
{-# OPTIONS_GHC -Wno-orphans #-}

{- |
Module      : Fixtures.RuleSet.Conformance
Description : The conformance suite of rule set package format 1, as data.
License     : Apache-2.0

@test\/fixtures\/rule-set-packages\/conformance.json@ is the one place that
states expected outcomes and identities. This module reads it, loads a
case with the loader and compares. The comparison and coverage functions
are pure, so the specification can run them on altered data and show that
they report it.

The refusal reasons are the constructors of 'RefusalReason', read from the
type: none is listed here by hand but in 'reasonName', which the compiler
keeps total.
-}
module Fixtures.RuleSet.Conformance (
    -- * The index
    ConformanceIndex (..),
    ConformanceCase (..),
    BuiltCase (..),
    Outcome (..),
    indexRoot,
    readIndex,
    parseIndex,

    -- * Running a case
    Observed (..),
    casePath,
    runCase,
    observe,

    -- * The refusals no directory can hold
    builders,
    runBuilt,
    unreadableCase,

    -- * Comparing
    caseFailures,
    uncoveredReasons,
    unlistedPackages,
    packageEntries,
    reasonName,
    reasonConstructors,
    constructorName,
) where

import Control.Monad (forM, unless, (>=>))
import Data.Aeson (Value (..))
import Data.Aeson.Decoding (toEitherValue)
import Data.Aeson.Decoding.ByteString (bsToTokens)
import Data.Aeson.Decoding.Tokens (
    TkArray (..),
    TkRecord (..),
    Tokens (..),
 )
import Data.Aeson.Key (Key)
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.Aeson.Types (
    Object,
    Parser,
    parseEither,
    parseJSON,
    withObject,
    (.:),
 )
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BS8
import Data.Char (GeneralCategory (Surrogate), generalCategory)
import Data.List (sort)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import GHC.Generics
import Numeric (showHex)
import System.Directory (
    doesPathExist,
    emptyPermissions,
    listDirectory,
    setPermissions,
 )
import System.FilePath (dropTrailingPathSeparator, (</>))
import System.Process (callProcess)
import System.Timeout (timeout)

import Cardano.Tx.RuleSet (
    PackageIdentity,
    PackageRefusal (..),
    RefusalFile (..),
    RefusalReason (..),
    RuleSetPackage (..),
    loadRuleSetPackage,
    parsePackageIdentity,
    renderPackageIdentity,
 )

import Fixtures.RuleSet.Support (fixturesRoot, withPackageCopy)

deriving stock instance Generic RefusalReason

-- | The directory the paths of the index are relative to.
indexRoot :: FilePath
indexRoot = fixturesRoot

-- | The whole suite.
data ConformanceIndex = ConformanceIndex
    { indexCases :: [ConformanceCase]
    -- ^ the cases a committed directory holds
    , indexBuilt :: [BuiltCase]
    -- ^ the refusals a committed directory cannot hold
    }
    deriving stock (Eq, Show)

-- | One case: a package, the pin given with it, and what loading it gives.
data ConformanceCase = ConformanceCase
    { caseName :: Text
    , casePackage :: FilePath
    -- ^ relative to the index, with @/@ separators
    , casePin :: Maybe PackageIdentity
    , caseOutcome :: Outcome
    }
    deriving stock (Eq, Show)

-- | What a case expects.
data Outcome
    = -- | the package loads with this identity
      Loads PackageIdentity
    | -- | it is refused for this reason at this file, the root when absent
      RefusedAs Text (Maybe FilePath)
    deriving stock (Eq, Show)

-- | A refusal the specification builds, because no directory can hold it.
data BuiltCase = BuiltCase
    { builtName :: Text
    , builtReason :: Text
    , builtFile :: Maybe FilePath
    , builtBuild :: Text
    -- ^ how to make the package, in a sentence
    }
    deriving stock (Eq, Show)

-- | The committed index.
readIndex :: IO (Either Text ConformanceIndex)
readIndex = parseIndex <$> BS.readFile (indexRoot </> "conformance.json")

{- | Reads the bytes of an index. A field it does not know, a name written
twice in an object or given to two cases, and a case with no outcome or
with two are all refused.
-}
parseIndex :: ByteString -> Either Text ConformanceIndex
parseIndex bytes = do
    let tokens = bsToTokens bytes
    (value, rest) <- either (Left . Text.pack) Right (toEitherValue tokens)
    unless (BS.all (`elem` [0x20, 0x09, 0x0a, 0x0d]) rest) $
        Left "text after the JSON value"
    (repeated, _) <- either (Left . Text.pack) Right (repeatedKeys tokens)
    unless (null repeated) $
        Left ("repeated name " <> Text.intercalate ", " (map Key.toText repeated))
    index <- either (Left . Text.pack) Right (parseEither indexValue value)
    let names =
            map caseName (indexCases index)
                <> map builtName (indexBuilt index)
    unless (Set.size (Set.fromList names) == length names) $
        Left "two cases share a name"
    pure index

indexValue :: Value -> Parser ConformanceIndex
indexValue = withObject "index" $ \object -> do
    onlyFields ["format", "cases", "built"] object
    format <- object .: "format"
    unless (format == (1 :: Int)) $ fail "the format of the index is not 1"
    ConformanceIndex
        <$> (object .: "cases" >>= mapM caseValue)
        <*> (object .: "built" >>= mapM builtValue)

caseValue :: Value -> Parser ConformanceCase
caseValue = withObject "case" $ \object -> do
    onlyFields ["name", "package", "pin", "loads", "refused"] object
    name <- object .: "name"
    package <- object .: "package"
    pin <- optionalField "pin" (parseJSON >=> identity) object
    loads <- optionalField "loads" pure object
    refused <- optionalField "refused" pure object
    outcome <- case (loads, refused) of
        (Just expected, Nothing) -> loadsValue expected
        (Nothing, Just expected) -> refusedValue expected
        _ -> fail (Text.unpack name <> ": a case has exactly one outcome")
    pure (ConformanceCase name package pin outcome)
  where
    loadsValue = withObject "loads" $ \object -> do
        onlyFields ["identity"] object
        Loads <$> (object .: "identity" >>= identity)
    refusedValue = withObject "refused" $ \object -> do
        onlyFields ["reason", "file"] object
        RefusedAs <$> object .: "reason" <*> fileField object

builtValue :: Value -> Parser BuiltCase
builtValue = withObject "built" $ \object -> do
    onlyFields ["name", "reason", "file", "build"] object
    BuiltCase
        <$> object .: "name"
        <*> object .: "reason"
        <*> fileField object
        <*> object .: "build"

{- | A key that may be absent. One that is written is read, so @null@ is
refused unless its value can be null.
-}
optionalField :: Key -> (Value -> Parser a) -> Object -> Parser (Maybe a)
optionalField key parser object =
    traverse parser (KeyMap.lookup key object)

-- | @file@ is always written: a path, or @null@ for the package root.
fileField :: Object -> Parser (Maybe FilePath)
fileField object = do
    unless (KeyMap.member "file" object) $ fail "a refusal names a file"
    object .: "file"

identity :: Text -> Parser PackageIdentity
identity = either (fail . Text.unpack) pure . parsePackageIdentity

onlyFields :: [Key] -> Object -> Parser ()
onlyFields known object =
    case filter (`notElem` known) (KeyMap.keys object) of
        [] -> pure ()
        unknown ->
            fail ("unknown field " <> unwords (map (show . Key.toText) unknown))

-- | Every name an object of the token stream writes twice.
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

-- | What loading the package of a case gave.
data Observed
    = -- | there is nothing at the path of the case
      Absent
    | Loaded PackageIdentity
    | Refused RefusalReason (Maybe FilePath)
    deriving stock (Eq, Show)

-- | Where the package of a case is.
casePath :: ConformanceCase -> FilePath
casePath = (indexRoot </>) . casePackage

{- | Loads the package of a case with its pin. A package that is not there
is reported as such, never as a refusal of the loader.
-}
runCase :: ConformanceCase -> IO Observed
runCase conformanceCase = do
    let path = casePath conformanceCase
    present <- doesPathExist path
    if present
        then observe <$> loadRuleSetPackage (casePin conformanceCase) path
        else pure Absent

-- | A result of the loader.
observe :: Either PackageRefusal RuleSetPackage -> Observed
observe = \case
    Right package -> Loaded (packageId package)
    Left (PackageRefusal file reason) ->
        Refused reason $ case file of
            AtRoot -> Nothing
            AtFile path -> Just (asIndexed path)

{- | A path as the index writes it: a byte of a name that is not UTF-8,
which the loader keeps as the lone surrogate U+DC00 + byte, is written
@\\x{dc..}@.
-}
asIndexed :: FilePath -> FilePath
asIndexed = concatMap $ \c ->
    if generalCategory c == Surrogate
        then "\\x{" <> showHex (fromEnum c) "}"
        else [c]

-- | One line for each case that did not give what it expects.
caseFailures :: [(ConformanceCase, Observed)] -> [Text]
caseFailures results =
    [ caseName conformanceCase
        <> ": expected "
        <> expected (caseOutcome conformanceCase)
        <> ", observed "
        <> observed found
    | (conformanceCase, found) <- results
    , not (matches (caseOutcome conformanceCase) found)
    ]
  where
    matches (Loads wanted) (Loaded found) = wanted == found
    matches (RefusedAs name file) (Refused reason found) =
        name == reasonName reason && file == found
    matches _ _ = False
    expected = \case
        Loads wanted -> "to load " <> renderPackageIdentity wanted
        RefusedAs name file -> name <> at file
    observed = \case
        Absent -> "no package at the path"
        Loaded found -> "it loaded " <> renderPackageIdentity found
        Refused reason file -> reasonName reason <> at file
    at = maybe " at the root" ((" at " <>) . Text.pack . show)

{- | The constructors of 'RefusalReason', read from the type, that no
observation yields.
-}
uncoveredReasons :: [Observed] -> [Text]
uncoveredReasons observations =
    filter (`notElem` yielded) reasonConstructors
  where
    yielded = [constructorName reason | Refused reason _ <- observations]

-- | The entries of the package directories that no case names.
unlistedPackages :: ConformanceIndex -> [FilePath] -> [FilePath]
unlistedPackages index = filter (`Set.notMember` named)
  where
    named =
        Set.fromList
            (map (dropTrailingPathSeparator . casePackage) (indexCases index))

{- | Every entry of @packages@ and @invalid@, whatever it is: a case must
name each.
-}
packageEntries :: IO [FilePath]
packageEntries =
    fmap concat . forM ["packages", "invalid"] $ \directory -> do
        present <- doesPathExist (indexRoot </> directory)
        if present
            then
                map ((directory <> "/") <>) . sort
                    <$> listDirectory (indexRoot </> directory)
            else pure []

-- | The name of a reason in the index and in the reference page.
reasonName :: RefusalReason -> Text
reasonName = \case
    MalformedManifest _ -> "malformed manifest"
    UnknownFormatVersion _ -> "unknown format version"
    UnsupportedVocabulary _ _ -> "unsupported vocabulary"
    UnsupportedConstruct _ -> "unsupported construct"
    InvalidContent _ -> "invalid content"
    MissingFile -> "missing file"
    PathEscapesPackage _ -> "path escaping the package"
    SymbolicLink -> "symbolic link"
    SpecialFile -> "special file"
    IdentityMismatch _ _ -> "identity mismatch"
    UndecodableExample _ -> "undecodable example transaction"
    UnreadableFile _ -> "unreadable file"
    LimitExceeded _ -> "limit exceeded"
    UnrepresentablePath -> "unrepresentable path"

-- | The constructors of 'RefusalReason', as the type declares them.
reasonConstructors :: [Text]
reasonConstructors = constructors @(Rep RefusalReason)

-- | The constructor of a reason.
constructorName :: RefusalReason -> Text
constructorName = constructorOf . from

-- | The constructors of a generic representation.
class Constructors f where
    constructors :: [Text]
    constructorOf :: f p -> Text

instance (Constructors f) => Constructors (D1 meta f) where
    constructors = constructors @f
    constructorOf (M1 inner) = constructorOf inner

instance (Constructors f, Constructors g) => Constructors (f :+: g) where
    constructors = constructors @f <> constructors @g
    constructorOf = \case
        L1 left -> constructorOf left
        R1 right -> constructorOf right

instance (Constructor meta) => Constructors (C1 meta f) where
    constructors =
        [Text.pack (conName (undefined :: C1 meta f p))]
    constructorOf = Text.pack . conName

-- * The refusals no directory can hold

unreadableCase :: Text
unreadableCase = "file-without-read-permission"

{- | How each built case is made: the change to a temporary copy of the
@minimal@ package, answering the root to load.
-}
builders :: [(Text, FilePath -> IO FilePath)]
builders =
    [
        ( "file-name-not-utf-8"
        , \root -> do
            -- the surrogate is written to the disk as the byte E9
            BS.writeFile (root </> "caf\xDCE9.txt") ""
            pure root
        )
    ,
        ( "named-pipe-in-the-package"
        , \root -> do
            callProcess "mkfifo" [root </> "pipe"]
            pure root
        )
    ,
        ( unreadableCase
        , \root -> do
            setPermissions
                (root </> "rules/payment-minimum.shacl.ttl")
                emptyPermissions
            pure root
        )
    ,
        ( "file-over-16-mib"
        , \root -> do
            BS.writeFile
                (root </> "unreferenced.bin")
                (BS8.replicate (16 * 1024 * 1024 + 1) '#')
            pure root
        )
    ,
        ( "root-that-does-not-exist"
        , \root -> pure (root </> "absent")
        )
    ,
        ( "root-is-a-named-pipe"
        , \root -> do
            callProcess "mkfifo" [root </> "as-root"]
            pure (root </> "as-root")
        )
    ]

-- | Builds a case and loads it.
runBuilt :: Text -> IO Observed
runBuilt name =
    case lookup name builders of
        Nothing -> fail ("nothing builds the case " <> Text.unpack name)
        Just build ->
            withPackageCopy "minimal" $ \copy -> do
                root <- build copy
                timeout (60 * 1000000) (loadRuleSetPackage Nothing root)
                    >>= maybe (fail "the load did not finish") (pure . observe)
