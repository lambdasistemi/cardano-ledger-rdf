# Plan: rule set package, version 1

**Spec**: [spec.md](spec.md)

## Strategy

The format, its loader and its specification live here (epic invariant 1).
The loader is placed in `tx-rdf-core`, which gains a library dependency on
`tx-rdf-rules`; the directory reader it composes is a ledger-free module of
`tx-rdf-rules`, so `tx-rdf-core` keeps no filesystem IO (amended during
implementation):

- compiling rules needs `tx-rdf-rules`;
- compiling the overlay and blueprints, decoding example transactions and
  emitting their graphs needs `tx-rdf-core`;
- the supported vocabulary versions are declared by the emitter, in
  `tx-rdf-core`.

`tx-rdf-rules` stays free of ledger dependencies; no dependency cycle arises
(`tx-rdf-rules` depends on neither `tx-rdf-core` nor the main library). The
wallet already links both packages, so it can link the loader without a new
package. Nothing in the main `cardano-ledger-rdf` library is required by the
loader.

Manifest syntax is JSON (`aeson` is already a `tx-rdf-core` dependency; the
wallet's current file is JSON, which keeps the migration mechanical). Identity
uses SHA-256 from `cardano-crypto-class`, already a dependency; its listing is
the output format of `sha256sum`, so `find . -type f | LC_ALL=C sort | ...`
reproduces it with standard tools, and the docs page shows that pipeline.

## Constraints

- No Java, no network. `tx-rdf-core` stays pure (the boundary of
  `specs/090-tx-rdf-core`, FR-002): its only new dependency is `tx-rdf-rules`,
  and it imports no `System.Directory`, `System.FilePath`, `System.IO` or
  `System.Posix` module. The filesystem reader lives in `tx-rdf-rules`, which
  gains `unix` (already in every build plan through `directory`).
- `scripts/check-tx-rdf-core-deps.py` enforces that boundary in a hosted CI job.
- Limits: every file read within `tx-rdf-rules`' input-byte limit; validation
  of examples within its default limits.
- The consumer project (`consumer/`, flake check `consumer`) keeps passing.
- `scripts/release/check-version-consistency` and the `release-plan` check
  keep passing with the new internal dependency bound.
- Haddock on every export (`haddock-coverage` check).
- The legacy tracked `gate.sh` is not touched (separate change).

## Live boundaries

None. The loader reads a local directory; no node, network or chain.

## Slices

One bisect-safe slice, **package-v1**: docs page, loader, identity,
vocabulary declaration, examples discipline, fixture packages, tests. The
pieces share one refusal type and one fixture set; splitting them would ship
a loader without its specification or a specification without its tests.

## Verification

- Inner loop: `nix develop --quiet -c just unit match="RuleSet"`.
- Candidate gate: the frozen gate (runtime root, not committed).
- Final sanity: `nix develop --quiet -c just ci` once on the final candidate.
- Hosted CI on the pushed head: CI workflow and deploy-docs workflow.
