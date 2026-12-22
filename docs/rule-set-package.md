# Rule set package

A signer is about to sign a transaction and wants it judged by the rules an
application published, and by nothing else. The application publishes a **rule
set package**: a directory with the rules, the overlay naming what the signer
watches, the blueprints that type datums, and for every rule the transactions on
which it must fire and those on which it must stay silent. The package has an
**identity**, a digest of its content, so the signer can pin exactly the rules
that were reviewed. Loading a package gives either the compiled rules or one
**refusal** that names a file and a reason. Nothing is partly loaded.

This page specifies **format 1** of the package. Anyone can write a reader from
it and check that reader against the [conformance suite](#the-conformance-suite).

## Who uses it

| You are | You do | You get |
|---|---|---|
| a publisher | lay the directory out, run the examples check, publish the directory (or an archive of it) with its identity | rules a consumer can pin |
| a consumer | load the directory with the identity you pin | a compiled package, or one refusal naming the file and the reason |
| the author of another reader | run the conformance suite | the cases on which you disagree with the loader of this repository |
| someone checking an identity | follow [Reproducing an identity](#reproducing-an-identity) | the same identity, with standard tools only |

## What binds a reader

The format is what the sections from [Layout](#layout) to
[Compatibility](#compatibility) say: what a package holds, which packages are
refused, with which reason and naming which file, and what the identity is. It
binds every reader of format 1.

These do not bind: the wording of a refusal after its reason; the names of the
Haskell functions; the [requirements table](#requirements), which maps the rules
to the tests of this repository; and the sections on the command line, on the
wallet's old file and on scope.

When a package has several defects, which one is reported is **not** part of the
format, with two exceptions:

- a package is first read as files: a symbolic link, a special file, an
  unreadable or oversized file and a name that cannot be listed are refused
  then, before there is an identity to compare. A package whose identity is not
  the pinned one is then refused as an identity mismatch, before its content is
  judged;
- in the manifest, a repeated key is reported first, then a `format` that is not
  `1`, before any unknown or missing key.

The loader of this repository is `Cardano.Tx.RuleSet` in the `tx-rdf-core`
library: `loadRuleSetPackage` reads a directory and compiles it.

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

Only the manifest has a fixed name. Every other path is chosen by the manifest
and is relative to the package root. The directory may hold other regular files:
they count in the identity and are otherwise ignored.

The root must be a directory. A root that is a symbolic link is refused as one;
a root that is absent, or is anything else that is not a directory, a named pipe
or another special file included, is a missing file at the root. Below the root
only regular files and directories are allowed: a symbolic link is refused, and
so is a named pipe, socket, device or any other special file, referenced or not;
it is never opened.

## The manifest

`rule-set.json` is one JSON object in UTF-8, with no byte order mark and nothing
after it but JSON white space. The smallest package:

```json
--8<-- "test/fixtures/rule-set-packages/packages/minimal/rule-set.json"
```

| key | required | value |
|---|---|---|
| `format` | yes | the number `1`, however it is written: `1.0` and `1e0` are that number |
| `name` | yes | a non-empty string of the ASCII lowercase letters, digits and `-` |
| `version` | yes | a non-empty string: the version of the package |
| `vocabulary` | yes | an object with exactly `iri` and `version`, both strings |
| `evidence` | yes | a list, possibly empty, of distinct [evidence names](#evidence) |
| `rules` | yes | a non-empty list of rule entries |
| `overlay` | no | the path of one [overlay](#the-overlay) file |
| `blueprints` | no | a list, possibly empty, of blueprint entries |

The objects inside it:

| object | keys |
|---|---|
| rule entry | exactly `file` and `examples`. `file` is a path ending in `.shacl.ttl`, listed once |
| `examples` | exactly `violating` and `satisfying`, each a non-empty list of examples |
| example | `transaction`, a path; optionally `producers`, a list of paths, possibly empty |
| blueprint entry | exactly `script`, 56 lowercase hex digits, listed once, and `file`, a path |

A key that is not listed here is refused, and so are a key written twice in one
object, a missing required key and a value of another form, `null` included: an
optional key is left out, never set to `null`. All of these are a malformed
manifest, with two exceptions that have their own reason: a `format` that is not
the number `1`, and a path that is a string of the wrong form.

A **path** is a non-empty string with `/` separators, with no empty, `.` or `..`
segment (so no leading or trailing `/`), no backslash, and no character of the
categories listed under [Names](#names). It names a regular file of the package.
A path of another form, or one that names a directory, is refused as a path
escaping the package, naming `rule-set.json`; so is a `rule-set.json` that is
itself a directory. A path that names nothing is a missing file, naming the path.

The **vocabulary** must be a supported pair. There is one: the ontology
`https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano/transactions`
at version `0.1.0-phaseA`.

## Evidence

The evidence names say what a consumer has to supply for the rules to be judged
as their author meant.

| name | the rules rely on |
|---|---|
| `resolved-inputs` | the outputs that the transaction's inputs and reference inputs name |
| `overlay` | the statements of the signer's overlay |
| `typed-datums` | datums typed by their blueprint |

A reader reports the names to its consumer. It does not check that the rules use
what the names declare, with one exception: `overlay` without an `overlay` key
is a malformed manifest.

## Names

A file name is its **UTF-8 bytes**, whatever the reader's locale. A file or
directory of the package whose name is not UTF-8, or holds a character of a
general category below, is refused as an unrepresentable path, an empty
directory included. A manifest path holding one is refused as escaping the
package, with one exception: a lone surrogate, written as a `\u` escape, is not
text, and the manifest is then malformed.

| category | characters |
|---|---|
| `Cc` | control |
| `Cf` | format |
| `Cs` | surrogate |
| `Co` | private use |
| `Cn` | not assigned |
| `Zl` | line separator |
| `Zp` | paragraph separator |

The categories are those of the reader's Unicode version, Unicode 16.0 or later.
A character that version does not assign is `Cn`, so an older reader refuses it
rather than guessing. What Unicode 16.0 accepts stays accepted.

## Identity

The identity is `sha256:` followed by the lowercase hex SHA-256 of a
**listing**: one line per regular file of the package,

```text
<lowercase hex sha256 of the file's bytes>  <path relative to the root>\n
```

(two spaces), sorted by the **bytes** of the whole path in UTF-8. Sorting is by
whole path, not directory by directory: `notes.txt` comes before
`notes/readme.txt`, because `.` sorts before `/`. Every regular file counts,
named by the manifest or not; directories have no line. A package with a name
that [cannot be listed](#names) has no identity.

The identity does not depend on the order of files on disk, on timestamps or on
permissions. It changes with any byte of a file and with the path of a file; an
empty directory changes nothing.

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
input and the listing line is written from the raw relative path, so a name that
starts with `-`, holds a backslash or a space, or is not ASCII needs no
escaping. The library gives the same value:

```haskell
packageIdentity "my-rules"   -- Right (PackageIdentity …)
```

### Pinning

A consumer may give the identity it expects. The reader reads the directory
once, computes the identity of what it read, and refuses a different one before
anything is compiled; what it returns is made from the bytes that were hashed.
The identity is written as `sha256:` and 64 lowercase hex digits. A published
package is its directory, or an archive that unpacks to it, together with that
text. Fetching it over a network is not part of the format, and rules never
travel inside a transaction bundle.

## Loading

```mermaid
flowchart TD
    D[directory] -->|read once| T[files: links, special files, names, sizes]
    T --> P{identity pinned and different?}
    P -->|yes| X[refusal: identity mismatch]
    P -->|no| M[manifest]
    M -->|keys and paths| V[vocabulary]
    V -->|supported| O[overlay and blueprints]
    O --> R[rules and example transactions]
    R --> K[compiled package]
```

Each step either passes or refuses the whole package. Loading decodes every
example transaction but does not run the rules on it; that is the
[examples check](#examples).

## Refusals

A refusal is one reason and one file, relative to the package root, or the root
itself. The last column names the cases of the [conformance
suite](#the-conformance-suite) that end in that reason.

| Reason | When | File named | Cases |
|---|---|---|---|
| malformed manifest | the manifest is not the object described above | `rule-set.json` | `manifest-not-json`, `manifest-not-an-object`, `manifest-unknown-key`, `manifest-repeated-key`, `manifest-missing-key`, `manifest-bad-name`, `manifest-empty-version`, `evidence-unknown-name`, `evidence-repeated-name`, `overlay-evidence-without-overlay`, `blueprint-script-not-56-hex-digits`, `one-script-two-blueprints`, `no-rules`, `rule-file-without-shacl-suffix`, `rule-listed-twice`, `empty-example-list`, `manifest-lone-surrogate` |
| unknown format version | `format` is not the number `1` | `rule-set.json` | `unknown-format-version`, `unknown-format-and-unknown-key-gives-unknown-format-version` |
| unsupported vocabulary | the IRI and version are not a supported pair | `rule-set.json` | `unsupported-vocabulary-version` |
| unsupported construct | a rule file uses something outside the subset; the construct is named | the rule file | `rule-sh-property`, `rule-sh-target-node`, `rule-owl-imports`, `rule-optional`, `rule-union`, `rule-property-path`, `rule-function-call`, `rule-and`, `rule-filter-exists`, `rule-count`, `rule-correlated-not-exists-subquery`, `rule-total-joined-with-pattern` |
| invalid content | a rule file, overlay or blueprint is not valid for its role | that file | `rule-not-turtle`, `rule-shape-without-target`, `overlay-not-turtle`, `overlay-owl-imports`, `overlay-reference-to-nothing`, `overlay-identifier-not-typed`, `overlay-identifier-iri-not-canonical`, `overlay-reference-not-a-node`, `overlay-unknown-leaf-type`, `overlay-referenced-bytes-wrong-form`, `overlay-unreferenced-bytes-wrong-form`, `overlay-blank-node-property-list`, `overlay-entity-without-label`, `blueprint-not-cip57`, `rule-property-shape-typed`, `rule-namespace-iri` |
| missing file | a path of the manifest, the manifest itself or the root is not there | the missing path, or the root | `no-manifest`, `listed-rule-absent`, `root-is-a-file`, `root-that-does-not-exist`, `root-is-a-named-pipe` |
| path escaping the package | a manifest path is not a path as defined above, or names a directory | `rule-set.json` | `path-with-parent-segment`, `absolute-path`, `path-names-a-directory`, `path-with-unprintable-character`, `manifest-is-a-directory` |
| symbolic link | a symbolic link is in the package, or is its root | the link, or the root | `link-in-package`, `root-is-a-link`, `root-is-a-link-named-with-a-slash` |
| special file | an entry is neither a regular file nor a directory | that entry | `named-pipe-in-the-package` |
| identity mismatch | the package is not the pinned one | the root | `pin-of-another-package`, `wrong-pin-and-unsupported-construct-gives-identity-mismatch` |
| undecodable example transaction | an example or producer file is not a Conway transaction | that file | `example-not-a-transaction`, `producer-not-a-transaction` |
| unreadable file | a file or directory cannot be read | that file | `file-without-read-permission` |
| limit exceeded | a file is over the input size, or a rule file is nested too deeply | that file | `rule-nested-past-depth`, `file-over-16-mib` |
| unrepresentable path | a name cannot be listed | that name | `file-name-with-tab`, `file-name-not-utf-8` |

The loader of this repository prints a refusal on one line, file first
(`renderPackageRefusal`). A name or a key is written between double quotes, with
`"` and `\` escaped by a backslash and every non-printable character written as
`\x{hex}`; a refused `format` is written as the JSON value it was.

## Rules

Each rule file is Turtle holding SHACL shapes whose constraints are SPARQL
queries. This section says what a reader reads in a rule and what it refuses.

### The shape file

The file is read with `@prefix`, `PREFIX`, `@base`, IRIs and prefixed names,
`a`, `;`, `,`, blank node labels and property lists, the four string forms with
language tags and datatypes, and the integer, decimal and boolean shorthand.
Collections, the double shorthand and `BASE` are unsupported constructs.

A file must hold at least one statement and at least one shape, and **every**
statement must belong to one of these nodes:

| node | what it is | predicates it may carry |
|---|---|---|
| shape | the subject of a target or of `sh:sparql`, or typed `sh:NodeShape` | `sh:targetSubjectsOf`, `sh:targetClass`, `sh:sparql`, `sh:severity`, `rdf:type sh:NodeShape` |
| constraint | the object of `sh:sparql` | `sh:select`, `sh:message`, `sh:prefixes`, `sh:severity`, `rdf:type sh:SPARQLConstraint` |
| prefix set | the object of `sh:prefixes`, or the subject of `sh:declare` | `sh:declare`, `rdf:type owl:Ontology` |
| declaration | the object of `sh:declare` | `sh:prefix`, `sh:namespace`, `rdf:type sh:PrefixDeclaration` |

Each of them may also carry `rdfs:label` and `rdfs:comment`. A statement that
belongs to none of them is refused: as an unsupported construct when its
predicate is in the SHACL namespace or is `owl:imports`, and as invalid content
otherwise. So `sh:property`, `sh:targetNode` and `sh:targetObjectsOf` are
unsupported constructs, while a node typed `sh:PropertyShape` is invalid content.

A shape has at least one target, each an IRI, and at least one constraint. A
constraint has exactly one `sh:select` and exactly one `sh:message`, both plain
strings. A severity is `sh:Violation`, `sh:Warning` or `sh:Info`; a severity on
a constraint is accepted only when it equals its shape's (`sh:Violation` when
the shape writes none).

A declaration has one `sh:prefix`, a plain string that is a prefix name, and one
`sh:namespace`, a plain string or an `xsd:anyURI` literal whose text is an
absolute IRI; an IRI written as `<...>` is not one. The declarations that one
query sees agree: one prefix, one namespace.

A query sees the declarations of its `sh:prefixes` and its own `PREFIX` lines,
which win. It does **not** see the prefixes of the Turtle document.

### The query

A query is `SELECT` or `SELECT DISTINCT` with `$this` (or `?this`) projected.
Its pattern is made of:

- triple patterns, with `a`, `;` and `,`;
- subqueries, `{ SELECT ... }` as an element of a group, or `SELECT ...` as the
  whole of a group;
- `FILTER` with one of `=`, `!=`, `<`, `<=`, `>`, `>=`, and comparisons joined
  by `||`;
- `FILTER NOT EXISTS`.

An expression is made of variables, terms, `+`, `-`, `*` and brackets, read with
the productions of SPARQL 1.1 section 19.8. A `SELECT` may total with
`(SUM(expression) AS ?total)` and group with `GROUP BY ?a ?b`, variables only:
every projected variable that is not a total is grouped, and `?total` is not
already in scope.

A subquery must project `$this`, the only variable bound when it is evaluated,
and joins its group on the variables it projects. Two uses are refused because
evaluating the subquery alone would differ from SPARQL: under `FILTER NOT
EXISTS`, projecting a variable other than `$this` that the query mentions
outside that group; and a total that also stands in a triple pattern of an
enclosing group.

These are refused as unsupported constructs: a nested group that is not a
subquery, `OPTIONAL`, `UNION`, `MINUS`, `GRAPH`, `SERVICE`, `BIND`, `VALUES`,
`FROM`, property paths, blank nodes, function calls, `FILTER EXISTS`, `&&`, `!`,
`IN`, `NOT IN`, division, unary `+` and `-` before anything but a number, a
comparison used as an operand, a filter without a comparison, a projected
expression other than a total, `ASK`, `CONSTRUCT`, `DESCRIBE`, `BASE`,
`REDUCED`, `SELECT *`, `COUNT`, `AVG`, `MIN`, `MAX`, `SAMPLE`, `GROUP_CONCAT`,
`SUM(DISTINCT ...)`, `HAVING`, `GROUP BY` over an expression, `ORDER BY`,
`LIMIT` and `OFFSET`, projecting `?message` or `?path`, and the variables
`$shapesGraph` and `$currentShape`. A query that is not well formed, does not
project `$this` or uses an undeclared prefix is invalid content.

### What a rule means

A rule means what SHACL and SPARQL 1.1 say, and the engine of this repository is
compared with Apache Jena SHACL. It answers fewer comparisons than they do, and
refuses a validation rather than answer false where that could hide a violation.

`=` and `!=`:

- integers, of any integer datatype, and booleans are compared by value;
- two identical terms are equal, floating point literals excepted, which are
  refused;
- a literal of a value space that is not implemented (decimals, floating point,
  dates, times, durations and the Gregorian date parts), compared with a
  different literal, is refused;
- two different literals of which one has an unknown datatype or is ill-formed
  are a filter error;
- any other two different terms, strings and IRIs included, are unequal.

`<`, `<=`, `>` and `>=` answer for two integers. Otherwise, a term compared with
itself is refused; two literals are a filter error when one has an unknown
datatype or is ill-formed, or when one is an integer and the other a string or a
boolean, and are refused in the other cases; two terms that are not both
literals are a filter error.

A filter error makes the filter false, for `!=` as for `=`, and so does a
variable that is not bound. Under `||`, an error counts as false unless the other
side is true, and a refusal stands unless the other side is true. An integer or
boolean literal written with white space around it counts as not implemented.

How targets, term identity, arithmetic, totals and messages are treated is
written out in
https://github.com/lambdasistemi/cardano-ledger-rdf/blob/main/tx-rdf-rules/README.md.

## The overlay

The overlay is one Turtle file that names what the signer watches: each
`cardano:Entity` has a label and one or more `cardano:hasIdentifier`
references. A reference names a `cardano:Identifier` node of the same file,
which carries one `cardano:leafType` and one `cardano:bytesHex`. The reference
is either a **blank node** or the node's own IRI,
`urn:cardano:id:<leaf type>:<hex>`: the IRI the transaction graph gives the same
identifier. The two forms give the same overlay, and they can be mixed in one
entity and one file. The order of an entity's references means nothing; the same
references in any order give the same overlay.

The overlay takes a narrower Turtle than a rule file: `@prefix` and `@base`,
IRIs and prefixed names, `a`, `;`, `,`, blank node labels, comments,
double-quoted strings with the escapes `\"` and `\\` only, integers without a
`+`, language tags and datatypes. Blank node property lists, collections,
triple-quoted and single-quoted strings, booleans, decimals, `PREFIX`, `BASE`, a
`;` not followed by a predicate and a byte order mark are invalid content. So is
`owl:imports`: an overlay imports nothing.

An entity's subject is a prefixed name with a non-empty local part. It has
exactly one `rdfs:label`, a plain string, and at least one reference. A node that
a reference names has `rdf:type cardano:Identifier`, and its leaf type is one of
the [table below](#leaf-types). Every node typed `cardano:Identifier`, referenced
or not, has one `cardano:leafType` and one `cardano:bytesHex`, each a plain
string, the bytes in the form of the leaf type. An entity writes its label once,
and a node that a reference names writes its leaf type and its bytes once each:
the same statement written twice is refused. Statements the format gives no
meaning are part of the overlay and join the transaction graph.

A known limit of the loader of this repository: it loads two overlays that this
page refuses. A predicate written as a relative IRI that `@base` completes to
`owl:imports` is not refused: the import is not followed, and its statement stays
in the overlay and joins the graph. On an identifier node that no entity
references, a leaf type or bytes with a language tag or a datatype is accepted,
and so is a second object for either that is an IRI or a blank node; a second
literal is refused. It is tracked in
https://github.com/lambdasistemi/cardano-ledger-rdf/issues/167.

Leaf type names that are not in the table are **reserved**: a publisher must not
use them. A reader refuses one on a referenced node. The loader also loads one
on an identifier node that no entity references, when the bytes are 64 lowercase
hex digits (56 for `ScriptHash`); see [Compatibility](#compatibility).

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

A reference that is not sound is refused, never dropped:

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
above it. The words after the reason are the loader's own: they bind no reader,
and not every one of them names a line.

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

## Leaf types

| leaf type | `cardano:bytesHex` |
|---|---|
| `PaymentKey` | 56 lowercase hex digits |
| `PaymentScript` | 56 lowercase hex digits |
| `StakeKey` | 56 lowercase hex digits |
| `StakeScript` | 56 lowercase hex digits |
| `Policy` | 56 lowercase hex digits |
| `PoolId` | 56 lowercase hex digits |
| `DRepKey` | 56 lowercase hex digits |
| `DRepScript` | 56 lowercase hex digits |
| `CommitteeColdKey` | 56 lowercase hex digits |
| `CommitteeColdScript` | 56 lowercase hex digits |
| `CommitteeHotKey` | 56 lowercase hex digits |
| `CommitteeHotScript` | 56 lowercase hex digits |
| `AssetClass` | the policy then the asset name: an even number, 56 to 120, of lowercase hex digits |
| `TxId` | 64 lowercase hex digits |
| `AnchorDataHash` | 64 lowercase hex digits |
| `VrfKeyHash` | 64 lowercase hex digits |
| `PoolMetadataHash` | 64 lowercase hex digits |
| `GovActionId` | the transaction id in 64 lowercase hex digits, `:`, and the index in decimal, 0 to 65535, with no leading zero |

## Examples

An example transaction file, and a producer file, is a Conway transaction as raw
CBOR, as CBOR in hex, or as a text envelope (a JSON object whose `cborHex` holds
the hex). A file that does not decode is an undecodable example transaction.
`producers` are the transactions whose outputs the example's inputs and
reference inputs name, so that rules can judge the value, the address and the
datum of those outputs.

The **examples check** answers, for every rule and every example, whether the
rule fires (`checkPackageExamples`). The graph of an example is the one the
emitter writes for the transaction, with the package's blueprints and with the
outputs of the producers as resolved inputs, joined with the statements of the
package's overlay. Each rule's shapes are checked alone: a rule fires when its
own shapes give at least one result. The examples hold when every violating
example makes its rule fire and every satisfying example leaves it silent. An
example that cannot be evaluated is reported with its reason, never skipped.

`validateWithPackage` judges a transaction graph, joined with the same overlay
statements, with the shapes of every rule. On the same graph the two differ in
their [limits](#limits): in the examples check each rule has the result count and
the evaluation steps to itself, while a validation of the whole package shares
one count of each among its rules. A validation can therefore be refused at a
limit that no example reaches.

## Blueprints

A blueprint is a CIP-57 JSON object. It types the datums and redeemers of one
script, and these are the members a reader reads:

| where | members read |
|---|---|
| the blueprint | `preamble`, `validators`, `definitions` |
| `preamble`, itself required | `title` and `plutusVersion`, both required |
| a validator | `title`, `datum`, `redeemer` |
| `datum`, `redeemer` | `title`, `schema`, which is required |
| a schema | `title`, `schema`, `$ref`, `anyOf`, `dataType`, `index`, `fields`, `items`, `keys`, `values` |

Any other member **outside a schema**, such as `compiledCode`, `hash` or
`parameters`, is not read and has no effect in any 1.x reader.

The required members are `preamble` with its `title` and `plutusVersion`, the
`schema` of a `datum` or `redeemer`, the `index` of a `constructor` and the
`keys` and `values` of a `map`. Each other member in the table is optional and
may also be written `null`, which counts as leaving it out. A required member
may not be `null`.

A datum is typed by the first `datum` among the validators, a redeemer by the
first `redeemer`. Inside a schema:

- A schema takes its type from the first of these members that it has and that is
  not `null`: `schema`, `$ref`, `anyOf`, `dataType`. The later ones then have no
  effect.
- `schema` holds a schema, whose type the outer one takes; the outer `title`
  still names it.
- `$ref` is `#/definitions/` followed by the name of a definition, in which `~1`
  stands for `/` and `~0` for `~`. A schema with a `$ref` and no `title` takes
  the title of the definition.
- `anyOf` is a list of schemas.
- `dataType` is `integer`, `bytes`, `constructor`, `list` or `map`. A
  `constructor` has an `index` and may have `fields`; a `list` may have `items`,
  one schema or a list of them; a `map` has `keys` and `values`.
- `title` names things in the graph. A field of the outermost constructor is
  named by its `title`, or `field<N>` without one, counted from 0. The
  outermost constructor is named by the `title` of the schema of the `datum` or
  `redeemer`, else by the validator's `title`, else `_0`; a constructor nested
  inside a field is `_0`.
- A schema with none of those four is valid untyped data.
- `description` and `$comment` have no effect.
- A schema keyword that would constrain the datum and is not listed here, such
  as `oneOf` or `minimum`, is refused, and so is a `$ref` that resolves to
  nothing.

A blueprint that breaks one of these is invalid content.

A known limit of the loader of this repository: it does not yet refuse a schema
keyword it does not read, nor a `$ref` to a definition that is missing. It is
tracked in https://github.com/lambdasistemi/cardano-ledger-rdf/issues/166.
Until then an unread keyword is not enforced: with a `schema`, `$ref`, `anyOf`
or `dataType` beside it the datum is still typed, and with none of them it is
untyped. Where the schema of the datum or redeemer in use refers to a missing
definition, the graph carries the raw bytes and a `cardano:decodeError`, and no
typed fields.

**A rule cannot read by name a field of a datum that was not typed.** A rule
that looks for a value there stays silent, and one that looks for its absence,
with `FILTER NOT EXISTS`, can fire. A publisher must not rely on a keyword
outside this list; the examples check reports a rule that does not do on an
example what the manifest says it does.

## Limits

| limit | value |
|---|---|
| input size | 16777216 |
| nesting depth | 64 |
| result count | 10000 |
| evaluation steps | 10000000 |

A limit that is passed is a refusal, "limit exceeded" followed by its name;
nothing is truncated.

- **input size** is in bytes, for each file of the package, named by the
  manifest or not.
- **nesting depth** counts blank node property lists in a Turtle file, and
  groups in a query, subqueries and `NOT EXISTS` included, the `WHERE` group
  counting as one. Brackets in expressions are not counted.
- **result count** and **evaluation steps** bound a validation: they apply when
  the rules run, not when a package is loaded.

## Compatibility

Format 1 is closed: a reader refuses a manifest key, evidence name, SHACL or
SPARQL construct, blueprint schema keyword, `dataType` value, vocabulary or
format number that it does not know. A package that uses something newer is
refused by an older reader, never read in part. That is why every statement of a
rule file has to belong to a shape. The loader of this repository has known
limits for [blueprint schema keywords](#blueprints) and for
[the overlay](#the-overlay).

**Always, within format 1**, a package that this page allows and a 1.x reader
loads is loaded by every later 1.x reader, with the same identity, and its rules
fire on the same graphs. There is one exception: the reserved leaf type names. A
later minor version may give such a name a meaning, and then refuse a package
that uses it on an identifier node no entity references. A package that this
page refuses, and a reader loads only through a known limit, has no promise.

**The promise is about graphs.** Which graph a transaction gives is the matter of
the vocabulary and is not part of format 1: a later reader may add statements to
it under the same vocabulary version. So the same pinned package can give another
verdict on the same transaction after a reader upgrade. A publisher should write
no rule on the absence of a statement that the vocabulary does not promise. A
consumer should run the examples check again after upgrading a reader.

**A minor version may add, with no new number**: a SHACL construct or more
Turtle or SPARQL syntax, with its standard meaning; a blueprint schema keyword or
`dataType` value it starts to read; a supported vocabulary version; an overlay
leaf type; names with characters that a later Unicode version assigns; a higher
limit. An older reader refuses a package that uses such an addition, apart from
the known limits above and a reserved leaf type name on a node that no entity
references. The package's documentation says which reader version it needs.

**A new number is needed for**: a new, removed or renamed manifest key, a new
evidence name, a meaning for a blueprint member outside a schema that is not
read, a change to the identity algorithm or the path rules, a change to the
meaning of anything already accepted, and refusing, or lowering a limit on,
what version 1.0 of a reader accepts, the exception above aside.

**Not a change of format**: making the loader refuse what this page already
refuses, or load what it already accepts; the words of a refusal after its
reason.

A change that none of these lists names needs a new format number.

## The conformance suite

The suite is data, in
https://github.com/lambdasistemi/cardano-ledger-rdf/tree/main/test/fixtures/rule-set-packages :
`packages/` holds packages that load, `invalid/` packages that are refused, and
`conformance.json` is the index.

| index entry | what a reader does | it agrees when |
|---|---|---|
| a case with `loads` | loads `package` | the package loads and its identity is `loads.identity` |
| a case with `refused` | loads `package` | the reason is `refused.reason` (the first column of [Refusals](#refusals)) and the file is `refused.file`, `null` meaning the root |
| a case with `pin` | loads `package` expecting that identity | as above |
| a `built` entry | builds the package as `build` says, then loads it | the reason and file are `reason` and `file` |

A committed directory cannot hold these cases, so whoever runs the suite builds
them:

- `file-name-not-utf-8`: copy packages/minimal and add an empty file whose name is the bytes of caf, then the byte E9, then .txt, which is not UTF-8; this index writes that byte of its name as `\x{dce9}`
- `named-pipe-in-the-package`: copy packages/minimal and make a named pipe called pipe at its root
- `file-without-read-permission`: copy packages/minimal and remove every permission from rules/payment-minimum.shacl.ttl, then load it as a user that permissions apply to
- `file-over-16-mib`: copy packages/minimal and add a file called unreferenced.bin, which nothing in the package names, of 16777217 bytes of #
- `root-that-does-not-exist`: name a directory that does not exist as the package root
- `root-is-a-named-pipe`: make a named pipe and name it as the package root

The case of the unreadable file needs a user that file permissions apply to. The
suite holds symbolic links and a file name with a tab, so it must be checked out
where both can exist. The words after a reason are not compared.

The tests of this repository run every case with the loader, and fail when a
package has no case, a case has no package or a refusal reason has no case.

## Requirements

*Informative.* Each rule of the format and the test module that checks it in
this repository.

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
| `relative-paths` | Every file reference is a relative path with `/` separators, no empty, `.` or `..` segment, no leading `/`, no backslash, naming a regular file inside the package. A path of another form, or one that names a directory, is refused as escaping the package. A symbolic link anywhere in the package is refused. | `RuleSetRefusalSpec` |
| `missing-file` | A referenced file that does not exist is refused, naming it. | `RuleSetRefusalSpec` |
| `identity-listing` | The identity is `sha256:` and the hex SHA-256 of the file listing described [above](#identity). Every regular file counts, referenced or not. A name that cannot be listed is refused. | `RuleSetIdentitySpec` |
| `identity-stable` | The identity does not depend on file order on disk, timestamps, permissions or listing order, and changes with any byte or any path of a file. | `RuleSetIdentitySpec` |
| `identity-pin` | A loader given an expected identity refuses a package whose identity differs, naming both. | `RuleSetRefusalSpec`, `RuleSetIdentitySpec` |
| `examples-discipline` | For every rule and every example, the library reports whether the rule fires on it; violating examples must fire, satisfying ones must be silent. | `RuleSetExamplesSpec` |
| `refusal-names-file` | Every refusal names a file (or the package root) and a reason; nothing is skipped or partially loaded. | `RuleSetRefusalSpec` |
| `publication` | A package is published as its directory, or an archive that unpacks to it, with its identity; consumers pin the identity. Network fetching is not part of the format. Rules never travel inside a transaction bundle. | `RuleSetIdentitySpec` |
| `wallet-migration` | The wallet's rule set file is expressible as a version 1 package; the table [below](#migrating-the-wallets-rule-set-file) maps each old key. | `RuleSetWalletSpec` |

## Publishing, pinning and checking

*Informative.*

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

*Informative.*

The wallet's rule set file is a JSON object next to its files. In version 1
it moves to the package manifest; the wallet's own rule, overlay and
blueprint keep their bytes.

| old key | version 1 |
|---|---|
| `version` | `format`, still the number `1`; the new `version` is the version of the package itself |
| `shapes` | `rules`: a list of rule files, each with its examples, in place of a directory scanned for `*.shacl.ttl` |
| `overlay` | `overlay`: unchanged, a path relative to the package root |
| `blueprints` | `blueprints`: unchanged, `{script, file}` entries |
| `evidence` | `evidence`: unchanged names, with `resolved-inputs` added for rules over the outputs that inputs and reference inputs name |

New in version 1: `name`, `vocabulary` and the examples of every rule. The
old file, read as a version 1 manifest, is refused as a malformed manifest
naming a key that version 1 does not have (`shapes`).

## Out of scope

Fetching a package over a network, signing, extending the SHACL subset and
reading an archive in the loader (the loader reads a directory).
