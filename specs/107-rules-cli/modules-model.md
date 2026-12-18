# Modules model: #107

| module | responsibility (new/changed) | depends on |
|---|---|---|
| `Cardano.Tx.RuleSet` (tx-rdf-core) | gains the export that validates a graph against a compiled package: the package overlay joined with the graph, the shapes of every rule. Single owner of package semantics; `checkPackageExamples` and the new export share the join. | `Cardano.Tx.Shacl` (existing direction) |
| `app/tx-graph/Main.hs` (`cq-rdf`) | `shacl` gains `--rules`/`--identity`; new `rules` command group with `check` and `id`. Parses options, calls the loader, renders, maps to exit codes. No package logic. | `Cardano.Tx.RuleSet`, `Cardano.Tx.Shacl` |
| case-study package (docs data) | `docs/case-studies/2026-05-amaru-treasury/<package dir>`: manifest, rule files, overlay TTL, blueprint, examples. Replaces `shapes/`. | format v1 |
| fixture generator (test support) | builds and pins the synthetic example transactions of the case-study package, as #106 does for its fixtures. | test support of #106 |
| CI | one hosted step running `cq-rdf rules check` on the case-study package. | `cq-rdf` package output |

Promotion: the validation export is promoted to tx-rdf-core because cwt (#40) needs
the same semantics; the rendering of `rules check` output stays in the app unless the
owner finds cwt needs it (then it joins `Cardano.Tx.RuleSet` with a Haddock).
