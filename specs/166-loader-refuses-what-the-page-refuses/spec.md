# Spec: the loader refuses, and loads, what the format page says

Issues:
https://github.com/lambdasistemi/cardano-ledger-rdf/issues/165,
https://github.com/lambdasistemi/cardano-ledger-rdf/issues/166,
https://github.com/lambdasistemi/cardano-ledger-rdf/issues/167.
The specification is `docs/rule-set-package.md`. The loader changes; the format does not.

## Story

A signer pins a package. On any machine the same directory gives the same identity and the
same answer. A package whose blueprint or overlay holds something the loader cannot read
is refused by name, so no rule stays silent on data that nobody read.

## Requirements

### File names (165)

- **names-are-utf-8-bytes**: the reader takes the names of a package from the directory as
  bytes and reads them as UTF-8. The locale of the process has no part in it.
- **same-answer-in-every-locale**: `rules id`, `rules check` and `shacl --rules` give the same
  exit code and the same bytes on both outputs in C, POSIX, C.UTF-8 and a single-byte
  locale, for a package with names outside ASCII, a rule file and an example among them, and
  for a refused one. The identity is the one a UTF-8 locale gives at 17edf3b.
- **not-utf-8-is-refused-by-name**: a file or directory whose name is not UTF-8 is an
  unrepresentable path. The printed refusal shows the offending byte as an escape, not a
  replacement character, so two such names print differently.

### Blueprints (166)

- **unread-keyword-refused**: in a schema of a package's blueprint, a member that is neither in
  the page's list of members read nor `description` nor `$comment` is refused as invalid
  content, naming the keyword. This holds beside `schema`, `$ref`, `anyOf` or `dataType` as
  well as alone, whatever its value, at any depth, in every definition and in the datum and
  redeemer of every validator, used or not.
- **dangling-reference-refused**: a `$ref` in effect that names no definition is refused as
  invalid content, naming the reference, in the same places.
- **allowed-blueprints-still-load**: a schema that states no type, `description`, `$comment`, a
  `null` optional member, a recursive definition and any member outside a schema load as
  before. A member without effect, because an earlier one gives the type, is not judged
  below its own name. Every blueprint committed here, in amaru-treasury-tx and in
  cardano-wallet-tools loads.

### Overlays (167)

- **import-refused-however-spelled**: a statement whose predicate is `owl:imports` once names are
  resolved is refused: through `@base`, through a relative `@prefix`, or with `\u` escapes.
- **entity-rules-see-resolved-names**: the entity checks of the page hold however a class, a
  predicate or a node is written. An entity typed through `@base` needs its label; a second
  label written with the full IRI of the entity is a second label.
- **identifier-values-checked-alike**: every node typed `cardano:Identifier`, referenced or not,
  has one leaf type and one bytes value, each a plain string. A language tag, a datatype
  (`xsd:string` written out included), an IRI, a blank node, a number or a second value is
  refused, naming the node or the predicate.
- **allowed-overlays-still-load**: on a node no entity references, the same statement written
  twice, a reserved leaf type name with 64 hex digits (56 for `ScriptHash`) and an IRI
  that is not the canonical one still load. The page allows them.

### All three

- **identities-unchanged**: no digest in `conformance.json` changes and every package in it
  keeps its outcome.
- **cases-in-the-suite**: each fix adds its cases to the index, and the page's refusal rows name
  them. A package that a file system may refuse to hold is a built case.
- **limits-removed**: each fix removes its known-limit sentences from the page and the words that
  point to them. No other statement of the format changes.

## Out of scope

The format, new SHACL or Turtle syntax, the release, `cq-rdf blueprint` and the overlay
compiler's blueprints: they keep reading what they read. Resolving `@base` in the entity
reader also reaches `cq-rdf overlay`; import targets there stay as written, relative to the
importing file.
