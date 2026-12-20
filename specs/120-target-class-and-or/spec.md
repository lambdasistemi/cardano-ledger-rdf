# 120 — the rule subset reads cardano-keri's signer rules

Issue: https://github.com/lambdasistemi/cardano-ledger-rdf/issues/120

## User story

A signer holds cardano-keri's three signer rules
(`rules/{attestation-burn-only-chosen,no-foreign-script-carried,nothing-but-payments}.shacl.ttl`
at lambdasistemi/cardano-keri@c32c04fe44aee751036328fde5fbb7add1f0533f). `cq-rdf shacl`
(and every consumer of `tx-rdf-rules`, among them `cwt sign --rules`) loads them and
judges each transaction as Jena judged it under v0.4.0.0.

## Requirements

- **target-class-targets-instances** — `sh:targetClass C` on a node shape targets
  every SHACL instance of `C` in the data graph (SHACL 1.0 section 2.1.3.2: a node
  with `rdf:type` `C`, or a type that is a `rdfs:subClassOf*` of `C` in the data
  graph). It combines with `sh:targetSubjectsOf` and other `sh:targetClass`
  values on the same shape as a union of focus nodes, each focus judged once.
- **or-in-filter** — `||` is accepted in `FILTER`, with SPARQL 1.1 section 17.2
  semantics (an operand that errors is false unless the other operand is true),
  and with SPARQL precedence against the comparisons and `&&`, if `&&` is
  admitted.
- **ckeri-rules-load** — the three rules above load with no refusal. Any other
  construct they need (string `=` and `!=`, for example) is in scope only when it
  is a SPARQL 1.1 operator over terms; anything beyond that is a question to
  the ticket owner before it is built.
- **jena-agreement** — on cardano-keri's signer fixtures (each fixture's
  unaltered and altered transaction, with its overlay appended as Turtle, as
  `scripts/check-signer-rules.sh` at c32c04fe assembles them) the report rows
  equal Jena's, as the existing differential check compares them.
- **still-fails-closed** — every construct the README lists as refused, other
  than the ones this ticket admits, is still refused, naming itself.
- **docs-say-what-loads** — `tx-rdf-rules/README.md` ("Shapes", "Semantics") and
  `docs/cq-rdf.md` name the admitted constructs and their semantics; the
  CHANGELOGs of the touched packages carry the change.

## Out of scope

- Exit statuses of `cq-rdf shacl` (1 on violation, 2 on no rule) stay as
  documented.
- Other targets (`sh:targetNode`, `sh:targetObjectsOf`), property shapes.
