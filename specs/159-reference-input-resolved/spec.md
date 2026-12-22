# Spec — 159 a reference input carries its resolved output, as a spent input does

Issue: https://github.com/lambdasistemi/cardano-ledger-rdf/issues/159. Class:
changes behaviour (new triples on reference inputs).

## Story

Validators read configuration from reference inputs: a fee, a minimum tip, a
list of keys. A rule that must check an amount fixed by that configuration
needs the configuration's value. Today a reference input is emitted as
`a cardano:Input` with `cardano:fromTxOutRef` and nothing else, even when the
output it names is known. A spent input that resolves already carries
`cardano:resolvedTo` to an output block with the address, value and datum.
After this change, a reference input that resolves carries the same.

## Requirements

- **reference-input-resolved** — when the output a reference input names is
  resolvable from the supplied producing transactions, the reference input
  carries `cardano:resolvedTo` to an output block: address (with its
  decomposition, bech32 and `cardano:addressBytesHex`), lovelace, assets, and
  datum (inline as a plutus tree, hash with its bytes where they are known).
- **same-shape** — that output block has exactly the shape of a resolved spent
  input's block for the same output. It is written by the same code, not by a
  copy.
- **unresolved-unchanged** — a reference input whose output is not resolvable
  is emitted exactly as today.
- **spent-and-referenced** — an output that is both spent and referenced in one
  transaction (not allowed by the ledger, but possible in a malformed input)
  does not break emission. Two resolved blocks never share a name in a way that
  merges distinct triples.
- **rule-reads-the-configuration** — through the rule set package path, a rule
  reads a value in the inline datum of a reference input and compares it with
  an amount of the transaction. A transaction that matches passes, and one
  that differs by one lovelace is refused.
- **rest-unchanged** — no other triple changes. Goldens change only by the new
  blocks on reference inputs, and each change is named.
- **docs** — the vocabulary docs say that a reference input carries its
  resolved output, with an example; the changelog says what was added.

## Decisions

- The block of a resolved reference input is written by the code that writes a resolved spent input's block, so the two cannot drift. That block has no reference script, and neither does this one: the requirement first asked for one, which contradicted same-shape, and was corrected.
- A reference input whose output is paid to a Byron address stays unresolved, as before this change. The emitter cannot decompose a Byron address. Leaving the reference unresolved keeps emission and the rule set package path working, while a spent Byron output is refused as before.
- The unresolved check compares each unresolved node's full triples with its emission on the base, and no edge from any other subject may gain `cardano:resolvedTo`.
- The rule set package fixtures are constructed ledger-serialised transactions with stated provenance; the swap fixture is an on-chain transaction.

## Out of scope

Resolving outputs that are not supplied; collateral inputs; any change to how
a spent input resolves.
