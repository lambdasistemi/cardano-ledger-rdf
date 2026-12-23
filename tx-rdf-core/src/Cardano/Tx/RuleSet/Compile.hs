{- |
Module      : Cardano.Tx.RuleSet.Compile
Description : Compiling a rule set package from the files it was read as.
License     : Apache-2.0

Pure: the identity is taken from the files, checked against the pin if
there is one, and the manifest, rules, overlay, blueprints and example
transactions are compiled from the same files. The first problem refuses
the package; nothing is partially loaded.
-}
module Cardano.Tx.RuleSet.Compile (
    compileRuleSetPackage,
    compileRuleSetPackageWith,
) where

import Cardano.Crypto.Hash (hashFromTextAsHex)
import Cardano.Ledger.Alonzo.TxWits (TxDats (..))
import Cardano.Ledger.Api.Tx (bodyTxL, txIdTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Wits (datsTxWitsL)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Tx.Blueprint (
    Blueprint,
    BlueprintPreamble (..),
    blueprintPreamble,
    parseClosedBlueprintJSON,
 )
import Cardano.Tx.Decode (ConwayTx, TxInputDecodeError (..), decodeConwayTxInput)
import Cardano.Tx.Graph.Emit.Version (
    VocabularyVersion,
    supportedVersions,
    versionVocabulary,
 )
import Cardano.Tx.Package.Tree (PackageTree (..))
import Cardano.Tx.RuleSet.Identity (identityOfListing)
import Cardano.Tx.RuleSet.Manifest (
    ExampleEntry (..),
    Manifest (..),
    RuleEntry (..),
    manifestFileName,
    parseManifest,
 )
import Cardano.Tx.RuleSet.Overlay (compileOverlay)
import Cardano.Tx.RuleSet.Types (
    PackageExample (..),
    PackageIdentity,
    PackageRefusal (..),
    PackageRule (..),
    RefusalFile (..),
    RefusalReason (..),
    RuleSetPackage (..),
 )
import Cardano.Tx.Shacl (
    defaultLimits,
    loadShapes,
 )
import Cardano.Tx.Shacl qualified as Shacl
import Control.Monad (forM_, when)
import Data.Bifunctor (first)
import Data.ByteString (ByteString)
import Data.ByteString.Lazy qualified as LBS
import Data.Foldable (find, toList)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text qualified as Text
import Lens.Micro ((^.))

{- | Compile the package whose files were read, pinned to an identity if
one is given, for the vocabulary versions this emitter supports.
-}
compileRuleSetPackage ::
    Maybe PackageIdentity ->
    PackageTree ->
    Either PackageRefusal RuleSetPackage
compileRuleSetPackage = compileRuleSetPackageWith supportedVersions

{- | Compile the package whose files were read, pinned to an identity if
one is given, for a list of vocabulary versions: a package is bound to
the one its manifest names, by ontology IRI and version name, and is
refused when none has that pair. A package that differs from the pin is
refused before anything else of it is looked at.
-}
compileRuleSetPackageWith ::
    [VocabularyVersion] ->
    Maybe PackageIdentity ->
    PackageTree ->
    Either PackageRefusal RuleSetPackage
compileRuleSetPackageWith versions expected tree = do
    let identity = identityOfListing (Map.toList (treeFiles tree))
        contents = Contents (treeFiles tree) (treeDirectories tree)
    forM_ expected $ \pinned ->
        when (pinned /= identity) . Left $
            PackageRefusal AtRoot (IdentityMismatch pinned identity)
    manifest <- fileNamed contents manifestFileName >>= parseManifest
    let (iri, version) = manifestVocabulary manifest
    graphVersion <-
        maybe
            ( Left $
                PackageRefusal
                    (AtFile manifestFileName)
                    (UnsupportedVocabulary iri version)
            )
            Right
            (find ((== (iri, version)) . versionVocabulary) versions)
    overlay <-
        traverse
            (\file -> fileNamed contents file >>= compileOverlay file)
            (manifestOverlay manifest)
    blueprints <- traverse (blueprintOf contents) (manifestBlueprints manifest)
    rules <- traverse (ruleOf contents) (manifestRules manifest)
    pure
        RuleSetPackage
            { packageName = manifestName manifest
            , packageVersion = manifestVersion manifest
            , packageId = identity
            , packageVocabulary = manifestVocabulary manifest
            , packageGraphVersion = graphVersion
            , packageEvidence = manifestEvidence manifest
            , packageOverlay = overlay
            , packageBlueprints = blueprints
            , packageRules = rules
            }

-- | What the package holds, as read once.
data Contents = Contents
    { contentFiles :: Map FilePath ByteString
    , contentDirectories :: Set FilePath
    }

{- | The bytes of a file of the package. A path that names a directory is
not a file inside the package and is refused as escaping it; a path that
names nothing is a missing file.
-}
fileNamed :: Contents -> FilePath -> Either PackageRefusal ByteString
fileNamed contents file
    | Just bytes <- Map.lookup file (contentFiles contents) = Right bytes
    | file `Set.member` contentDirectories contents =
        Left
            ( PackageRefusal
                (AtFile manifestFileName)
                (PathEscapesPackage (Text.pack file))
            )
    | otherwise = Left (PackageRefusal (AtFile file) MissingFile)

blueprintOf ::
    Contents ->
    (Text.Text, FilePath) ->
    Either PackageRefusal (ScriptHash, Blueprint, Text.Text)
blueprintOf contents (script, file) = do
    bytes <- fileNamed contents file
    blueprint <-
        first
            ( PackageRefusal (AtFile file)
                . InvalidContent
                . ("not a CIP-57 blueprint: " <>)
                . Text.pack
            )
            (parseClosedBlueprintJSON (LBS.fromStrict bytes))
    hash <-
        maybe
            (Left (PackageRefusal (AtFile manifestFileName) (MalformedManifest "blueprints: bad script hash")))
            Right
            (hashFromTextAsHex script)
    pure
        ( ScriptHash hash
        , blueprint
        , preambleTitle (blueprintPreamble blueprint)
        )

ruleOf :: Contents -> RuleEntry -> Either PackageRefusal PackageRule
ruleOf contents entry = do
    let file = ruleEntryFile entry
    bytes <- fileNamed contents file
    shapes <-
        first
            (PackageRefusal (AtFile file) . reasonOf)
            (loadShapes defaultLimits [(file, bytes)])
    violating <- traverse (exampleOf contents) (ruleEntryViolating entry)
    satisfying <- traverse (exampleOf contents) (ruleEntrySatisfying entry)
    pure (PackageRule file shapes violating satisfying)

-- | What the rules library refused, as the package refusal says it.
reasonOf :: Shacl.Refusal -> RefusalReason
reasonOf refusal = case Shacl.refusalReason refusal of
    Shacl.Unsupported name -> UnsupportedConstruct name
    Shacl.Invalid what -> InvalidContent what
    Shacl.LimitExceeded bound -> LimitExceeded (Shacl.boundName bound)
    Shacl.Unreadable why -> UnreadableFile why

exampleOf ::
    Contents -> ExampleEntry -> Either PackageRefusal PackageExample
exampleOf contents entry = do
    let file = exampleEntryTransaction entry
    tx <- decoded contents file
    producers <- traverse (decoded contents) (exampleEntryProducers entry)
    pure
        ( PackageExample
            file
            tx
            (Map.unions (map outputsOf producers))
            (Map.unions (map datumsOf producers))
        )
  where
    datumsOf producer =
        let TxDats datums = producer ^. witsTxL . datsTxWitsL
         in datums
    outputsOf producer =
        Map.fromList
            [ (TxIn (txIdTx producer) (TxIx index), out)
            | (index, out) <-
                zip [0 ..] (toList (producer ^. bodyTxL . outputsTxBodyL))
            ]

decoded :: Contents -> FilePath -> Either PackageRefusal ConwayTx
decoded contents file = do
    bytes <- fileNamed contents file
    first
        (\(TxInputDecodeError why) -> PackageRefusal (AtFile file) (UndecodableExample why))
        (decodeConwayTxInput bytes)
