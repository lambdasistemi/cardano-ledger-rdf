# Spec: consumer gate and release for tx-rdf-core and tx-rdf-rules

Issue: lambdasistemi/cardano-ledger-rdf#101 · Parent: lambdasistemi/cardano-wallet-tools#34
(architectural invariants 1 pure checker, 10 link the core only, 12 body-committed trust only).

Class: changes behaviour (asset-flow output, graph identities, release planner).

## User story

As a downstream developer, I pin a cardano-ledger-rdf release tag, link
`tx-rdf-core` and `tx-rdf-rules` from a separate project, build a
transaction's graph, check a shape against it, and render the asset-flow view
of one chosen transaction with its inputs.

## Requirements

- **consumer-links-core-and-rules-only** — a consumer project outside the
  repository's package set depends on `tx-rdf-core` and `tx-rdf-rules` and on
  no other package of this repository; its build source holds no copy of the
  main `cardano-ledger-rdf` package.
- **consumer-run-end-to-end** — the consumer's executable, run on a fixture
  transaction, emits a graph, reports at least one violation of a fixture
  shape (with its focus node and message), and renders the asset-flow view of
  the fixture transaction. A flake check builds and runs it and fails on any
  missing step.
- **consumer-joint-plan-with-wallet-pins** — the consumer's build plan uses
  the wallet's index-states and constraints (cardano-wallet-tools `cb9ba31`
  `cabal.project`, copied with provenance) and resolves
  `cardano-ledger-conway == 1.21.0.0` and `plutus-core` 1.60.x; the check
  fails if the solved plan names other versions.
- **asset-flow-explicit-selection** — the asset-flow view renders exactly the
  transaction named by its full transaction id. A graph with more than one
  transaction and no selection is refused, naming the transaction ids
  present; a selection naming an absent transaction is refused.
- **asset-flow-input-rows** — inputs appear as their own rows, separate from
  output rows. A resolved input row carries its value (ada and every native
  asset); an unresolved input row is marked unresolved and carries no value.
- **asset-flow-no-allocation** — no row pairs a particular input with a
  particular output: input rows name no destination, output rows name no
  source input.
- **asset-flow-identity-columns** — every row keeps, next to any label: the
  selected transaction's full id, the fee (one fee row), the output index or
  the input's full out-ref (`txid#index`), the actual destination address,
  and the full asset identity (policy id hex and asset name hex), never a
  label alone.
- **resolved-inputs-labelled-as-supplied** (invariant 12) — values on input
  rows come from operator-supplied resolution, not from the signed body; the
  row says so (`resolved`), and the view never presents them as
  body-committed.
- **graph-identity-collision-free** — positional blank-node labels in the
  serialized graph are scoped by the full 64-hex transaction id; two
  transactions whose ids share any prefix shorter than the full id produce
  disjoint positional labels.
- **per-package-versions** — `cardano-ledger-rdf`, `tx-rdf-core` and
  `tx-rdf-rules` each keep their own Cabal version. The release planner bumps
  each package from the conventional commits that touch its directory since
  the last tag (breaking → PVP major, feat → minor, fix/perf → patch,
  untouched → unchanged); the repository tag is `v<main package version>`; the
  release notes and the annotated tag list every package's version.
- **release-scripts-multi-package** — `get-cabal-version` reads any package's
  Cabal file by package name; `check-version-consistency` validates all three
  Cabal versions and the tag against the main version and the CHANGELOG.
- **release-pin-recorded** — release notes record, for the tag, the commit
  hash and a ready-to-paste `source-repository-package` stanza (location,
  tag, `--sha256`, `subdir: tx-rdf-core tx-rdf-rules`).
- **readme-relationship-wallet** — README "Relationship" records the wallet
  as a library consumer of `tx-rdf-core` and `tx-rdf-rules` only;
  cardano-tx-tools' CLI-boundary rule is unchanged.

## Rejection behaviour

Selection refusals and an unparsable selection exit non-zero with one line
naming the cause; they never fall back to the first transaction.

## Success

Every acceptance checkbox of #101 maps to a hosted CI job command
(`handoffs/acceptance.md` in the ticket runtime root), except "a release tag
exists", which follows merge and the regenerated release PR.

## Non-goals

Hackage, cardano-tx-tools, wallet changes (wallet-tools #35, #36), chain
retrieval, input-to-output attribution.
