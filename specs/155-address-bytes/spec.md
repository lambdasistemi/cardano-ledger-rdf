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

## Out of scope

Byron addresses (refused today); string functions in the rule subset; any
change to how credentials or the bech32 form are emitted.
