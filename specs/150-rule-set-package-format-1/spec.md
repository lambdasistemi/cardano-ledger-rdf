# Spec — 150 rule set package format 1, frozen

Issue: https://github.com/lambdasistemi/cardano-ledger-rdf/issues/150. Class: a
conformance claim over existing behaviour. The loader does not change.

## Story

An application publisher, or someone writing another reader, opens
`docs/rule-set-package.md` and finds the whole of format 1: every manifest key, the
identity, the SHACL subset, the overlay, the evidence names and every refusal. They run
a published suite of packages against their reader and learn whether it agrees with
the loader of this repository.

## Requirements

- **suite-runs-in-full** — an index lists every conformance case as data; the unit suite
  loads every case with `loadRuleSetPackage` and compares the outcome with the index. A
  package directory that no case names, and a case whose package is absent, both fail.
- **every-refusal-has-a-case** — the set of refusal reasons is read from the type
  `RefusalReason`. A constructor that no executed case yields, and no built case yields,
  fails the suite.
- **built-cases-are-named** — a refusal that a committed directory cannot hold is built by
  the test; the index and the page both name it and say how to build it.
- **identities-are-frozen** — the index records the identity of every valid package. The
  identity of every package that exists at the base commit stays what it is there.
- **controls-can-fail** — the suite proves on its own data that dropping the only case of a
  reason, flipping an expected outcome, changing a recorded identity and adding an
  unlisted package are each reported.
- **page-is-normative** — the page states every manifest key with its form, the identity
  algorithm over every file, the supported SHACL-SPARQL subset, the overlay restrictions,
  the evidence names with their meaning, and each refusal with the file it names. Every
  refusal row names its case, and tests tie the rows to the refusal type and to the index.
- **page-agrees-with-the-loader** — no sentence of the page contradicts the loader, apart
  from the limits the page names (below).
- **names-another-reader-can-check** — a file name is its UTF-8 bytes, whatever the reader's
  locale; the page links the known limit of the loader outside a UTF-8 locale
  (https://github.com/lambdasistemi/cardano-ledger-rdf/issues/165). A name or a manifest
  path is refused when it holds a character of general category Cc, Cf, Cs, Co, Cn, Zl or
  Zp. The categories are those of the reader's Unicode version, 16.0 or later; a character
  that version does not assign is Cn, so an older reader refuses it. What 16.0 accepts
  stays accepted. A test compares this list with the loader's answer for every character,
  and the version on the page with the compiler's.
- **compatibility-rule** — the page says what a minor version may add under format 1 and
  what needs a new format number, and says why an older reader refuses rather than
  misreads what is new.

## Compatibility rule (proposed; the operator confirms it at merge)

Format 1 is closed: a reader refuses a manifest key, evidence name, construct, blueprint
schema keyword, `dataType` value, vocabulary or format number that it does not know. A
package that uses something newer is refused by an older reader, never read in part.

- **Always, within format 1**: a package that the page allows and a 1.x reader loads is
  loaded by every later 1.x reader, with the same identity, and its rules fire on the same
  graphs.
- **One exception, the reserved leaf type names**: a name outside the table is reserved. A
  later minor version may give it a meaning, and then refuse a package that uses it on an
  identifier node no entity references, which the loader accepts today.
- **The promise is about graphs**: which graph a transaction gives belongs to the
  vocabulary. The same pinned package can give another verdict on the same transaction
  after a reader upgrade, and the page says so.
- **A minor version may add, with no new number**: a SHACL construct or more Turtle or
  SPARQL syntax, with its standard meaning; a blueprint schema keyword or `dataType` value
  it starts to read; a supported vocabulary version; an overlay leaf type; names with
  characters that a later Unicode version assigns; a higher limit.
- **A new number is needed for**: a new, removed or renamed manifest key, a new evidence
  name, a meaning for a blueprint member outside a schema that is not read, a change to the
  identity algorithm or the path rules, a change to the meaning of anything already
  accepted, refusing or lowering a limit on what 1.0 accepts, the exception aside, and any
  change that none of these lists names.
- **Not a change of format**: making the loader refuse what the page already refuses, or
  load what it already accepts; the words of a refusal after its reason.

## Where the loader and the page differ

The page is corrected to the loader, except where the loader accepts what the page refuses
or depends on its environment. Then the page keeps its rule and names the limit:

- names outside ASCII under a locale that is not UTF-8:
  https://github.com/lambdasistemi/cardano-ledger-rdf/issues/165;
- a blueprint schema keyword that is not read, and a `$ref` to a missing definition:
  https://github.com/lambdasistemi/cardano-ledger-rdf/issues/166;
- an overlay import completed by `@base`, and loose values on an identifier node no entity
  references: https://github.com/lambdasistemi/cardano-ledger-rdf/issues/167.

The conformance cases for these come with their fixes.

## Out of scope

New SHACL constructs, any change of the format or of an identity, a loader change, the
release, the wallet's pin of the suite (cardano-wallet-tools#93).
