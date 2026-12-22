{- |
Module      : Cardano.Tx.RuleSet.Types
Description : The data of a rule set package and its refusals.
License     : Apache-2.0

The types behind "Cardano.Tx.RuleSet": a compiled package, the identity
of its content, the refusal that stands in for a package that cannot be
loaded whole, and the report of its examples.
-}
module Cardano.Tx.RuleSet.Types (
    -- * Package
    RuleSetPackage (..),
    PackageRule (..),
    PackageExample (..),
    PackageOverlay (..),
    EvidenceName (..),
    evidenceNames,

    -- * Identity
    PackageIdentity (..),
    renderPackageIdentity,
    parsePackageIdentity,

    -- * Refusals
    PackageRefusal (..),
    RefusalFile (..),
    RefusalReason (..),
    renderPackageRefusal,
    quoteText,

    -- * Examples
    ExampleOutcome (..),
    Expectation (..),
    Observation (..),
    examplesHold,
    renderExamplesReport,
) where

import Cardano.Ledger.Api.Scripts.Data (Data, DataHash)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Hashes (ScriptHash)
import Cardano.Tx.Blueprint (Blueprint)
import Cardano.Tx.Decode (ConwayTx)
import Cardano.Tx.Graph.Emit (ResolvedUTxO)
import Cardano.Tx.Shacl (ShapeSet, Triple)
import Data.ByteString (ByteString)
import Data.ByteString.Base16 qualified as Base16
import Data.Char (isPrint)
import Data.Map.Strict (Map)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Numeric (showHex)

{- | The identity of a package's content: the SHA-256 digest of its file
listing. It renders as @sha256:@ and 64 lowercase hex digits.
-}
newtype PackageIdentity = PackageIdentity ByteString
    deriving stock (Eq, Ord)

instance Show PackageIdentity where
    showsPrec precedence identity =
        showParen (precedence > 10) $
            showString "PackageIdentity "
                . shows (renderPackageIdentity identity)

{- | What an example set must carry for a rule set to mean anything: the
evidence names of the manifest.
-}
data EvidenceName
    = -- | the outputs the inputs spend
      ResolvedInputs
    | -- | the signer's overlay
      OverlayEvidence
    | -- | datums typed by their blueprint
      TypedDatums
    deriving stock (Eq, Ord, Show)

-- | The manifest spelling of every evidence name.
evidenceNames :: [(Text, EvidenceName)]
evidenceNames =
    [ ("resolved-inputs", ResolvedInputs)
    , ("overlay", OverlayEvidence)
    , ("typed-datums", TypedDatums)
    ]

-- | The overlay of a package, as the emitter and the rules read it.
data PackageOverlay = PackageOverlay
    { overlayFile :: FilePath
    -- ^ package-relative path
    , overlayTriples :: [Triple]
    -- ^ every statement, with its identifiers named as the graph names them
    , overlayEntities :: ByteString
    -- ^ the entities of the overlay, as the asset-flow view reads them
    }
    deriving stock (Eq, Show)

-- | One example transaction with the producers that resolve its inputs.
data PackageExample = PackageExample
    { exampleFile :: FilePath
    -- ^ package-relative path of the transaction
    , exampleTransaction :: ConwayTx
    -- ^ the decoded transaction
    , exampleInputs :: ResolvedUTxO
    -- ^ the outputs of the example's producers
    , exampleDatums :: Map DataHash (Data ConwayEra)
    -- ^ the witness datums of the example's producers, by the hash of their data
    }

-- | One rule with its examples.
data PackageRule = PackageRule
    { ruleFile :: FilePath
    -- ^ package-relative path of the rule file
    , ruleShapes :: ShapeSet
    -- ^ the shapes of the rule file, compiled on their own
    , ruleViolating :: [PackageExample]
    -- ^ examples the rule must fire on
    , ruleSatisfying :: [PackageExample]
    -- ^ examples the rule must be silent on
    }

