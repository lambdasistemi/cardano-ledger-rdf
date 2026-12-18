# Tasks: cq-rdf reads rule set packages

**Branch**: `feat/107-rules-cli` · **Plan**: [plan.md](plan.md)

## Planning

- [X] rules-cli-planning Record spec, plan, models and tasks for #107.

## Slice rules-cli

- [X] shacl-rules-option `cq-rdf shacl --rules DIR [--identity I]` through the shared loader; `--shapes` unchanged, deprecated in help naming `--rules`.
- [X] rules-check-command `cq-rdf rules check DIR` prints identity, name, version, vocabulary and outcomes; exit 1 names each misbehaving rule; exit 2 on refusal.
- [X] rules-id-command `cq-rdf rules id DIR` prints the identity only.
- [X] validate-with-package `Cardano.Tx.RuleSet` exports the graph-against-package validation used by `shacl --rules`.
- [X] case-study-package Amaru treasury rules published as a package with synthetic examples; case-study specs keep their assertions.
- [X] case-study-in-ci A hosted CI step runs `cq-rdf rules check` on the case-study package.
- [X] docs-pin-workflow CLI docs and the pin-by-identity walkthrough; `mkdocs build --strict`.

## Finalization

- [ ] rules-cli-finalize PR body, CI green, finalization audit, ready for review.
