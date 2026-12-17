# Tasks: consumer gate and release

**Branch**: `feat/101-consumer-release` · **Plan**: [plan.md](plan.md)

## Planning

- [X] consumer-release-planning Record spec, plan, models and tasks for #101.

## Slice S1 — graph identities, asset-flow, consumer, release

- [ ] graph-identity-full-txid Positional blank nodes scoped by the full txid; goldens and collision property test.
- [ ] asset-flow-selection Explicit transaction selection with refusals; `tx-view asset-flow --tx`.
- [ ] asset-flow-input-rows Input rows (resolved with values, unresolved marked), identity columns, fee row; goldens.
- [ ] consumer-project Consumer project linking `tx-rdf-core` and `tx-rdf-rules` only, with the wallet's pins.
- [ ] consumer-check Flake check building and running the consumer and asserting plan versions; wired into CI.
- [ ] release-per-package Per-package planner, multi-package version scripts, pin stanza; release-plan check wired into CI.
- [ ] readme-relationship README relationship section records the wallet as a library consumer.

## Finalization

- [ ] consumer-release-finalize PR body, CI green, finalization audit, ready for review.
