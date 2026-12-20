# Spec — 122 every datum is decoded into its plutus data structure

Issue: https://github.com/lambdasistemi/cardano-ledger-rdf/issues/122. Class:
changes behaviour (new triples in every graph with a datum; new vocabulary).

## Story

A signer's rule set checks a payment to a key address whose inline datum names
the input it repays (cardano-keri's refund and flow payments: `Constr 3
[Constr 0 [transaction id, output index]]`). The rule joins the datum's
transaction id and index to a `cardano:TxOutRef` the transaction spends, using
only the subset the wallet runs: no property paths, no `||`, no string
functions.

## Requirements

- **structure-on-every-datum** — every datum node the graph emits that holds plutus
  data (an output's inline datum, whatever its address, the collateral
  return's, and a datum the witness set supplies for an output that names it
  by hash; not a proposal's datum node, which holds no plutus data) carries its
  plutus data as a tree of nodes. A constructor node has its constructor index
  and one field node per field. A field node has an explicit field index and
  the field's value node, with no `rdf:List`. An integer node has an
  `xsd:integer` value of any size, negatives included. A bytes node has a
  `cardano:bytesHex` value, the same lowercase hex and datatype that
  `cardano:hasTxId` nodes use. Lists are indexed entries like fields. Maps are
  indexed entries, each with a key node and a value node.
- **nothing-removed** — no triple emitted today is removed: `cardano:hasRawBytes`
  and the blueprint-typed decoding by script hash stay as they are.
- **repayment-join-rule** — a rule in the wallet subset joins the repayment
  datum's transaction id (by a shared `cardano:bytesHex` value, plain equality)
  and output index to a spent `cardano:TxOutRef`. It is tested on the
  transaction of cardano-keri's `rules/fixtures/signer/checkpoint-convict.unaltered.ttl`
  (re-emitted from its CBOR, provenance recorded): the honest transaction passes.
  A control whose datum names an input the transaction does not spend is
  reported.
- **vocabulary-declared** — the new classes and properties are declared in
  `vocab/cardano/transactions.ttl` with labels and comments, and the vocabulary
  checks pass.
- **docs** — the emitter docs say how constructors, fields, integers, bytes,
  lists and maps are emitted, with one example; tx-rdf-core's CHANGELOG names it.

## Out of scope

Redeemers (#123); datums given only by hash with no witness; any change to
the blueprint-typed decoding.