-- | A compiled package: it exists only when every file loaded.
data RuleSetPackage = RuleSetPackage
    { packageName :: Text
    -- ^ the package name
    , packageVersion :: Text
    -- ^ the package version
    , packageId :: PackageIdentity
    -- ^ the identity of the content that was loaded
    , packageVocabulary :: (Text, Text)
    -- ^ the ontology IRI and version the package is bound to
    , packageEvidence :: [EvidenceName]
    -- ^ the evidence the rules need, as the manifest lists it
    , packageOverlay :: Maybe PackageOverlay
    -- ^ the overlay, if the manifest names one
    , packageBlueprints :: [(ScriptHash, Blueprint, Text)]
    -- ^ the blueprint of each script, with its title
    , packageRules :: [PackageRule]
    -- ^ the rules, in manifest order
    }

-- | Where a refusal arose.
data RefusalFile
    = -- | the package as a whole
      AtRoot
    | -- | a package-relative path
      AtFile FilePath
    deriving stock (Eq, Show)

-- | Why a package was refused.
data RefusalReason
    = -- | the manifest is not the JSON object the format describes; the text
      -- names the key
      MalformedManifest Text
    | -- | @format@ is not @1@; the text is the value
      UnknownFormatVersion Text
    | -- | the vocabulary IRI and version are not both supported
      UnsupportedVocabulary Text Text
    | -- | a rule uses a construct outside the supported SHACL subset, named
      UnsupportedConstruct Text
    | -- | a file's content is not valid for its role
      InvalidContent Text
    | -- | a file the package needs is not there
      MissingFile
    | -- | a path of the manifest leaves the package or is not a relative path
      PathEscapesPackage Text
    | -- | a symbolic link is in the package
      SymbolicLink
    | -- | a named pipe, socket, device or other entry that is neither a
      -- regular file nor a directory
      SpecialFile
    | -- | the package is not the one pinned: the pinned and the actual identity
      IdentityMismatch PackageIdentity PackageIdentity
    | -- | an example transaction does not decode
      UndecodableExample Text
    | -- | a file or directory cannot be read
      UnreadableFile Text
    | -- | a limit was passed; the text names it
      LimitExceeded Text
    | -- | a path with a newline or a byte outside printable UTF-8
      UnrepresentablePath
    deriving stock (Eq, Show)

-- | A refusal: the file and the reason. Nothing is partially loaded.
data PackageRefusal = PackageRefusal
    { refusalFile :: RefusalFile
    -- ^ where it arose
    , refusalReason :: RefusalReason
    -- ^ why
    }
    deriving stock (Eq, Show)

-- | Whether an example must make its rule fire.
data Expectation = ExpectFires | ExpectSilent
    deriving stock (Eq, Show)

-- | What evaluating an example showed.
data Observation
    = -- | at least one validation result from the rule's shapes
      ObservedFires
    | -- | no result
      ObservedSilent
    | -- | the example could not be evaluated, and why
      ObservedRefusal Text
    deriving stock (Eq, Show)

-- | One rule against one example.
data ExampleOutcome = ExampleOutcome
    { outcomeRule :: FilePath
    -- ^ the rule file
    , outcomeExample :: FilePath
    -- ^ the example transaction file
    , outcomeExpected :: Expectation
    -- ^ what the manifest says
    , outcomeObserved :: Observation
    -- ^ what happened
    }
    deriving stock (Eq, Show)

-- | Whether every outcome is as expected.
examplesHold :: [ExampleOutcome] -> Bool
examplesHold = all asExpected
  where
    asExpected outcome =
        case (outcomeExpected outcome, outcomeObserved outcome) of
            (ExpectFires, ObservedFires) -> True
            (ExpectSilent, ObservedSilent) -> True
            _ -> False

{- | The report of a check, one line per fact: the identity, the package,
the vocabulary, one line per rule and example and a closing result.
Every value that comes from the package or from an observation is
written with each non-printable character escaped, so a value cannot
break the line it is on or add one.
-}
renderExamplesReport :: RuleSetPackage -> [ExampleOutcome] -> [Text]
renderExamplesReport package outcomes =
    map escapeControls $
        [ "identity: " <> renderPackageIdentity (packageId package)
        , "package: " <> packageName package <> " " <> packageVersion package
        , "vocabulary: " <> vocabulary <> " " <> vocabularyVersion
        ]
            <> map renderOutcome outcomes
            <> [summary]
  where
    (vocabulary, vocabularyVersion) = packageVocabulary package
    failing = length (filter (not . examplesHold . pure) outcomes)
    summary
        | failing == 0 =
            "result: all " <> count (length outcomes) <> " examples hold"
        | otherwise =
            "result: "
                <> count failing
                <> " of "
                <> count (length outcomes)
                <> " examples fail"
    count = Text.pack . show

