# Spec: rule set package, version 1

**Issue**: #106 · **Epic**: #105 · **Branch**: `feat/106-rule-set-package`

Class: **changes behaviour** (new library surface and a new published
format). Topology: OWNER (one commit owner, one persistent auditor).

## User stories

- **publisher** — an application author lays out their transaction rules,
  overlay, blueprints and examples as one directory with a manifest, checks
  that every rule fires on its violating examples and is silent on its
  satisfying ones, and publishes the directory (or an archive of it) together
  with its identity.
- **consumer** — `cq-rdf shacl` (#107) and `cwt` (cardano-wallet-tools#40)
  call one loader with a package directory and the identity they pin, and get
  either a compiled package or one refusal naming the file and the reason.
- **independent implementer** — reproduces a package's identity from the
  documentation alone (one shell pipeline of standard tools).

## Requirements

Each requirement is a rule of the format; the docs page states it and a test
covers it (epic invariant 7).

| name | requirement |
|---|---|
| manifest-at-root | A package is a directory whose root holds the manifest file `rule-set.json`. A directory without it is refused naming the missing path. |
| manifest-json | The manifest is one UTF-8 JSON object. Unknown keys, repeated keys, missing required keys and values of the wrong form are refused, naming `rule-set.json` and the key. |
| format-version | Key `format` is the number `1`. Any other value is refused by name as an unknown format version. |
| package-name-version | Keys `name` and `version` are non-empty strings; `name` is lowercase letters, digits and `-`. |
| vocabulary-binding | Key `vocabulary` is an object with `iri` and `version`, naming the ontology IRI and its `owl:versionInfo`. A pair the emitter does not declare as supported is refused, naming both values. |
| supported-vocabularies-one-place | The emitting library declares the vocabularies it supports in exactly one exported value; a test pins it to the ontology IRI and `owl:versionInfo` of `docs/vocab/cardano/transactions.ttl`. |
| evidence-profile | Key `evidence` is a list, possibly empty, of distinct names among `resolved-inputs`, `overlay`, `typed-datums`. `overlay` without an `overlay` key is refused. |
| overlay-file | Optional key `overlay` names one Turtle file the emitter's overlay loader accepts, with no `owl:imports`. |
| blueprints-by-script | Optional key `blueprints` is a list of objects `{script, file}`: `script` is 56 lowercase hex digits, distinct across the list; `file` is a CIP-57 blueprint the library parses. |
| rules-listed | Key `rules` is a non-empty list of objects `{file, examples}`; `file` ends in `.shacl.ttl`, distinct across the list, and compiles under the supported SHACL subset (a construct outside it is refused by the subset's own name). |
| examples-both-kinds | Each rule's `examples` has `violating` and `satisfying`, each a non-empty list of objects `{transaction, producers}`; `transaction` is a Conway transaction file (raw CBOR, CBOR hex, or a text envelope); `producers` is an optional list of transaction files whose outputs resolve the example's inputs. |
| relative-paths | Every file reference is a relative path with `/` separators, no empty, `.` or `..` segment, no leading `/`, no backslash; it names a regular file inside the package. Anything else is refused as escaping the package. A symbolic link anywhere in the package is refused. |
| missing-file | A referenced file that does not exist is refused, naming it. |
| identity-listing | The identity is `sha256:` followed by the lowercase hex SHA-256 of the listing: one line per regular file of the package, `<lowercase hex sha256 of its bytes>  <relative path>\n` (two spaces), sorted by the path's UTF-8 bytes. Every regular file counts, referenced or not. A path containing a newline or a byte outside printable UTF-8 is refused. |
| identity-stable | The identity does not depend on file order on disk, timestamps, permissions or directory listing order, and changes when any byte or any path changes. |
| identity-pin | A loader called with an expected identity refuses a package whose identity differs, naming both. |
| examples-discipline | A library function reports, for every rule and every example, whether the rule fires (at least one validation result from that rule's shapes) on its violating examples and is silent on its satisfying ones; the package's examples hold only when every entry is as expected. An example graph is the graph the emitter produces for the transaction with the package's overlay and blueprints, its inputs resolved from the example's producers. |
| refusal-names-file | Every refusal names a file (or the package root) and a reason; nothing is skipped or partially loaded. |
| publication | A package is published as its directory, or an archive that unpacks to it, together with its identity; consumers pin the identity. Network fetching is not part of the format. Rules never travel inside a transaction bundle. |
| wallet-migration | The wallet's current rule set file (cardano-wallet-tools `docs/bundle.md`, "The rule set file") is expressible as a v1 package; the docs page maps each old key to its v1 form, and a fixture package carrying the wallet's rule loads. |

## Rejection behaviour

One refusal value, carrying the file (relative to the package root, or the
root itself) and a named reason. Reasons cover at least: malformed manifest,
unknown format version, unsupported vocabulary, unsupported construct, missing
file, path escaping the package, symbolic link, identity mismatch, undecodable
example transaction, unreadable file, limit exceeded.

## Observable success

- `docs/rule-set-package.md` states every requirement above; `docs/vocab.md`
  and the `shacl` section of `docs/cq-rdf.md` link to it; `mkdocs build
  --strict` passes.
- The unit suite holds one test per refusal reason, golden identities for the
  fixture packages, the stability properties, the vocabulary pin, the
  examples-discipline positive and negative case, and the wallet-migration
  fixture.

## Out of scope

`cq-rdf` command changes (#107), wallet changes (cardano-wallet-tools#40),
network fetching, signing, extending the SHACL subset, archive reading in the
loader (the loader reads a directory).
