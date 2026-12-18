# Plan: consumer gate and release

## Strategy

One OWNER slice, four acceptance lines, each a checkpoint for the persistent
auditor, landed as separate bisect-safe commits:

1. **graph-identities** — positional blank nodes scoped by the full txid
   (`Serialize/Turtle.hs`), goldens regenerated, collision property test.
2. **asset-flow** — explicit selection, input rows, identity columns, fee
   row; `tx-view asset-flow` gains a transaction selector; goldens for
   multi-transaction, resolved-input and unresolved-input graphs;
   `views/asset-flow.rq` and docs kept in step.
3. **consumer** — `consumer/` cabal project (outside the root
   `cabal.project` package set) with the wallet's pins; a flake check that
   builds it from a source tree containing only `consumer/`, `tx-rdf-core/`,
   `tx-rdf-rules/`, runs it, and asserts the transcript and the solved plan
   versions; wired into the CI build gate.
4. **release** — per-package planner, multi-package `get-cabal-version` and
   `check-version-consistency`, pin stanza in release notes, a flake check
   exercising the planner in dry-run over a scratch git history, wired into
   CI; README relationship section.

## Release PR #92

#92 (`release/cabal-release`, 0.4.1.0) is superseded, not merged: merging it
first would tag `v0.4.1.0` under the single-version scheme with `tx-rdf-core`
still at 0.4.0.0. The planner rewrites the same branch and edits the open PR
on its next main-branch run, so after this PR merges #92 becomes the
per-package release PR. Until then #92 must not be merged.

## Live boundaries

The tag and the published release follow merge and are the project owner's.
"Builds from the release tag" is then
`nix build github:lambdasistemi/cardano-ledger-rdf/<tag>#checks.x86_64-linux.consumer`.

## Constraints

Pure checker in the consumer (no process, no Java). No change to
cardano-tx-tools or the wallet. Version bumps are the planner's, not hand
edits, except the consumer package's own version.
