# Spec: the overlay loader accepts `cardano:hasIdentifier` IRIs

Issue: lambdasistemi/cardano-ledger-rdf#112 · Parent: lambdasistemi/cardano-wallet-tools#45.

Class: **changes behaviour** (overlay loading in `tx-rdf-core`).

## User story (P1)

**Overlay author.** I write a rule set overlay in the graph's own form, naming
each identifier by its `urn:cardano:id:<leafType>:<hex>` IRI (as the emitter and
the published resolution books do), and the package loads and checks exactly as
the same overlay written with blank-node identifiers. When I make a mistake in
an identifier reference, the refusal names the reference I wrote; it never says
the entity has no `cardano:hasIdentifier` triples when it has some.

## Requirements

| name | requirement |
|---|---|
| `iri-identifier-loads` | An entity whose `cardano:hasIdentifier` object is an IRI reference `<urn:cardano:id:L:H>`, where that IRI is a subject in the same file typed `cardano:Identifier` with exactly one `cardano:leafType "L"` and one `cardano:bytesHex "H"`, loads through `parseRulesTurtleText` into the same `EntityIdentifier` the blank-node form gives. Blank-node and IRI references may be mixed within one entity and one file; source order of identifiers is kept. |
| `iri-and-blank-forms-compile-equal` | `compileOverlay` of an overlay written with IRI identifiers and of the same overlay written with blank-node identifiers give the same `overlayTriples` (as a set) and the same `overlayEntities`. |
| `package-iri-overlay-examples-hold` | The epic's internal-movement package (fixture `epic-45/fixtures/internal-movement`), with its overlay written in the IRI form, loads through the rule set package loader and its examples hold: the violating example fires, the satisfying example is silent — the same outcomes as the blank-node form. |
| `no-silent-identifier-drop` | Every `cardano:hasIdentifier` object of an entity is either resolved or refused with a `ParserError` that names the object as written (a prefixed name, a string literal, an integer). The message "has no 'cardano:hasIdentifier' triples" is given only when the entity has zero `cardano:hasIdentifier` triples. |
| `unknown-iri-identifier-refused` | An IRI `cardano:hasIdentifier` object that is not described in the file (no subject with that IRI) is refused naming the IRI, as an unknown blank node is today. An IRI subject that is described but not typed `cardano:Identifier`, or lacks exactly one `leafType` / `bytesHex`, is refused naming the IRI. |
| `iri-identifier-must-be-canonical` | An IRI identifier whose text is not exactly `urn:cardano:id:` + its `leafType` literal + `:` + its `bytesHex` literal is refused naming the IRI and the expected IRI: such a node would silently match nothing in the transaction graph. This holds on every path that loads overlays through the Turtle parser (package `compileOverlay` and the `cq-rdf overlay` / `tx-graph --rules` loaders). |
| `blank-node-form-unchanged` | The blank-node form loads exactly as before: existing `LoadTurtleSpec`, `RuleSet*Spec` and case-study checks pass unchanged, and the existing blank-node refusal messages are byte-identical. |
| `overlay-docs` | The overlay section of `docs/rule-set-package.md` states that an identifier may be a blank node or its `urn:cardano:id:` IRI, and the refusals above. `RuleSetDocsSpec` stays green. |

## Rejection behaviour

Every refusal names the file, the line, and the reference as written. Nothing is
dropped silently.

## Non-goals

- Prefixed-name identifier references (e.g. `id:x`) and literal objects are not
  accepted; they are refused naming the object (`no-silent-identifier-drop`).
- No inference of `leafType` / `bytesHex` from the IRI: an IRI identifier must
  still be described in the file.
- No change to the rule set package format, the emitter, the YAML overlay
  surface, `tx-rdf-rules`, `docs/cq-rdf.md`, or any other repository.
- IRI entity subjects (the entity itself named by a full IRI) stay refused.
