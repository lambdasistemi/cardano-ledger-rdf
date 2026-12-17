# Modules model

| ID | Module / component | Responsibility | Depends on |
|---|---|---|---|
| mod-package | package `tx-rdf-rules` (`tx-rdf-rules/`, in `cabal.project` `packages`) | Hackage-ready pure package; Haddock on every export; README/CHANGELOG | allowed deps in plan.md only |
| mod-facade | `Cardano.Tx.Shacl` | public API: load a shapes directory or in-memory shape sources into a checked shape set; validate a data graph; render a report | all below |
| mod-rdf | `Cardano.Tx.Shacl.Rdf` | RDF terms with full IRIs, triples, indexed graph | base, containers, text |
| mod-turtle | `Cardano.Tx.Shacl.Turtle` | Turtle reader (grammar in spec), bounded | mod-rdf, mod-bounds |
| mod-sparql | `Cardano.Tx.Shacl.Sparql` (may split into `.Syntax`/`.Parse`/`.Eval`) | SELECT-subset parser, refusal of unsupported constructs by name, evaluator with `$this` pre-binding, bounded | mod-rdf, mod-bounds |
| mod-shapes | `Cardano.Tx.Shacl.Shapes` | read shapes from a graph: targets, `sh:sparql` constraints, severity, messages, prefixes; refuse every other shape construct by name | mod-rdf, mod-sparql |
| mod-report | `Cardano.Tx.Shacl.Report` | validation result list, conformance at a severity threshold, Turtle validation-report rendering | mod-rdf |
| mod-bounds | `Cardano.Tx.Shacl.Bounds` | named limits and their defaults | base |
| mod-rules-tests | `tx-rdf-rules` test suite | grammar, semantics, refusal, bounds tests | mod-facade |
| mod-differential | flake check `shacl-differential` (`nix/checks.nix`) + a small driver executable or test mode in `tx-rdf-rules` | runs Jena and the library over corpus × shapes and compares normalized result multisets | apache-jena (check input only) |
| mod-closure | flake check `cq-rdf-closure` | asserts the runtime closure of `.#cq-rdf` and `.#tx-graph` has no JRE/Jena | closureInfo |
| mod-cli | `app/tx-graph/Main.hs` `shaclCommand` (S2) | CLI over mod-facade; keeps interface | mod-facade |
| mod-namespace | named constant for the typed-predicate namespace in `tx-rdf-core` (S2) | single source for `cq-rdf body`/`blueprint` default slug namespace | — |

Dependency direction: `cardano-ledger-rdf` exe → `tx-rdf-rules`; never the
reverse. `tx-rdf-rules` imports nothing from `tx-rdf-core` or
`cardano-ledger-rdf`. Module names are fixed; internal helpers are the commit
owner's.
