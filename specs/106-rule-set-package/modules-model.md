# Modules model

| id | module | package | responsibility | depends on |
|---|---|---|---|---|
| module-rule-set | `Cardano.Tx.RuleSet` | tx-rdf-core | public surface: load a package directory into a compiled package or one refusal; package identity; examples discipline report; refusal rendering | module-rule-set-internals, `Cardano.Tx.Shacl` (tx-rdf-rules), `Cardano.Tx.Decode`, `Cardano.Tx.Graph.Emit`, `Cardano.Tx.Blueprint`, `Cardano.Tx.Graph.Rules.Load.*` |
| module-rule-set-internals | `Cardano.Tx.RuleSet.*` (other-modules or exposed, owner's choice) | tx-rdf-core | manifest parsing, path discipline, identity listing, example evaluation | as above |
| module-package-tree-reader | `Cardano.Tx.Package.Tree` | tx-rdf-rules | walk a package directory without following links; return relative path ↦ bytes, or a refusal naming the path (symbolic link, the root included; special file; non-regular reference; inadmissible name; over-limit file; unreadable entry) | `directory`, `filepath`, `unix` |
| module-purity-check | `scripts/check-tx-rdf-core-deps.py`, run by a hosted CI job | repository | refuses a direct `directory`/`filepath`/`process`/`unix` dependency or a filesystem import in `tx-rdf-core` | — |
| module-supported-vocabularies | `Cardano.Tx.Graph.Emit.Vocab` (existing) | tx-rdf-core | the one exported declaration of supported vocabulary IRI/version pairs | none new |
| module-rule-set-tests | `test/Cardano/Tx/RuleSet*Spec.hs` | cardano-ledger-rdf `unit-tests` | refusal-per-reason, identity goldens and stability, vocabulary pin against `docs/vocab/cardano/transactions.ttl`, examples discipline, wallet migration fixture | module-rule-set |
| module-rule-set-fixtures | `test/fixtures/rule-set-packages/` | repository data | fixture packages (valid, wallet-migrated, one per refusal, a never-firing rule) | — |
| module-rule-set-docs | `docs/rule-set-package.md` + `mkdocs.yml` nav + links from `docs/vocab.md` and `docs/cq-rdf.md` (`shacl`) | docs site | the reference specification and the wallet migration note | — |

Dependency direction: `tx-rdf-core` → `tx-rdf-rules` (new edge); `tx-rdf-core`
keeps no filesystem IO. Never the
reverse; never `tx-rdf-core` → main library.
