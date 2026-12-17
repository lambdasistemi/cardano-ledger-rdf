# Plan: Haskell SHACL checker for `cq-rdf shacl`

## Class and topology

Changes behaviour (rule checking, CLI, runtime closure) → OWNER: one commit
owner per slice plus a persistent checkpoint auditor.

## Reuse assessment (parser choice)

- `Cardano.Tx.View.Turtle` reads only the emitter's own output and keeps
  CURIEs unresolved: no `[ … ]`, no triple-quoted strings, no typed
  literals, no escapes. Not reusable.
- `Cardano.Tx.Graph.Rules.Load.Parse.Turtle` refuses `[ … ]`, `^^`,
  triple-quoted strings and language tags by design and reshapes into
  overlay entities. Not reusable.
- Hackage RDF packages (`rdf4h`, `swish`) pull network/HTTP or large
  closures, breaking pure-checker.
- **Decision:** a new reader and SPARQL-subset parser in `tx-rdf-rules`,
  written with `megaparsec` (pure Haskell, already in the solver plan through
  `plutus-core`). Allowed dependencies: `base`, `bytestring`, `containers`,
  `text`, `megaparsec`, `parser-combinators`, `directory`, `filepath`
  (loader entry point only). Anything else is a contract challenge.
- `tx-rdf-rules` does not depend on `tx-rdf-core` or the main library.

## Live boundaries

- Jena `shacl validate` (from nixpkgs `apache-jena`) is the oracle; it runs
  only inside the differential flake check.
- The installed `cq-rdf` wrapper (`flake.nix` `cqRdf`, `txGraphCompat`).

## Slices (bisect-safe, in order)

### S1 — rules library and differential check

Adds `tx-rdf-rules` (library + its test suite), the corpus, and the
differential flake check; `cq-rdf` is untouched. Covers acceptance 1–5 and
invariants pure-checker, fail-closed-on-rules, agreement-with-jena,
every-shape-can-fail, bounded. Wires new flake checks into the CI
`build-gate` job list.

Corpus lives under `tx-rdf-rules/test/corpus/` (shapes and graphs as files,
read by both sides): the two case-study shapes byte-identical to
`docs/case-studies/2026-05-amaru-treasury/shapes/*.shacl.ttl`, a payment
rule over a `cq-rdf body` graph (an output must pay a named recipient
address), and severity-case shapes (violation, warning, info, defaulted;
severity on constraint and on shape). Each shape has a firing and a passing
graph. At least one corpus result has a blank-node focus node.

### S2 — `cq-rdf shacl` switch and Java removal

`cq-rdf shacl` calls the library; the `flake.nix` wrapper stops prefixing
Jena/JRE; Jena leaves the `unit` check's runtime inputs and the dev shell
keeps it only for the differential check if needed; a closure check proves no
JRE/Jena; empty/unreadable shapes directory refuses; typed namespace pinned;
existing exe specs that used `sh:targetClass`/`sh:property` are rewritten to
the subset and gain the refusal assertion; docs (`docs/cq-rdf.md`, README
runtime-dependency notes, Darwin note in `flake.nix`) updated. Covers
acceptance 6–7 and cli-interface-kept, no-jre-in-runtime-closure,
typed-namespace-pinned.

## Gate

Frozen separately under the ticket runtime root (`gate-v1.md`); it maps every
acceptance line to the CI command that checks it.
