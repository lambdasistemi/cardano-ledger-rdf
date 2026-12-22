# Modules — 150

- `test/fixtures/rule-set-packages/conformance.json` — new. The index: the one place that
  states expected outcomes and identities. It replaces `identities.txt`, which is deleted;
  its reader in `RuleSetIdentitySpec` reads the index.
- `test/fixtures/rule-set-packages/packages/` — the valid packages, unmoved.
- `test/fixtures/rule-set-packages/invalid/` — new. One directory per refused case, each a
  copy of `minimal` (or `payments`) with one defect.
- `Fixtures.RuleSet.Conformance` (test support) — new. Reads the index, runs a case, and
  compares; pure comparison and coverage functions, so the controls can run them on
  altered data.
- `Cardano.Tx.RuleSetConformanceSpec` — new. The suite and its controls.
- `Cardano.Tx.RuleSetDocsSpec` — its hand-typed list of reasons gives way to the type.
- `docs/rule-set-package.md` — the specification. `tx-rdf-rules/README.md` stays the library's
  documentation and links to the page for what a package may use.

No library module changes. `RefusalReason` is read as it is exported.
