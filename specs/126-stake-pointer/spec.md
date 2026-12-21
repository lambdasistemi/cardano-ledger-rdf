# Spec — 126 a pointer stake reference is distinguishable from no stake reference

Issue: https://github.com/lambdasistemi/cardano-ledger-rdf/issues/126. Class:
changes behaviour (new triples; nothing removed).

## Story

A cardano-keri payment rule checks that an output at a deployment script has no
stake reference. Today an address with a pointer stake reference and one with
none look the same: neither has `cardano:hasStakeCredential`. So "no stake
credential" also accepts a pointer. The address node does carry its full
address as `cardano:bech32`, but a rule that names only the script, not the
whole address, cannot use it. After this change the pointer is in the graph,
and "no stake reference" is written as the absence of both edges.

## Requirements

- **pointer-emitted** — an address whose stake reference is a pointer has one
  edge to a pointer node carrying the pointer's three numbers: slot,
  transaction index and certificate index, as integers. Use existing vocabulary
  where its description fits, and declare new terms otherwise. An address with
  a stake credential keeps `cardano:hasStakeCredential`, as today. An address
  with no stake reference has neither edge.
- **no-stake-rule** — a rule test: "an output at script S has no stake
  reference" passes for an output with no stake reference. It reports for an
  output to the same script with a pointer, and for one with a stake
  credential. The control is the same rule written today ("no
  hasStakeCredential"), which wrongly passes the pointer case. "At script S"
  means a payment credential that is a script (kind) with S's bytes; a key with
  the same bytes is not at S, and the rule the docs show says so. Each pointer is
  checked against its own address. Fixtures are
  built from recorded inputs, with provenance (a pointer address can be built;
  its bytes come from the ledger's serialisation).
- **bech32-stays** — the address node's `cardano:bech32` stays the full address.
  Pointer and no-stake addresses of the same script give different literals.
  One test shows it.
- **nothing-removed** — every triple emitted today stays; existing goldens
  change only by added triples.
- **vocabulary-declared** — every new term is declared with its own label and
  comment, checked on parsed triples.
- **docs** — the vocabulary docs show the three cases (stake credential,
  pointer, none) on one consistent example, and how a rule says "no stake
  reference".

## Out of scope

Resolving a pointer to the credential it points at (needs chain state).
Literal properties in overlays (#127).
