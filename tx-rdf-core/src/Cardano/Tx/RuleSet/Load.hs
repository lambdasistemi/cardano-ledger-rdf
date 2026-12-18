{- |
Module      : Cardano.Tx.RuleSet.Load
Description : Loading a rule set package from a directory.
License     : Apache-2.0

The directory is read once by "Cardano.Tx.Package.Tree"; the identity and
the compiled package both come from that one read
("Cardano.Tx.RuleSet.Compile"), so what was hashed is what was compiled.
This module only composes the reader with the pure compile, and maps the
reader's refusals into the package's own.
-}
module Cardano.Tx.RuleSet.Load (
    loadRuleSetPackage,
    packageIdentity,
) where

import Cardano.Tx.Package.Tree (
    PackageTree (..),
    TreeReason (..),
    TreeRefusal (..),
    readPackageTree,
 )
import Cardano.Tx.RuleSet.Compile (compileRuleSetPackage)
import Cardano.Tx.RuleSet.Identity (identityOfListing)
import Cardano.Tx.RuleSet.Types (
    PackageIdentity,
    PackageRefusal (..),
    RefusalFile (..),
    RefusalReason (..),
    RuleSetPackage,
 )
import Cardano.Tx.Shacl (
    Bound (InputBytes),
    Limits (maxInputBytes),
    boundName,
    defaultLimits,
 )
import Data.Bifunctor (first)
import Data.Map.Strict qualified as Map

{- | Load the package at a directory, pinned to an identity if one is
given. A package that differs from the pin is refused before anything
else of it is looked at.
-}
loadRuleSetPackage ::
    Maybe PackageIdentity ->
    FilePath ->
    IO (Either PackageRefusal RuleSetPackage)
loadRuleSetPackage expected root =
    fmap (>>= compileRuleSetPackage expected) (readTree root)

-- | The identity of the package at a directory.
packageIdentity :: FilePath -> IO (Either PackageRefusal PackageIdentity)
packageIdentity root =
    fmap (identityOfListing . Map.toList . treeFiles) <$> readTree root

readTree ::
    FilePath ->
    IO (Either PackageRefusal PackageTree)
readTree root =
    first refusal <$> readPackageTree (maxInputBytes defaultLimits) root

-- | The reader's refusal, as the package's: one reason each.
refusal :: TreeRefusal -> PackageRefusal
refusal (TreeRefusal path reason) =
    PackageRefusal (maybe AtRoot AtFile path) $ case reason of
        TreeNotADirectory -> MissingFile
        TreeSymbolicLink -> SymbolicLink
        TreeSpecialFile -> SpecialFile
        TreeUnrepresentablePath -> UnrepresentablePath
        TreeOverLimit _ -> LimitExceeded (boundName InputBytes)
        TreeUnreadable why -> UnreadableFile why
