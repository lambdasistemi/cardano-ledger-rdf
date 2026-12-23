# cq-rdf

`cq-rdf` (Cardano + RDF) is the runtime that projects Cardano ledger
data into RDF. It ships four orthogonal subcommands that compose with
each other via plain shell pipes. There is no meta-orchestrator
subcommand and no recipe file — composition is the operator's
documented `bash` pipe.

The same four subcommands serve two consumers: a transaction **author**
runs the pipe over a tx they just built and reads `shacl` as a pre-sign
gate; an **auditor** runs it over a lattice of on-chain txids and reads
`shacl` + SPARQL as a classifier. Both are parametrized by the same
app-shipped assets — see [For app developers](for-app-developers.md).

| Subcommand | Pure function | Reads | Writes |
|---|---|---|---|
| [`overlay`](#overlay) | operator YAML → overlay TTL | `--in overlay.yaml` (or stdin) | overlay-only Turtle |
| [`body`](#body) | one tx CBOR or txid → body TTL | positional / `--in` / `--provider … <txid>` | one body's Turtle |
| [`blueprint`](#blueprint) | TTL → typed TTL (CIP-57 pass) | stdin | stdin extended with typed triples |
| [`shacl`](#shacl) | TTL → SHACL report (non-zero on violation) | stdin | SHACL validation report |
| [`rules`](#rules) | rule set package → identity and example check | a package directory | the identity, or one line per example |
| [`verify`](#verify) | transaction, approved intent, witness → verdict | files | accept, or the reasons to refuse |

```text
cq-rdf — Cardano RDF pipeline primitives

Usage: cq-rdf COMMAND

  Pure subcommands: overlay (YAML/Turtle to overlay TTL), body (txid/CBOR to
  body TTL), blueprint (TTL to typed TTL), shacl (TTL to validation report),
  rules (check and identify rule set packages), and verify (judge a transaction
  against an approved intent).

Available options:
  -h,--help                Show this help text

Available commands:
  overlay                  Read an overlay YAML/Turtle file and emit
                           overlay-only Turtle.
  body                     Read one transaction CBOR path/stdin or fetch one
                           txid via --provider, then emit body-only RDF.
                           Deprecated tx-graph --rules users should run 'cq-rdf
                           overlay --in rules.yaml' separately and concatenate
                           it with this output.
  blueprint                Read Turtle on stdin and append CIP-57 typed datum
                           triples.
  shacl                    Read Turtle on stdin and emit a SHACL validation
                           report.
  rules                    Check and identify rule set packages.
  verify                   Experimental. Judge a transaction before signing it:
                           is it what its owners approved, and nothing else?
```

`overlay`, `body` and `blueprint` write the graph of one
[vocabulary version](vocab.md#what-a-version-promises-about-the-graph). Each
names it on standard error, and its help says it; standard output carries the
graph alone:

```text
vocabulary: https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano/transactions 0.1.0-phaseA
```

## Composing a lattice

The shape every case study follows. Each step is visible, every input
file is named, and every output is a Turtle stream that concatenates
cleanly with the next stage:

```bash
cq-rdf overlay --in overlay.yaml > overlay.ttl
xargs -P8 -n1 cq-rdf body --provider blockfrost --token "$BLOCKFROST_PROJECT_ID" \
  < selections.txt > bodies.ttl
cat overlay.ttl bodies.ttl \
  | cq-rdf blueprint --blueprints rule-set/blueprints/ \
  > package.ttl
cq-rdf shacl --rules rule-set < package.ttl
```

The first line emits the operator overlay once; the second fetches and
emits one body per txid in parallel; the third concatenates them and
runs the CIP-57 typed-decode pass; the fourth validates the result
against the rules of a [rule set package](rule-set-package.md) (non-zero
exit on violation).

## `overlay`

Pure YAML/Turtle → Turtle. No provider, no network, no CBOR decoding.
The output declares its `owl:imports` block so downstream consumers can
resolve vocabulary provenance.

```text
Usage: cq-rdf overlay [--in FILE] [--out FILE]

  --in FILE                Read overlay YAML/Turtle from FILE; '-' or
                           omitted reads stdin.
  --out FILE               Write overlay Turtle to FILE instead of stdout.
```

See [`overlay.yaml`](overlay-yaml.md) for the input format: the
`imports:` block, entity declarations, blueprints, attestations.

## `body`

One transaction at a time. Reads either a Conway tx CBOR (positional /
`--in`) or fetches one by txid via `--provider`. Parallelism is the
operator's choice — `xargs -P`, GNU `parallel`, a `while read` loop —
since the function is pure per transaction.

```text
Usage: cq-rdf body [--provider PROVIDER] [--token TOKEN] [--url URL]
                   [CBOR|TXID] [--in FILE] [--out FILE] [--format FORMAT]

  --provider PROVIDER      CBOR source: file | koios | blockfrost | http
                           (default: file). With a fetching provider the
                           positional argument / --in is a 64-hex txid.
  --token TOKEN            Bearer / API token for the provider.
  --url URL                Provider base URL.
  CBOR|TXID                Conway tx CBOR file path, '-' for stdin, or
                           a txid with --provider.
  --format FORMAT          Output format: 'turtle' or 'json-ld'.
```

| Provider | Endpoint | Auth |
|---|---|---|
| `koios` | `POST <url>/tx_cbor` (default `https://api.koios.rest/api/v1`) | optional `--token` bearer |
| `blockfrost` | `GET <url>/txs/<txid>/cbor` (default `https://cardano-mainnet.blockfrost.io/api/v0`) | `--token` sent as `project_id` (required) |
| `http` | `GET <url>/<txid>` | optional `--token` bearer; `--url` required |

The emitted graph is byte-identical between the providers and a local
CBOR file, so fetched lattices compose exactly like on-disk ones.

## `blueprint`

Reads a Turtle lattice on stdin, scans the `--blueprints DIR` directory
for `*.cip57.json` schemas keyed by validator hash, decodes any datums
or redeemers it matches, and appends typed sub-triples. Idempotent.

```text
Usage: cq-rdf blueprint --blueprints DIR

  --blueprints DIR         Directory containing *.cip57.json blueprint files.
```

Decode failures keep the raw bytes and add `cardano:decodeError`.

Each typed predicate, `<Constructor>_<field>`, is written as a full IRI
under `https://lambdasistemi.github.io/cardano-rdf/fixtures/tx#`, whatever
prefixes the input declares.

## `shacl`

Check a transaction, or a lattice of them, against your application's rules
before signing or after the fact. `cq-rdf shacl` reads a Turtle graph on
stdin, loads the rules of the [rule set package](rule-set-package.md)
in `--rules PACKAGE` and validates the graph, joined with the package's
overlay, itself: no Java, no other program. `--identity IDENTITY` refuses
the package unless its identity is the one given; see
[publish, pin, check](rule-set-package.md#publishing-pinning-and-checking).
The option `--shapes` is deprecated: it loads every `*.shacl.ttl` file of a
directory, with no manifest, overlay or pin, so use `--rules` with a package.
Exactly one of the two is given.

```text
Usage: cq-rdf shacl (--rules PACKAGE [--identity IDENTITY] | --shapes DIR)
                    [--out FILE] [--severity SEVERITY]

  Read Turtle on stdin and emit a SHACL validation report.

Available options:
  --rules PACKAGE          Rule set package directory: its rules judge the graph
                           joined with the package overlay.
  --identity IDENTITY      Refuse the package unless its identity is IDENTITY
                           (sha256: and 64 lowercase hex digits).
  --shapes DIR             Directory of *.shacl.ttl shape files (deprecated, use
                           --rules with a package).
  --out FILE               Write the SHACL report to FILE instead of stdout.
  --severity SEVERITY      Failure threshold: violation or warning.
                           (default: violation)
  -h,--help                Show this help text

Exit status: 0 conforms, or every result is below the threshold; 1 a result at
or above the threshold; 2 the graph or the rules could not be used, or a usage
error.
```

A graph that conforms prints nothing (with `--out`, the file is empty).
Otherwise the output is a SHACL validation report in Turtle that names the
shape of every result.

| You get | When |
|---|---|
| exit `0`, no output | the graph conforms |
| exit `0`, a report | only results below the threshold: information, or warnings at the default `violation` |
| exit `1`, a report | a result at or above the threshold |
| exit `2`, a reason on stderr, no report | the graph or the rules were not usable, or the command line was wrong |

The graph is not checked, and nothing is reported as conforming, when the
package is refused (its refusal is the message), when the shapes directory
is missing, unreadable or holds no `*.shacl.ttl` file; when any rule or
shape file uses something outside the supported subset (the message names
the file and the construct); when the data graph is not readable Turtle; or
when a limit is passed: 16 MiB of input, a nesting depth of 64, 10 000
results, 10 000 000 evaluation steps.

### Supported shapes

A shape has `sh:targetSubjectsOf` or `sh:targetClass` targets and `sh:sparql`
constraints whose query is a `SELECT` (optionally `DISTINCT`) over triple
patterns and subqueries, with comparison filters over integer expressions
(`+`, `-`, `*`, brackets) that may be joined by `||`, `FILTER NOT EXISTS`, and
`SUM` totals with `GROUP BY`. A subquery is `{ SELECT ... }`, optionally
followed by a `.`.

`sh:targetClass C` targets every node typed with `C` or with a subclass of
`C` (`rdfs:subClassOf`, read from the data graph), together with the other
targets of its shape, each node judged once. `||` follows SPARQL 1.1
section 17.2: an operand that is an error is false unless the other operand
is true.

Property shapes (`sh:property`), the other targets (`sh:targetNode`,
`sh:targetObjectsOf`), `OPTIONAL`, `UNION`, property paths, functions, `&&`,
division, the other aggregates and `HAVING` are among what is refused, and so are two uses of a subquery that SPARQL answers differently: a
subquery under `FILTER NOT EXISTS` that projects a variable other than
`$this` which the query mentions outside it (`correlated subquery under NOT EXISTS`), and a
subquery whose total is a variable of a triple pattern of an enclosing group
(`aggregate alias joined with a pattern`). The
[library documentation](https://github.com/lambdasistemi/cardano-ledger-rdf/blob/main/tx-rdf-rules/README.md)
gives the whole subset and its semantics, which agree with Apache Jena on the
repository's test corpus.

### Writing rules on typed datums

Name the predicates `cq-rdf blueprint` adds with

```turtle
@prefix tx: <https://lambdasistemi.github.io/cardano-rdf/fixtures/tx#> .
```

[`blueprint`](#blueprint) always writes them in that namespace, so a rule
matches them however the lattice was concatenated. An empty input is an
empty graph and conforms, so run a pipeline that feeds `shacl` with
`set -o pipefail`.

A case study expresses invariants such as *every swap that involves the
treasury returns to the treasury* or *every disbursement has an off-chain
attestation* this way — see the
[May 2026 Amaru Treasury rule set package](case-studies/2026-05-amaru-treasury/README.md#the-rule-set-package).

## `rules`

A [rule set package](rule-set-package.md) is checked, and named, before it is
used.

```text
Usage: cq-rdf rules check PACKAGE [--identity IDENTITY]

  Load a rule set package, print its identity, name, version and vocabulary, and
  run every rule on its examples.

Available options:
  PACKAGE                  Rule set package directory.
  --identity IDENTITY      Refuse the package unless its identity is IDENTITY
                           (sha256: and 64 lowercase hex digits).
  -h,--help                Show this help text

Exit status: 0 every example behaves as the manifest says; 1 an example does not
(each is printed), which includes one with an input no listed producer resolves
where the package lists resolved-inputs; 2 the package cannot be used, or a
usage error.
```

`rules check` prints the identity, the package name and version, the
vocabulary and one line per rule and example: `ok:` when the rule fires on
a violating example or is silent on a satisfying one, `FAIL:` with what was
expected and observed otherwise, and a closing `result:` line. A value that
comes from the package is printed with its control characters escaped, so
it cannot add a line. In a package that lists `resolved-inputs`, an example with
an input that none of its producers resolves is a `FAIL:` naming the input.
See [Examples](rule-set-package.md#examples).

```text
Usage: cq-rdf rules id PACKAGE

  Print the identity of a rule set package, and nothing else.

Available options:
  PACKAGE                  Rule set package directory.
  -h,--help                Show this help text

Exit status: 0 the identity was printed; 2 the package cannot be used, or a
usage error.
```

`rules id` prints the identity and nothing else, for scripts and for the
`--identity` pin.

## `verify`

Experimental. Judges one transaction before it is signed, against terms its
owners approved: see [Judging a transaction before signing](verify.md).

```text
Usage: cq-rdf verify --definition DIR --definition-identity IDENTITY
                     --context DIR --context-identity IDENTITY --intent FILE 
                     [--approval FILE] --witness FILE --tx FILE 
                     [--producer FILE]

  Experimental. Judge a transaction before signing it: is it what its owners
  approved, and nothing else?

Available options:
  --definition DIR         Directory of the rules for this kind of transaction.
  --definition-identity IDENTITY
                           The definition you trust; any other is not used.
  --context DIR            Directory of the facts the rules rely on.
  --context-identity IDENTITY
                           The context you trust; any other is not used.
  --intent FILE            The approved intent, in canonical form.
  --approval FILE          An owner's CIP-30 signature of the intent, as JSON;
                           repeat for each owner.
  --witness FILE           The proposer's account of the transaction's parts, in
                           Turtle.
  --tx FILE                The transaction: CBOR, hex, or a text envelope.
  --producer FILE          A transaction that produced an input or a reference
                           input; repeat for each.
  -h,--help                Show this help text

Exit status: 0 accept; 1 refuse; 2 no verdict: an input could not be used, or a
usage error. Only 0 means the transaction may be signed.
```

## Output

The Turtle output of `cq-rdf body` is byte-stable and grouped as:

1. Prefix declarations for `cardano:`, `rdfs:`, and the fixture-local
   `:` namespace.
2. Transaction body triples for inputs, reference inputs, outputs,
   withdrawals, minting, certificates, collateral, governance fields,
   validity interval, fees, redeemers, and witnesses.
3. Address decomposition triples linking addresses to payment and
   stake credentials.

`cq-rdf overlay` emits its own `owl:Ontology` block declaring
`owl:imports` for every resolved vocabulary, followed by entity and
attestation triples. `cq-rdf blueprint` appends typed datum/redeemer
triples in place. `cq-rdf shacl` emits a standard SHACL conformance
report.

JSON-LD (via `cq-rdf body --format json-ld`) serializes the same triple
set as `@context` plus a flat `@graph`.

## See also

- [`overlay.yaml`](overlay-yaml.md) — the operator overlay format.
- [`tx-view`](tx-view.md) — packaged projections over an emitted graph.
- [`tx-graph`](tx-graph.md) — deprecated one-release compatibility
  symlink for the previous CLI shape.
