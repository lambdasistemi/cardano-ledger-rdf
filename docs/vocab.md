# Vocabulary

The `cardano:` predicates emitted by [`cq-rdf body`](cq-rdf.md) are defined
by an ontology owned by this repository. Treasury-accountability overlays
use the separate `treasury:` namespace so application terms do not pollute
the ledger-level Cardano vocabulary; treasury predicates are emitted by
[`cq-rdf overlay`](cq-rdf.md) when an operator `overlay.yaml` imports them.

## Namespaces and dereference URLs

| Prefix | Namespace IRI | Ontology file |
|---|---|---|
| `cardano:` | `https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#` | [`vocab/cardano/transactions.ttl`][cardano-deployed] |
| `treasury:` | `https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/treasury#` | [`vocab/treasury/overlay.ttl`][treasury-deployed] |

The namespace IRI ends in `#`; stripping the fragment yields the *base*
URL of the namespace. Each base URL serves a small landing page that
links to the canonical Turtle document, so an LLM, an RDF tool, or a
human pasting the IRI into a browser always lands on something useful:

- [`/vocab/cardano/`](vocab/cardano/index.md) — `cardano:` landing page,
  links to [`transactions.ttl`][cardano-deployed].
- [`/vocab/treasury/`](vocab/treasury/index.md) — `treasury:` landing
  page, links to [`overlay.ttl`][treasury-deployed].

The TTL sources are mirrored from the repository root verbatim:

- `vocab/cardano/transactions.ttl` (source) → [`/vocab/cardano/transactions.ttl`][cardano-deployed]
- `vocab/treasury/overlay.ttl` (source) → [`/vocab/treasury/overlay.ttl`][treasury-deployed]

[repo]: https://github.com/lambdasistemi/cardano-ledger-rdf
[cardano-ttl]: https://github.com/lambdasistemi/cardano-ledger-rdf/blob/main/vocab/cardano/transactions.ttl
[cardano-deployed]: vocab/cardano/transactions.ttl
[treasury-ttl]: https://github.com/lambdasistemi/cardano-ledger-rdf/blob/main/vocab/treasury/overlay.ttl
[treasury-deployed]: vocab/treasury/overlay.ttl

## Ownership

`lambdasistemi/cardano-ledger-rdf` is the source of truth for the
`cardano:` namespace. Changes go through PRs on this repo; downstream
consumers (the case studies here, `cardano-tx-tools`, the
`cardano-knowledge-maps` graph browser) pin against tagged releases.

The vocabulary was migrated from `cardano-knowledge-maps` in
[#19](https://github.com/lambdasistemi/cardano-ledger-rdf/issues/19) so
the ontology now travels with the code that emits its predicates.

## Standard prefix in SPARQL

```sparql
PREFIX cardano:  <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#>
PREFIX treasury: <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/treasury#>
```

Every query under [Case studies](case-studies/index.md) opens with this
PREFIX line. Case-study `overlay.yaml` files opt in to the treasury
namespace via an `imports: [treasury]` block; predicates from
non-imported ontologies fail the YAML parser with a clear error.

## What `PaymentKey` means on a signer

A required signer of a transaction (`cardano:hasRequiredSigner`), a
signature leaf of a native script (`cardano:requiresSigner`) and a key
witness (`cardano:hasVerificationKey`) each name an identifier with
`cardano:leafType "PaymentKey"`. On a signer the word means only a key hash
that signs, whatever its role: the ledger states no role there, so the
graph does not invent one.

Such an identifier does not join with the same hash under another kind. A
required signer whose hash is also the hash of a DRep key, a stake key, a
pool key or a committee key is one `PaymentKey` identifier, and the voter,
certificate or credential position is another one. A rule that must relate
the two compares their `cardano:bytesHex`.

## Versions in use

The emitter declares the versions it writes in one value, `supportedVersions`.
A [rule set package](rule-set-package.md) binds its rules to one of them by the
ontology IRI and its `owl:versionInfo`; any other pair is refused. The examples
of a package are judged on the graph of the version its manifest names, and a
program asks for that graph with `emitVersion`. `emit` and `emitWithDatums`
write the first version.

The commands that write a graph (`cq-rdf overlay`, `body` and `blueprint`, and
`tx-graph`) write the first version, `0.1.0-phaseA`. Each says so on standard
error and in its help.

## What a version promises about the graph

For one vocabulary version, the same transaction, resolved inputs, datums known
from producer transactions and blueprints give the same set of statements, with
every IRI and literal the same to the character. The names of blank nodes and
the order and repetition of statements are not part of the promise. Labels given
to operator entities do not change the statements. The statements of an overlay
are joined by the reader and do not depend on the version.

The predicates made from blueprint fields are part of the graph, in the
namespace `https://lambdasistemi.github.io/cardano-rdf/fixtures/tx#`. A
library caller that judges a graph serialises it with `typedPredicateSlug`, as
the examples check does, or the rules' predicates match nothing.

A change to that graph, a statement gained, lost or changed, takes a new
version, and the emitter goes on writing each earlier one. There is one
exception: a wrong statement may be corrected under the same version, announced
in the release notes with the versions it affects.

The repository keeps, for each version, the inputs of a set of transactions and
the graph each one gives
(`test/fixtures/vocabulary-versions/`), and a test fails when a graph changes.

Two limits remain:

- `cq-rdf shacl --rules` and `validateWithPackage` judge a graph that was made
  elsewhere and carries no version. The caller makes it with the version the
  package names.
- `cardano:hasCostModels` prints a value as the ledger library shows it, and
  `cardano:decodeError` the error as the blueprint decoder shows it. An upgrade
  can change these literals; the recorded graphs then fail, so it is noticed.

## Validation

A local validation gate ([#40](https://github.com/lambdasistemi/cardano-ledger-rdf/issues/40),
ported from `cardano-knowledge-maps`) runs in CI and `nix flake check`,
and locally via `just`:

| Gate | Recipe | Script | Checks |
|---|---|---|---|
| `vocab-validate` | `just vocab-validate` | `scripts/validate-ttl.py` | TTL well-formedness of every `vocab/**/*.ttl` |
| `vocab-owl-smoke` | `just vocab-owl-smoke` | `scripts/owl-smoke.py` | OWL 2 RL inference smokes over the EYE closure |
| `vocab-accessibility` | `just vocab-accessibility` | `scripts/vocab-accessibility.py` | every term carries a label/comment for dereference |

All three are also `nix flake check` derivations (`vocab-validate`,
`vocab-owl-smoke`, `vocab-accessibility` in `nix/checks.nix`) and run on
every push.
