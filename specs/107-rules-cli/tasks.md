# Tasks: cq-rdf reads rule set packages

**Branch**: `feat/107-rules-cli` · **Plan**: [plan.md](plan.md)

## Planning

- [X] rules-cli-planning Record spec, plan, models and tasks for #107.

## Slice rules-cli

- [ ] shacl-rules-option `cq-rdf shacl --rules DIR [--identity I]` through the shared loader; `--shapes` unchanged, deprecated in help naming `--rules`.
- [ ] rules-check-command `cq-rdf rules check DIR` prints identity, name, version, vocabulary and outcomes; exit 1 names each misbehaving rule; exit 2 on refusal.
- [ ] rules-id-command `cq-rdf rules id DIR` prints the identity only.
- [ ] validate-with-package `Cardano.Tx.RuleSet` exports the graph-against-package validation used by `shacl --rules`.
- [ ] case-study-package Amaru treasury rules published as a package with synthetic examples; case-study specs keep their assertions.
- [ ] case-study-in-ci A hosted CI step runs `cq-rdf rules check` on the case-study package.
- [ ] docs-pin-workflow CLI docs and the pin-by-identity walkthrough; `mkdocs build --strict`.

## Finalization

- [ ] rules-cli-finalize PR body, CI green, finalization audit, ready for review.
