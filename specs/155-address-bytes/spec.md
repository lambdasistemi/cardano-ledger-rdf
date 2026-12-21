# Spec — 155 an address node carries the hex of the whole ledger address

Issue: https://github.com/lambdasistemi/cardano-ledger-rdf/issues/155. Class:
changes behaviour (a new triple on every address node).

## Story

A script datum can hold an address as the raw bytes the ledger serialises:
header byte, payment credential, stake part. A refund address kept as a byte
string is one example. A rule wants to compare that datum field, a
`cardano:bytesHex` literal, with the address of an output. The rule subset has
no string function, so it cannot assemble the address from its credential and
header. After this change, every address node also carries the hex of its full
ledger serialisation, and a rule compares the two by plain equality.

## Requirements

- **address-bytes** — every address node, whether it is the address of an
  output, of a resolved input or of a collateral return, carries
  `cardano:addressBytesHex`. Its value is the lowercase hex of the address as
  the ledger serialises it, the bytes its bech32 form encodes. It is the same
  literal for the same address wherever the address appears.
- **every-shape** — enterprise, base (key or script in either part) and pointer
  addresses all carry it; for each, the hex decodes to the same address.
- **rule-compares** — a SHACL rule through the rule set package path compares
  a datum's `cardano:bytesHex` with an output's `cardano:addressBytesHex` by
  equality. A matching address passes, and an address that differs only in its
  stake part or only in its header (network) is refused.
- **vocabulary** — `cardano:addressBytesHex` is declared in
  vocab/cardano/transactions.ttl with its range and description, and listed in
  the vocabulary docs.
- **rest-unchanged** — no other triple changes. Existing goldens change only by
  the new triple, and each change is named.
- **docs** — the vocabulary docs show an address node with the new literal,
  plus a rule example comparing it with a datum field; the changelog says what
  was added.

## Decisions

- The value is the hex the emitter already computes for the name of the address node, written as one triple in the block that introduces the node. Every address node is written there, so the literal is the same for the same address wherever it appears.
- The term is declared in the vocabulary with domain `cardano:Address` and range `xsd:string`, in the same commit as the emitter, because an emitted term must be declared.
- The tests never type an expected hex: they decode the bech32 literal of each node and compare the ledger's serialisation of that address with the new literal.
- Goldens gain only the new line, after the bech32 line of each address node.
- The rule example joins a datum field's `cardano:bytesHex` with the address bytes of an output bound to the transaction by `cardano:hasOutput`, so an input spent at the same address does not count as a payment.
- Resolved collateral inputs and reference inputs reach the same registry. No fixture holds one, so they are covered by the shared code path, not by a test.

## Out of scope

Byron addresses (refused today); string functions in the rule subset; any
change to how credentials or the bech32 form are emitted.
