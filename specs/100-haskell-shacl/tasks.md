# Tasks: Haskell SHACL checker

**Branch**: `feat/haskell-shacl` · **Plan**: [plan.md](plan.md)

## Planning

- [X] haskell-shacl-planning Record spec, plan, models and tasks for #100.

## Slice S1 — rules library and differential check

- [X] rules-library-turtle-reader Turtle reader for the specified grammar, bounded, tested per production.
- [X] rules-library-sparql-subset SELECT-subset parser and evaluator with documented semantics and refusal by name.
- [X] rules-library-shacl-driver Shapes loader (targets, sparql constraints, severity, messages, prefixes), validation, report.
- [X] rules-corpus Case-study shapes, payment rule, severity-case shapes, each with firing and passing graphs.
- [X] rules-refusal-fixtures Fixture list of unsupported constructs, each refused naming construct and file.
- [X] rules-bounds Input size, nesting depth and result count limits; exhaustion refuses.
- [X] shacl-differential-check Flake check comparing Jena and the library over corpus × shapes, wired into CI.

## Slice S2 — `cq-rdf shacl` switch and Java removal

- [X] cq-rdf-shacl-uses-library `cq-rdf shacl` validates through `tx-rdf-rules` with its interface kept.
- [X] cq-rdf-shacl-refuses-empty-shapes Missing, empty or unreadable shapes directory exits non-zero.
- [X] cq-rdf-no-java-runtime Wrapper drops Jena/JRE; closure check wired into CI.
- [X] typed-namespace-pinned Typed-predicate namespace constant shared by emitter and corpus, tested.
- [X] cq-rdf-shacl-docs User docs and README describe the Haskell checker and the subset.

## Finalization

- [X] haskell-shacl-finalize PR body, labels, CI green, finalization audit, ready for review.
