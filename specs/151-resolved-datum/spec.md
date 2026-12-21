# Spec — 151 the output of a resolved input carries its datum

Issue: https://github.com/lambdasistemi/cardano-ledger-rdf/issues/151. Class:
changes behaviour (new triples in the transaction graph). Needed by
cardano-keri #762.

## Story

A rule needs to read a field of the datum of a spent output, for example the
address a script's datum commits a refund to, so that it can check an output
pays that address. Today, a graph built with resolved inputs gives a resolved
output its type, address and value, but not its datum (`emitResolvedInput`,
tx-rdf-core/src/Cardano/Tx/Graph/Emit/Project.hs). An output of the
transaction itself carries `cardano:hasDatum` and the plutus data tree.

## Requirements

- **inline-datum** — a resolved output with an inline datum carries
  `cardano:hasDatum` to a `cardano:Datum` node in the same shape as an output
  of the transaction: `cardano:hasHash` (the DatumHash identifier), the decoded
  or opaque form a blueprint gives, and `cardano:hasPlutusData` with the data
  tree. It reuses the emission of an output's datum (`emitOutputDatum` and
  what it calls), with node names of its own that cannot collide with the
  transaction's outputs.
- **hash-datum** — a resolved output with a datum hash carries
  `cardano:hasDatum` with `cardano:hasHash`. When the datum's bytes are
  available (the spending transaction's witness datums, or the producer's), the
  same node also carries `cardano:hasPlutusData`. Otherwise it carries the hash
  alone, and nothing is invented.
- **no-datum** — a resolved output with no datum gets no `cardano:hasDatum`,
  and an unresolved input is unchanged.
- **rule-reads-the-datum** — a SHACL rule in the tests reads a field of a
  resolved output's datum, such as an address committed in it, and checks an
  output against it. The rule passes on an honest transaction and fails when
  the output pays elsewhere: a positive case and a negative control, through
  the same path a rule set package takes.
- **rest-unchanged** — graphs with no resolved datum are byte-identical. Every
  golden that changes gains only the new datum triples, and each is named in
  the decision record.
- **docs** — the graph docs show the datum on a resolved output, and the
  changelog names it.

## Decisions

- **The datum bodies:** `emitWithDatums` takes the known datum bodies by hash, and `emit` is `emitWithDatums` with none, so `emit` keeps its signature. A hash datum takes its bytes from the spending transaction's witness datums first, then from the producers' witness datums, the earliest producer first. A hash whose body is not known stays hash-only. The rule set package path and `tx-graph --producer` both pass the producers' witness datums.
- **Not taken:** another argument to `emit`, or a record in place of `ResolvedUTxO`. Both break every caller.
- **Breaking changes:** `projectBody` takes the known datums, and `PackageExample` has a field for them. Both are exported, so the change is declared with a `BREAKING CHANGE:` footer, and the release is a PVP major for tx-rdf-core.
- **Node names:** the datum of a resolved output reuses the output datum emission, including the blueprint decode, and its nodes are named apart from the nodes of the transaction's own outputs.
- **Script credentials:** the SHACL rule ties the script bytes to the payment script credential of the same identifier. A key paid with the script's bytes is refused.

## Out of scope

Reference inputs, collateral inputs, the asset-flow view, and changes to the
vocabulary beyond what the shape needs (none expected).
