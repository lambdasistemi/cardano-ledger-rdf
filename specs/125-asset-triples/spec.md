# Spec — 125 an output's assets as one triple per asset

Issue: https://github.com/lambdasistemi/cardano-ledger-rdf/issues/125. Class:
changes behaviour (new triples; nothing removed).

## Story

A rule set author writes "some output holds token X", for an output that holds
several assets. Today an output's assets are an `rdf:List` behind
`cardano:hasAssetValue`, and membership needs a property path, which the rule
subset refuses. After this change, the author matches one triple pattern from
the output to an asset entry, then the entry's asset class and quantity.

## Requirements

- **asset-per-triple** — every value-bearing subject that has a
  `cardano:hasAssetValue` list (an output, a resolved input's output, the
  collateral return, and any other subject that has one today) also has one
  `cardano:hasAsset` edge to each asset entry of that list. These are the
  same `cardano:Asset` nodes the list cells point at, each carrying its asset
  class (`cardano:hasIdentifier`) and its `cardano:quantity`. The number of
  `hasAsset` edges equals the number of entries; no entry is missed or doubled.
  A subject with no multi-asset value has none. Lovelace is not an entry.
- **membership-rule** — a rule test on a cardano-keri registry creation (the
  issue's example, preprod
  0359540cd9617cc65ae3d60c47fbb2df308032aafe97f28579e012c27e6c1f22, or one
  built from recorded inputs with the same shape) finds the output holding the
  minted attestation token among several assets, with no property path. A
  control in which the token is missing from that output makes the rule report.
  Provenance is recorded; when the CBOR is not in a repository, the test builds
  the transaction from recorded inputs.
- **nothing-removed** — the `rdf:List` behind `cardano:hasAssetValue` and every
  triple emitted today stay; existing goldens change only by added triples.
- **vocabulary-declared** — `cardano:hasAsset` is declared (it is). If its
  description no longer fits, it is updated, with its label and comment
  checked on parsed triples.
- **docs** — the vocabulary docs show an output with two assets, with both the
  list and the `hasAsset` edges, on one consistent example.

## Out of scope

Asset class parts (#124, merged). Removing the list.
