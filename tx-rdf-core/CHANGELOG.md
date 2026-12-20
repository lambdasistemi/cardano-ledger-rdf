# Revision history for tx-rdf-core

## Unreleased

- Every datum node carries its plutus data as a tree: `cardano:hasPlutusData`
  leads to `cardano:PlutusConstr`, `PlutusInteger`, `PlutusBytes`,
  `PlutusList` and `PlutusMap` nodes, with explicit-index `cardano:hasField`
  and `cardano:hasEntry` nodes. Inline datums (including the collateral
  return's) and datums of the witness set are covered. The triples a datum
  node already carried (`cardano:hasRawBytes`, the typed fields of a blueprint
  decoding, or the decode error) are unchanged. See
  `docs/vocab/cardano/plutus-data.md`.
- The view reader reads the escapes of a string literal (`\t \b \n \r \f \" \' \\`), so a graph
  whose `cardano:decodeError` quotes a value is read instead of refused with
  `unexpected character: \`; the literal holds the unescaped text. An escape of any
  other character, or a literal that ends inside one, is refused with a message
  naming the escape ([#131](https://github.com/lambdasistemi/cardano-ledger-rdf/issues/131)).
- The asset-flow view renders a `donation` row, right after the `fee` row, when
  the transaction donates to the treasury (body field 22). It is rendered like
  `fee`; a transaction without a donation has no such row.
- Add `Cardano.Tx.RuleSet`: load a rule set package (version 1) from a
  directory, with its identity, its refusals and the check that every rule
  fires on its examples. See `docs/rule-set-package.md`.
- Add `supportedVocabularies` to `Cardano.Tx.Graph.Emit.Vocab`.
- The library now depends on `tx-rdf-rules`, which reads package directories;
  it has no direct dependency on `directory`, `filepath` or `unix`.

## 0.4.0.0

Initial split from `cardano-ledger-rdf`.