renderOutcome :: ExampleOutcome -> Text
renderOutcome outcome
    | examplesHold [outcome] = "ok: " <> place <> ": " <> observed
    | otherwise =
        "FAIL: "
            <> place
            <> ": expected "
            <> expected
            <> ", observed "
            <> observed
  where
    place = Text.pack (outcomeRule outcome) <> ": " <> Text.pack (outcomeExample outcome)
    expected = case outcomeExpected outcome of
        ExpectFires -> "fires"
        ExpectSilent -> "silent"
    observed = case outcomeObserved outcome of
        ObservedFires -> "fires"
        ObservedSilent -> "silent"
        ObservedRefusal why -> "could not be evaluated: " <> why

-- | @sha256:@ and the lowercase hex digest.
renderPackageIdentity :: PackageIdentity -> Text
renderPackageIdentity (PackageIdentity digest) =
    "sha256:" <> TextEncoding.decodeLatin1 (Base16.encode digest)

-- | The inverse of 'renderPackageIdentity'.
parsePackageIdentity :: Text -> Either Text PackageIdentity
parsePackageIdentity text = do
    digits <-
        maybe
            (Left "an identity starts with sha256:")
            Right
            (Text.stripPrefix "sha256:" text)
    if Text.length digits == 64 && Text.all lowerHex digits
        then
            either
                (const (Left "the digest is not hex"))
                (Right . PackageIdentity)
                (Base16.decode (TextEncoding.encodeUtf8 digits))
        else Left "an identity is sha256: and 64 lowercase hex digits"
  where
    lowerHex c = c `elem` ("0123456789abcdef" :: String)

{- | One line naming the file and the reason. A name or value is written
between double quotes with quote and backslash escaped by a backslash
and every non-printable character written as a backslash, @ and its
hex code in braces, so it reads back exactly and cannot break the line.
-}
renderPackageRefusal :: PackageRefusal -> Text
renderPackageRefusal (PackageRefusal file reason) =
    escapeControls (place <> ": " <> why)
  where
    place = case file of
        AtRoot -> "package root"
        -- from the path itself: 'Text' would turn a byte that is not
        -- UTF-8, kept as a lone surrogate, into U+FFFD
        AtFile path -> quoteString path
    why = case reason of
        MalformedManifest detail -> "malformed manifest: " <> detail
        UnknownFormatVersion value -> "unknown format version: " <> value
        UnsupportedVocabulary iri version ->
            "unsupported vocabulary: "
                <> quoteText iri
                <> " "
                <> quoteText version
        UnsupportedConstruct name ->
            "unsupported construct: " <> quoteText name
        InvalidContent detail -> "invalid content: " <> detail
        MissingFile -> "missing file"
        PathEscapesPackage path ->
            "path escaping the package: " <> quoteText path
        SymbolicLink -> "symbolic link"
        SpecialFile -> "special file: neither a regular file nor a directory"
        IdentityMismatch expected found ->
            "identity mismatch: pinned "
                <> renderPackageIdentity expected
                <> ", found "
                <> renderPackageIdentity found
        UndecodableExample detail ->
            "undecodable example transaction: " <> detail
        UnreadableFile detail -> "unreadable file: " <> detail
        LimitExceeded name -> "limit exceeded: " <> name
        UnrepresentablePath ->
            "path with a newline or a byte outside printable UTF-8"

{- | A name, key or value between double quotes, readable back exactly.
Spaces and printable non-ASCII letters stay as they are.
-}
quoteText :: Text -> Text
quoteText = quoteString . Text.unpack

-- | 'quoteText', of a string that may hold a lone surrogate.
quoteString :: String -> Text
quoteString text = "\"" <> foldMap escape text <> "\""
  where
    escape c
        | c == '"' = "\\\""
        | c == '\\' = "\\\\"
        | isPrint c = Text.singleton c
        | otherwise = hexEscape c

{- | A line with every non-printable character escaped: the final
guarantee that a rendered refusal is one line.
-}
escapeControls :: Text -> Text
escapeControls = Text.concatMap (\c -> if isPrint c then Text.singleton c else hexEscape c)

hexEscape :: Char -> Text
hexEscape c = "\\x{" <> Text.pack (showHex (fromEnum c) "") <> "}"
