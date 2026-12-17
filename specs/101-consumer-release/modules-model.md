# Modules model

| Module / component | Responsibility (changed) | Depends on |
|---|---|---|
| `tx-rdf-core` `Cardano.Tx.Graph.Emit.Serialize.Turtle` | scope positional blank nodes by the full transaction id | unchanged |
| `tx-rdf-core` `Cardano.Tx.View.AssetFlow` | select one transaction by id; render input, output, mint, withdrawal and fee rows with identity columns | `Cardano.Tx.View.Turtle` |
| `tx-rdf-core` `Cardano.Tx.View` (and the `tx-view` executable that calls it) | carry the transaction selector to asset-flow; report selection refusals | `Cardano.Tx.View.AssetFlow` |
| `consumer/` (new cabal project, own `cabal.project`) | end-to-end consumer: emit, check, render | `tx-rdf-core`, `tx-rdf-rules` only |
| `nix/checks.nix` consumer check | build the consumer from a filtered source tree without the main package; run; assert transcript and plan versions | consumer project |
| `scripts/release/*` | per-package planning, version reading and consistency, pin stanza | git, Cabal files, CHANGELOG |
| `nix/checks.nix` release-plan check | exercise the planner in dry-run on a scratch history | `scripts/release/*` |

Dependency direction: the consumer never depends on `cardano-ledger-rdf`;
`tx-rdf-rules` does not gain a dependency on `tx-rdf-core` (or keeps what it has).
Data: [data-model.md](data-model.md). Signatures: [functions-model.md](functions-model.md).
