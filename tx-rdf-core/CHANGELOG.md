# Revision history for tx-rdf-core

## Unreleased

- Add `Cardano.Tx.RuleSet`: load a rule set package (version 1) from a
  directory, with its identity, its refusals and the check that every rule
  fires on its examples. See `docs/rule-set-package.md`.
- Add `supportedVocabularies` to `Cardano.Tx.Graph.Emit.Vocab`.
- The library now depends on `tx-rdf-rules`, which reads package directories;
  it has no direct dependency on `directory`, `filepath` or `unix`.

## 0.4.0.0

Initial split from `cardano-ledger-rdf`.
