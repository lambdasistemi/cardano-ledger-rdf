# Rule set package

A **rule set package** is a directory that carries an application's
transaction rules together with everything needed to trust them: the SHACL
rules, the overlay naming what the signer watches, the blueprints that type
datums, and for every rule the transactions on which it must fire and the
ones on which it must stay silent. It is published with its **identity**, a
digest of its content, so that a consumer can pin exactly the rules it
reviewed.

This page is the reference for **version 1** of the format. The loader is
`Cardano.Tx.RuleSet` in the `tx-rdf-core` library: a pure compile of the files
of a package, and `loadRuleSetPackage`, which reads a directory and compiles it.

## Who uses it

| You are | You do | You get |
|---|---|---|
| a publisher | lay the directory out, run the examples check, publish the directory (or an archive of it) with its identity | rules a consumer can pin |
| a consumer | call the loader with the directory and the identity you pin | a compiled package, or one refusal naming the file and the reason |
| an independent implementer | follow [Reproducing an identity](#reproducing-an-identity) | the same identity, with standard tools only |

## Layout

```text
my-rules/
├── rule-set.json            the manifest, at the root
├── overlay/operator.ttl     optional: what the signer watches
├── blueprints/order.json    optional: CIP-57 blueprints
├── rules/payment.shacl.ttl  one file per rule
└── examples/
    ├── small.hex            transactions the rules are checked on
    └── large.hex
```

Only the manifest has a fixed name. Every other path is chosen by the
manifest, and is relative to the package root.

## The manifest

`rule-set.json` is one UTF-8 JSON object. The smallest package:

```json
--8<-- "test/fixtures/rule-set-packages/packages/minimal/rule-set.json"
```

| key | value |
|---|---|
| `format` | the number `1` |
| `name` | lowercase letters, digits and `-`; not empty |
| `version` | a non-empty string |
| `vocabulary` | `{"iri": …, "version": …}`: the ontology IRI and its `owl:versionInfo` |
| `evidence` | a list, possibly empty, of distinct names among `resolved-inputs`, `overlay`, `typed-datums` |
| `overlay` | optional: one Turtle file |
| `blueprints` | optional: a list of `{"script": …, "file": …}` |
| `rules` | a non-empty list of `{"file": …, "examples": {"violating": […], "satisfying": […]}}` |

An example is `{"transaction": …}` with an optional `"producers": […]`: the
transaction files whose outputs the example's inputs spend, so that rules can
judge the value and the address of what is spent. A transaction file is a
Conway transaction as raw CBOR, CBOR hex, or a text envelope.

Supported vocabulary: the ontology
`https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano/transactions`
at version `0.1.0-phaseA`. The library declares the supported pairs in one
value, `supportedVocabularies`, and a test pins it to the ontology file.

## Requirements

Every row is a rule of the format, with the specification that checks it.

| name | rule | covered by |
|---|---|---|
| `manifest-at-root` | A package is a directory whose root holds `rule-set.json`. A directory without it is refused, naming the missing path. | `RuleSetRefusalSpec` |
| `manifest-json` | The manifest is one UTF-8 JSON object. Unknown keys, repeated keys, missing keys and values of the wrong form are refused, naming `rule-set.json` and the key. | `RuleSetRefusalSpec` |
| `format-version` | `format` is the number `1`. Any other value is refused as an unknown format version. | `RuleSetRefusalSpec` |
| `package-name-version` | `name` and `version` are non-empty strings; `name` is lowercase letters, digits and `-`. | `RuleSetRefusalSpec` |
| `vocabulary-binding` | `vocabulary` names the ontology IRI and its version. A pair the emitter does not support is refused, naming both values. | `RuleSetRefusalSpec`, `RuleSetVocabularySpec` |
| `supported-vocabularies-one-place` | The supported vocabularies are declared in exactly one exported value, pinned by a test to the ontology file. | `RuleSetVocabularySpec` |
| `evidence-profile` | `evidence` is a list of distinct names among `resolved-inputs`, `overlay`, `typed-datums`. `overlay` without an `overlay` key is refused. | `RuleSetRefusalSpec` |
| `overlay-file` | `overlay` names one Turtle file the overlay loader accepts, with no `owl:imports`. | `RuleSetRefusalSpec` |
| `blueprints-by-script` | `blueprints` is a list of `{script, file}`: `script` is 56 lowercase hex digits, distinct across the list; `file` is a CIP-57 blueprint. | `RuleSetRefusalSpec` |
| `rules-listed` | `rules` is a non-empty list; each `file` ends in `.shacl.ttl`, is distinct, and compiles under the supported SHACL subset. A construct outside it is refused by its own name. | `RuleSetRefusalSpec` |
| `examples-both-kinds` | Each rule has `violating` and `satisfying` examples, each a non-empty list of `{transaction, producers}`. | `RuleSetRefusalSpec` |
| `relative-paths` | Every file reference is a relative path with `/` separators, no empty, `.` or `..` segment, no leading `/`, no backslash, naming a regular file inside the package. Anything else is refused as escaping the package. A symbolic link anywhere in the package is refused. | `RuleSetRefusalSpec` |
| `missing-file` | A referenced file that does not exist is refused, naming it. | `RuleSetRefusalSpec` |
| `identity-listing` | The identity is `sha256:` and the hex SHA-256 of the file listing described [below](#identity). Every regular file counts, referenced or not. A path with a newline or a byte outside printable UTF-8 is refused. | `RuleSetIdentitySpec` |
| `identity-stable` | The identity does not depend on file order on disk, timestamps, permissions or listing order, and changes with any byte or any path. | `RuleSetIdentitySpec` |
| `identity-pin` | A loader given an expected identity refuses a package whose identity differs, naming both. | `RuleSetRefusalSpec`, `RuleSetIdentitySpec` |
| `examples-discipline` | For every rule and every example, the library reports whether the rule fires on it; violating examples must fire, satisfying ones must be silent. | `RuleSetExamplesSpec` |
| `refusal-names-file` | Every refusal names a file (or the package root) and a reason; nothing is skipped or partially loaded. | `RuleSetRefusalSpec` |
| `publication` | A package is published as its directory, or an archive that unpacks to it, with its identity; consumers pin the identity. Network fetching is not part of the format. Rules never travel inside a transaction bundle. | `RuleSetIdentitySpec` |
| `wallet-migration` | The wallet's rule set file is expressible as a version 1 package; the table [below](#migrating-the-wallets-rule-set-file) maps each old key. | `RuleSetWalletSpec` |

## Identity

The identity is `sha256:` followed by the lowercase hex SHA-256 of a
**listing**: one line per regular file of the package,

```text
<lowercase hex sha256 of the file's bytes>  <path relative to the root>\n
```

(two spaces), sorted by the **bytes** of the whole path in UTF-8. Sorting is
by whole path, not directory by directory: `notes.txt` comes before
`notes/readme.txt`, because `.` sorts before `/`. Every regular file counts,
referenced by the manifest or not. A path containing a newline or a
character outside printable UTF-8 has no line in a listing, so such a
package is refused.

### Reproducing an identity

Run in the package directory (GNU or BSD `find`, `sort`, `xargs`):

```sh
digest=$(
  find . -type f -print0 | LC_ALL=C sort -z |
    xargs -0 -n1 sh -c 'h=$(sha256sum < "$1" | cut -d" " -f1);
      printf "%s  %s\n" "$h" "${1#./}"' sh |
    sha256sum | cut -d' ' -f1
)
echo "sha256:$digest"
```

No file name is ever handed to `sha256sum`: each file is read through standard
input and the listing line is written from the raw relative path, so a name
that starts with `-`, holds a backslash or a space, or is not ASCII needs no
escaping. The library gives the same value:

```haskell
packageIdentity "my-rules"   -- Right (PackageIdentity …)
```

### Pinning

`loadRuleSetPackage (Just identity) directory` reads the directory once,
computes the identity of what it read, and refuses a different one before
anything else is compiled; the package it returns is made from the bytes
that were hashed. The identity travels with the published package, as text
(`renderPackageIdentity`, `parsePackageIdentity`).

## Loading

```mermaid
flowchart LR
    D[directory] --> T[read once<br/>symbolic links, limits, names]
    T --> P{pin?}
    P -->|differs| X[refusal at the package root]
    P -->|same or none| M[manifest]
    M --> V[vocabulary]
    V --> O[overlay, blueprints]
    O --> R[rules and example transactions]
    R --> K[compiled package]
```

The first problem refuses the whole package. A refusal carries the file
(relative to the package root, or the root itself) and one reason.

| Reason | When | One-line text starts |
|---|---|---|
| malformed manifest | the manifest is not the object above; names the key | `malformed manifest` |
| unknown format version | `format` is not `1` | `unknown format version` |
| unsupported vocabulary | the IRI and version are not a supported pair | `unsupported vocabulary` |
| unsupported construct | a rule uses SHACL outside the supported subset; names it | `unsupported construct` |
| invalid content | a file is not valid for its role: Turtle, blueprint, overlay | `invalid content` |
| missing file | a referenced file, or the manifest, is not there | `missing file` |
| path escaping the package | a manifest path leaves the package, is not relative, or names a directory | `path escaping the package` |
| symbolic link | a symbolic link is in the package, or is the package root | `symbolic link` |
| special file | a named pipe, socket, device or other entry that is neither a regular file nor a directory, wherever it is in the package; never opened | `special file` |
| identity mismatch | the package differs from the pinned identity; names both | `identity mismatch` |
| undecodable example transaction | an example transaction does not decode | `undecodable example transaction` |
| unreadable file | a file or directory cannot be read | `unreadable file` |
| limit exceeded | a file is over the input limit (16 MiB) | `limit exceeded` |
| unrepresentable path | a path has a newline or a non-printable character | `path with a newline` |

`renderPackageRefusal` prints one line: the file, then the reason. A file name,
key or value is written between double quotes, with `"` and `\` escaped by a
backslash and every non-printable character written as `\x{hex}`, so a name
with repeated spaces reads back exactly and nothing can break the line.

## The overlay

The overlay is one Turtle file that names what the signer watches: each
`cardano:Entity` has a label and one or more `cardano:hasIdentifier`
references. A reference names a `cardano:Identifier` node of the same file,
which carries one `cardano:leafType` and one `cardano:bytesHex`. The
reference is either a **blank node** or the node's own IRI,
`urn:cardano:id:<leaf type>:<hex>`: the IRI the transaction graph gives the
same identifier. The two forms give the same overlay, and they can be mixed in
one entity and one file; the order of an entity's identifiers is the order of
its references.

A blank node:

```turtle
@prefix cardano: <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#> .
@prefix rdfs:    <http://www.w3.org/2000/01/rdf-schema#> .
@prefix op:      <https://example.test/operator#> .

op:order-script a cardano:Entity ;
    rdfs:label "order script" ;
    cardano:hasIdentifier _:order_script_id .

_:order_script_id a cardano:Identifier ;
    cardano:leafType "PaymentScript" ;
    cardano:bytesHex "07070707070707070707070707070707070707070707070707070707" .
```

The IRI of the identifier:

```turtle
@prefix cardano: <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#> .
@prefix rdfs:    <http://www.w3.org/2000/01/rdf-schema#> .
@prefix op:      <https://example.test/operator#> .

op:order-script a cardano:Entity ;
    rdfs:label "order script" ;
    cardano:hasIdentifier <urn:cardano:id:PaymentScript:07070707070707070707070707070707070707070707070707070707> .

<urn:cardano:id:PaymentScript:07070707070707070707070707070707070707070707070707070707> a cardano:Identifier ;
    cardano:leafType "PaymentScript" ;
    cardano:bytesHex "07070707070707070707070707070707070707070707070707070707" .
```

Nothing in a reference is dropped silently. A reference that is not sound is
refused with the file, the line and the reference as written:

- an IRI that no subject of the file describes;
- a node that is not typed `cardano:Identifier`, or that lacks exactly one
  `cardano:leafType` or `cardano:bytesHex`;
- an IRI that is not the canonical one of its own literals,
  `urn:cardano:id:` + the `leafType` + `:` + the `bytesHex`: it would match
  nothing in the transaction graph, so the refusal names the IRI and the
  expected one;
- an object that is neither a blank node nor an IRI, such as a string, a
  number or a prefixed name.

Each refusal below is the line `renderPackageRefusal` prints for the overlay
above it.

An IRI that nothing describes:

```turtle refused
@prefix cardano: <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#> .
@prefix rdfs:    <http://www.w3.org/2000/01/rdf-schema#> .
@prefix op:      <https://example.test/operator#> .

op:order-script a cardano:Entity ;
    rdfs:label "order script" ;
    cardano:hasIdentifier <urn:cardano:id:PaymentScript:07070707070707070707070707070707070707070707070707070707> .
```

```text
"overlay/operator.ttl": invalid content: line 5: entity :order-script references unknown identifier <urn:cardano:id:PaymentScript:07070707070707070707070707070707070707070707070707070707>
```

A node that is not typed:

```turtle refused
@prefix cardano: <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#> .
@prefix rdfs:    <http://www.w3.org/2000/01/rdf-schema#> .
@prefix op:      <https://example.test/operator#> .

op:order-script a cardano:Entity ;
    rdfs:label "order script" ;
    cardano:hasIdentifier <urn:cardano:id:PaymentScript:07070707070707070707070707070707070707070707070707070707> .

<urn:cardano:id:PaymentScript:07070707070707070707070707070707070707070707070707070707>
    cardano:leafType "PaymentScript" ;
    cardano:bytesHex "07070707070707070707070707070707070707070707070707070707" .
```

```text
"overlay/operator.ttl": invalid content: line 9: identifier <urn:cardano:id:PaymentScript:07070707070707070707070707070707070707070707070707070707> (referenced by :order-script) is not typed 'cardano:Identifier'
```

An IRI that is not the canonical one of its literals:

```turtle refused
@prefix cardano: <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#> .
@prefix rdfs:    <http://www.w3.org/2000/01/rdf-schema#> .
@prefix op:      <https://example.test/operator#> .

op:order-script a cardano:Entity ;
    rdfs:label "order script" ;
    cardano:hasIdentifier <urn:cardano:id:PaymentScript:08080808080808080808080808080808080808080808080808080808> .

<urn:cardano:id:PaymentScript:08080808080808080808080808080808080808080808080808080808> a cardano:Identifier ;
    cardano:leafType "PaymentScript" ;
    cardano:bytesHex "07070707070707070707070707070707070707070707070707070707" .
```

```text
"overlay/operator.ttl": invalid content: line 9: identifier <urn:cardano:id:PaymentScript:08080808080808080808080808080808080808080808080808080808> is not the canonical IRI of its cardano:leafType and cardano:bytesHex; expected <urn:cardano:id:PaymentScript:07070707070707070707070707070707070707070707070707070707>
```

An object that is not a reference:

```turtle refused
@prefix cardano: <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#> .
@prefix rdfs:    <http://www.w3.org/2000/01/rdf-schema#> .
@prefix op:      <https://example.test/operator#> .

op:order-script a cardano:Entity ;
    rdfs:label "order script" ;
    cardano:hasIdentifier "07070707070707070707070707070707070707070707070707070707" .
```

```text
"overlay/operator.ttl": invalid content: line 5: entity :order-script has a 'cardano:hasIdentifier' object that is neither a blank node nor an IRI reference: "07070707070707070707070707070707070707070707070707070707"
```

## Examples

`checkPackageExamples` answers, for every rule and every example of the
package, whether the rule fires. The graph of an example is the one the
emitter writes for the example transaction, with the package's blueprints
and with the outputs of the example's producers as resolved inputs, joined
with the statements of the package's overlay. Each rule's shapes are checked
**alone**: a rule fires when its own shapes give at least one result. The
examples hold, `examplesHold`, when every violating example makes its rule
fire and every satisfying example leaves it silent. An example the graph
cannot hold is reported with its reason, never skipped.

`validateWithPackage limits package graph` is the other half: it judges a
transaction graph, joined with the statements of the package's overlay,
with the shapes of every rule, under one set of limits. The examples
discipline and the validation share the join, so a rule fires on an example
exactly when the validation reports it.

## Publishing, pinning and checking

A publisher hands a package to the people who sign with it; a signer runs
the rules on a transaction and wants to know that the rules are the ones
the publisher meant. The identity is what travels. The commands are the
ones of [`cq-rdf`](cq-rdf.md#rules), shown here on the
[Amaru Treasury case study package](case-studies/2026-05-amaru-treasury/README.md#the-rule-set-package).

```mermaid
sequenceDiagram
    participant P as publisher
    participant S as signer
    P->>P: cq-rdf rules check rule-set
    Note over P: every example behaves as the manifest says
    P->>P: cq-rdf rules id rule-set
    P-->>S: the package and its identity
    S->>S: cq-rdf shacl --rules rule-set --identity IDENTITY
    Note over S: a different package is refused before any rule runs
```

The publisher checks the package, then prints its identity:

```sh
cq-rdf rules check docs/case-studies/2026-05-amaru-treasury/rule-set
cq-rdf rules id docs/case-studies/2026-05-amaru-treasury/rule-set
```

`rules check` exits `0` when every violating example makes its rule fire and
every satisfying example leaves it silent; it exits `1` and prints a `FAIL`
line for each example that does not, and `2` when the package cannot be used.
`rules id` prints one line, and agrees with the shell recipe in
[Reproducing an identity](#reproducing-an-identity):

```text
sha256:3d4dbdfd8bdfd2e66855596ad14448946c8f728b39cd790b6e3ebb09baf48c6c
```

The signer pins that identity and judges a transaction graph on stdin:

```sh
cq-rdf shacl --rules rule-set \
  --identity sha256:3d4dbdfd8bdfd2e66855596ad14448946c8f728b39cd790b6e3ebb09baf48c6c \
  < package.ttl
```

A package that differs by one byte is refused, exit `2`, with a message that
names the pinned and the found identity, and nothing is judged. The older
`--shapes DIR` option, a directory of shape files with no manifest, no
overlay and no pin, is deprecated and stays for one release.

## Migrating the wallet's rule set file

The wallet's rule set file is a JSON object next to its files. In version 1
it moves to the package manifest; the wallet's own rule, overlay and
blueprint keep their bytes.

| old key | version 1 |
|---|---|
| `version` | `format`, still the number `1`; the new `version` is the version of the package itself |
| `shapes` | `rules`: a list of rule files, each with its examples, in place of a directory scanned for `*.shacl.ttl` |
| `overlay` | `overlay`: unchanged, a path relative to the package root |
| `blueprints` | `blueprints`: unchanged, `{script, file}` entries |
| `evidence` | `evidence`: unchanged names, with `resolved-inputs` added for rules over spent outputs |

New in version 1: `name`, `vocabulary` and the examples of every rule. The
old file, read as a version 1 manifest, is refused as a malformed manifest
naming a key that version 1 does not have (`shapes`).

## Limits

- Each file is read whole and may be at most 16 MiB; a larger file is refused as
  a limit exceeded.
- The directory is read by `Cardano.Tx.Package.Tree` in `tx-rdf-rules`, which
  knows nothing of rule sets; `tx-rdf-core` compiles what it returns
  (`compileRuleSetPackage`) and depends on no filesystem package. The reader
  assumes a POSIX filesystem. Every entry of the package directory is
  classified by its file status without following links and without opening it:
  a regular file is read, a directory is walked, and a symbolic link is
  refused, the package root included. Named pipes, sockets, devices and any other special file are refused
  as well, wherever they are in the package, referenced or not, and are never
  opened.

## Out of scope

Fetching a package over a network, signing, extending the SHACL subset and
reading an archive in the loader (the loader reads a directory).
