# Spec — 131 the view reader reads escaped string literals

Issue: https://github.com/lambdasistemi/cardano-ledger-rdf/issues/131. Class:
changes behaviour (graphs that were refused are read).

## Story

A consumer of the packaged views (cwt's signer view among them) runs `tx-view`
on the graph of a transaction whose datum does not match its blueprint. The
graph carries `cardano:decodeError` with a quoted string; the view reads it and
shows the asset flow, instead of refusing the whole graph.

## Requirements

- **escaped-quote-read** — the issue's reproduction graph (a literal holding
  `\"`) is read by the view reader; the literal's value is the unescaped string.
  The issue's control (a plain literal) still reads as before.
- **every-echar-read** — every Turtle 1.1 `ECHAR` escape (`\t \b \n \r \f \" \'
  \\`) in a string literal reads as its character.
- **emitter-round-trip** — for any string, the emitter's escaping
  (`escapeTurtleString`) read back by the view reader gives the original string
  (a property test).
- **bad-escape-refused** — a backslash followed by any other character, or a
  graph that ends inside an escape, is refused: an unknown escape is named, and a
  graph ending at the backslash is refused by the statement reader, which quotes
  the statement up to it; an unterminated literal is still refused.
- **mismatched-datum-flow-shown** — the asset-flow view of a graph emitted from a
  transaction whose datum fails its blueprint (so the graph carries
  `cardano:decodeError` with quotes) shows the transaction's rows.
- **changelog** — tx-rdf-core's CHANGELOG names the fix.

## Out of scope

`\u`/`\U` escapes (UCHAR), which the emitter does not write; the overlay loader
(#127); the cwt-level case, carried by the cwt pin move that takes this release.
