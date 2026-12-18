# Tasks: rule set package, version 1

**Branch**: `feat/106-rule-set-package` · **Plan**: [plan.md](plan.md)

## Planning

- [X] rule-set-package-planning Record spec, plan, models and tasks for #106.

## Slice package-v1

- [ ] rule-set-docs-page `docs/rule-set-package.md` states every rule of the format, in nav, linked from `docs/vocab.md` and the `shacl` section of `docs/cq-rdf.md`.
- [ ] rule-set-loader `loadRuleSetPackage` returns a compiled package or a named refusal; one test per refusal reason.
- [ ] rule-set-identity Identity over the canonical listing; golden values for fixture packages; stable under order, timestamps and listing order; changes on any byte or path change.
- [ ] supported-vocabularies Supported vocabulary pairs declared once, pinned by a test to `docs/vocab/cardano/transactions.ttl`; unknown pair refused by name.
- [ ] examples-discipline `checkPackageExamples` / `examplesHold`; a test with a never-firing rule makes it fail.
- [ ] wallet-migration Migration note mapping each old key; a fixture package carrying the wallet's rule loads.

## Finalization

- [ ] rule-set-package-finalize PR body, CI green, finalization audit, ready for review.
