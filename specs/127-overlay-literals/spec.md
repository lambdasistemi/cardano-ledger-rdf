# Spec — 127 the overlay loader keeps the literal properties of a Turtle entity

Issue: https://github.com/lambdasistemi/cardano-ledger-rdf/issues/127. Class:
changes behaviour.

## Story

cardano-keri writes its overlays in Turtle and gives the payer entity its whole
address as `cardano:bech32`. A rule matches the payer by that address. Today
`cq-rdf overlay --in` keeps the entity and its label but drops the
`cardano:bech32`, so cardano-keri carries the address in the label instead.

## Requirements

- **literal-kept** — every literal property of an entity in a Turtle overlay
  reaches the graph `cq-rdf overlay --in` produces, with its predicate, its
  lexical form and its datatype or language tag unchanged. This covers a plain
  string (`cardano:bech32`), a typed literal (an `xsd:integer`) and a predicate
  outside the cardano vocabulary. The fixture is cardano-keri's
  `rules/fixtures/signer/burn.overlay.ttl` with a `cardano:bech32` added to one
  entity, copied with its provenance (repository, commit, path). The control is
  the same run on today's loader, which drops the property.
- **rule-reads-it** — a rule test over a transaction merged with that overlay
  matches the payer entity by its overlay `cardano:bech32`, and does not match
  when the address differs.
- **rest-unchanged** — labels, `cardano:hasIdentifier` links and their
  identifier nodes (#112), and the YAML overlay form load as before. Existing
  overlay goldens are unchanged, except where a golden's input already carried
  a literal property that was dropped: such a golden gains exactly that triple,
  named in the decision record.
- **docs** — the overlay documentation says that a Turtle entity keeps its
  literal properties, and shows the payer example.

## Out of scope

Naming raw asset-name bytes in the YAML form. Changing cardano-keri.
