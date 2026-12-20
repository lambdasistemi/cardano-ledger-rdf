# Plan — 120

Class: changes behaviour (the rule checker admits more shapes). OWNER slice.

## Strategy

- Shape reading admits `sh:targetClass`; focus-node selection adds the instance set.
- The SPARQL subset parser and evaluator admit `||` (and whatever terms-level
  operator the three ckeri rules need, per spec **ckeri-rules-load**).
- The corpus (`tx-rdf-rules/test/corpus`) gains the three ckeri rules and the
  ckeri signer fixtures (copied, provenance in a comment line naming
  lambdasistemi/cardano-keri@c32c04fe), so the existing Jena differential
  (`checks.shacl-differential`) proves **jena-agreement**, and the unit corpus
  proves **ckeri-rules-load** and the per-fixture verdicts.
- Focused corpus shapes for each new construct (union of targets, subclass
  instance, `||` with an erroring operand) beside the ckeri ones.

## Live boundary

After the push: the issue's reproduce command with
`--override-input cardanoLedgerRdf github:lambdasistemi/cardano-ledger-rdf/<head>`
prints no `unsupported construct`. Exit status differences documented in the
issue are not this ticket's.

## Slice

One slice: `rule-subset-target-class-and-or`.
