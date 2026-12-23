# Spec — 171 a vocabulary version always gives the same graph; 172 an example with unresolved inputs does not hold

Issues: https://github.com/lambdasistemi/cardano-ledger-rdf/issues/171 and
https://github.com/lambdasistemi/cardano-ledger-rdf/issues/172.
Class: changes behaviour.

## Stories

A publisher pins a rule set package. A signer upgrades the reader a year later
and judges the same transaction. The verdict must be the same, because the
package names the vocabulary version its rules were written for.

A publisher runs `cq-rdf rules check` before publishing. If an example lacks
the producer of one of its inputs, the check must say so, instead of counting
the silence of a rule that had nothing to judge.

## What "the same graph" means

For one vocabulary version, the same transaction, resolved inputs, datums known
from their producers, and blueprints give the same **set of statements, up to a
renaming of blank nodes**. The statements of a package's overlay are joined to
that set by the reader and do not depend on the version.

- Order and repetition are not part of the promise. A rule reads a set.
- Blank node names are not part of the promise. No verdict depends on them: the
  supported SPARQL refuses `ORDER BY`, `LIMIT`, `OFFSET`, `COUNT`, `SAMPLE` and
  `GROUP_CONCAT`, refuses to order blank nodes, and refuses to name one. The
  one place a name can be seen is the text of a message that prints a blank
  node; that text is not promised.
- IRIs and literals are part of the promise, to the character.
- Labels of operator entities given to the emitter do not change its statements.

## Requirements

### Correction before the freeze

- **committee-voter-class** — a committee voter, whose credential is hot, is a
  `cardano:VoterCommitteeHot`. `cardano:VoterCommitteeCold` leaves the emitter,
  the ontology and the exported vocabulary.
- **signer-leaf-words** — the statements about signers do not change. The
  ontology and `docs/vocab.md` say that `PaymentKey` on a signer means a key
  hash that signs, whatever its role, and that it does not join with the same
  hash under another kind.

### Vocabulary versions (#171)

- **version-is-an-input** — the emitter takes the version. The graph a package
  is judged on is that of the version its manifest names, in the examples check
  and in one public function that consumers call.
- **first-version-frozen** — `0.1.0-phaseA` is the statements the emitter gives
  after the correction above. Every package that loaded keeps loading, with the
  identity it had.
- **recorded-graphs** — for each supported version the repository holds
  recorded inputs, as bytes, and the graph each gives. A check compares them
  under the definition above and fails when a statement is gained, lost or
  changed.
- **recordings-are-not-rewritten** — the recorder writes missing recordings
  only. It never replaces one.
- **coverage-from-the-vocabulary** — the recorded graphs of a version reach
  every term of the emitter's own vocabulary and every identifier kind. The
  terms not reached are an exact list with a reason each; reaching one of them,
  or missing another, fails.
- **second-version-is-an-addition** — a version is added without editing the
  first. A test adds one: a package that names it is judged on its graph, a
  package that names the first is not, and the first version's recorded graphs
  still match. The released loader refuses the test's version.
- **version-without-recordings-fails** — a supported version with no recordings
  fails the check.
- **commands-name-the-version** — `body`, `blueprint`, `overlay` and the legacy
  `tx-graph` say on standard error which vocabulary version they write, and
  their help says it. Standard output keeps every byte.
- **docs** — `docs/vocab.md` states the rule and its exception: a wrong
  statement may be corrected under the same version, announced in the release
  notes with the versions it affects. `docs/rule-set-package.md`, "The promise
  is about graphs", says what is now promised; nothing else of format 1 changes.

### Unresolved inputs of an example (#172)

- **unresolved-input-fails** — when `evidence` lists `resolved-inputs`, an
  example with an input or reference input that no listed producer resolves does
  not hold. The report names each one as `<transaction id>#<index>`. This is so
  for a satisfying and for a violating example, and a rule that fires anyway
  does not hide it.
- **evidence-not-listed-unchanged** — a package that does not list
  `resolved-inputs` is checked as before.
- **collateral-not-named** — a collateral input is not reported. The evidence
  is defined over inputs and reference inputs.
- **loading-and-judging-unchanged** — the loader and the verdict on a
  transaction do not change.
- **fixtures-repaired** — the examples of `payments` and `register-advance`
  spend outputs of producers the packages list. Their two identities change;
  every other identity and every outcome of `conformance.json` stays.
- **old-bytes-keep-their-identity** — both packages, as they were before the
  repair, still load with the identity they had. The check reports 8 unresolved
  examples in the first and 6 in the second.

## Mechanism: two compared

**A condition inside the walker.** The version is passed down the walk and each
later statement is guarded by it. A later statement costs one line where it is
written, and can use every local value. But each addition edits the code that
writes the first version, in a walk of 3,500 lines, and only the recorded graphs
stand between a wrong guard and a broken promise. All versions share one body
for good.

**A version is a value (chosen).** A version is its ontology IRI, its name and
the function from the emitter's inputs to its statements. The first version's
function is the walk as it is. A later version's function is the first one's
result with its own sections added, or another walk if it must differ more. The
first version's value is not edited, and a test can add a version without
touching the library. The cost: a later statement that needs a value local to
the walk must compute it again from the transaction. Blank node names are a
function of position, so an added section can name an existing node.

Filtering the newest graph by vocabulary term was rejected: a new statement can
use old terms, as `cardano:resolvedTo` on reference inputs did.

No registry, plug-in or version ordering is added.

## Known limits, to be stated and not solved

- `cq-rdf shacl --rules` and `validateWithPackage` judge a graph that was made
  elsewhere and carries no version. The caller must make it with the version the
  package names.
- Some literals print a value of the ledger library (`cardano:hasCostModels`,
  `cardano:decodeError`). An upgrade of the library can change them; the
  recorded graphs then fail, which is the intent.

## Out of scope

New statements; dropping a version; whether examples may be optional; the other
copies of the emitter or of the fixtures in other repositories.
