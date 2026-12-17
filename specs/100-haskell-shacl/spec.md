# Spec: `cq-rdf shacl` checks rules in Haskell; Java leaves the runtime

Issue: lambdasistemi/cardano-ledger-rdf#100 (first child of
lambdasistemi/cardano-wallet-tools#34). The issue body is the mandate; this
file restates it as named requirements and invariants.

## User story

As an application developer, I run `cq-rdf shacl --shapes shapes/` from the
installed `cq-rdf` on a machine with no Java and observe the same violations
Jena reports — same shape, focus nodes, values, severities and messages.

## Requirements

- **pure-rules-library** — a new package `tx-rdf-rules` (directory
  `tx-rdf-rules/`, next to `tx-rdf-core`) holds the Turtle reader, the RDF
  graph with full IRIs, the SPARQL SELECT subset evaluator and the SHACL
  driver. Pure: no process, no network, no file system inside the library
  except an explicit loader entry point that reads a caller-named directory.
  Its dependency closure adds no C library and no `http-client`/`libyaml`.
- **turtle-reader-grammar** — reads shape files and data graphs: `@prefix`,
  `PREFIX`, `@base`, IRIs, prefixed names, `a`, `;`, `,`, nested blank-node
  property lists `[ … ]`, `_:` labels, short and triple-quoted strings with
  escapes, language tags, typed literals `^^`, integer/decimal/boolean
  shorthand, comments. The grammar is written down in the library docs and
  each production is tested. Anything outside the grammar refuses with file
  and line.
- **supported-subset** — exactly:
  - targets: `sh:targetSubjectsOf`;
  - `sh:sparql` constraints with `sh:select`, `sh:message` (`{?var}` and
    `{$this}` substitution), `sh:severity` on the constraint or on the shape
    (default `sh:Violation`, as SHACL defines), `sh:prefixes`, inline
    `PREFIX`;
  - SELECT with `$this` pre-bound and several projected variables; basic
    graph patterns with `a`, `;`, `,`; joins;
  - `FILTER` with `=`, `!=` on terms, `<`, `<=`, `>`, `>=` on `xsd:integer`
    literals; `FILTER NOT EXISTS`.
- **refuse-unsupported-by-name** — any other shape or query construct
  (`OPTIONAL`, `UNION`, property paths, `sh:property` and other core
  constraint components, `sh:targetClass`, `sh:targetNode`, positive
  `EXISTS`, …) refuses at load with the construct's name and the file.
- **subset-semantics-documented** — the library docs state, and tests
  exercise: RDF term identity and datatype handling, unbound variables,
  filter errors (an erroring filter is false), prefix resolution, blank-node
  scope, duplicate results.
- **bounded-evaluation** — named limits on input size, nesting depth and
  result count (and evaluation work where needed); exhausting a limit
  refuses with the limit's name.
- **cli-interface-kept** — `cq-rdf shacl` keeps stdin graph, `--shapes DIR`,
  `--out FILE`, `--severity violation|warning`, empty stdout on conforming
  input, a non-empty SHACL validation report (Turtle) otherwise, exit 0 on
  conform / below threshold, exit 1 at or above threshold; it uses the
  library. A missing, empty (no `*.shacl.ttl`) or unreadable shapes
  directory, or any refused shape file, exits non-zero with the reason on
  stderr.
- **no-java-runtime** — the installed `cq-rdf` (package `.#cq-rdf` and
  `.#tx-graph`) carries no Jena and no JRE in its runtime closure; Jena stays
  as a check input only. The `SSL_CERT_FILE`/`cacert` wrapper stays.
- **typed-namespace-pinned** — the namespace of typed (blueprint) predicates
  that shapes use (`https://lambdasistemi.github.io/cardano-rdf/fixtures/tx#`,
  used by the self-swap shape) is a named constant that `cq-rdf body` /
  `cq-rdf blueprint` use, and a test fails if what they emit diverges from
  what the corpus shapes reference.

## Invariants (all BLOCKING: the rules gate signatures downstream)

- **pure-checker** (epic 1) — no process spawn, JVM, network or import
  fetching in `tx-rdf-rules`; no new C library in its closure.
- **fail-closed-on-rules** (epic 2) — empty, unreadable, malformed or
  unsupported rule sets refuse, naming file and construct; no rule is
  skipped silently.
- **agreement-with-jena** (epic 4) — on the corpus, Haskell and Jena report
  the same multiset of results compared on shape, focus node, value,
  severity and message, blank-node labels normalized.
- **every-shape-can-fail** (epic 5) — every corpus shape has a graph that
  fires it and one that passes.
- **bounded** (epic 9) — parser and evaluator bounds exist; exhausting one
  refuses.
- **no-jre-in-runtime-closure** — closure of installed `cq-rdf` has no JRE
  and no Jena.

## Acceptance (issue checkboxes, verbatim order)

1. Differential check over corpus × shapes, compared on shape, focus node,
   value, severity, message, bnode labels normalized; a flake check.
2. Corpus includes both case-study shapes and at least one transaction-level
   payment rule (output-to-recipient over a body graph); each shape has a
   firing and a passing graph.
3. Severity cases: violation, warning, info, defaulted.
4. Each unsupported construct in a fixture list (`OPTIONAL`, `UNION`,
   property paths, `sh:property`, `sh:targetClass`, positive `EXISTS`) is
   refused at load naming construct and file.
5. Parser and evaluator bounds (input size, nesting depth, result count)
   exist and exhausting one refuses.
6. Closure check: runtime closure of installed `cq-rdf` has no JRE, no Jena.
7. `cq-rdf shacl` with an empty shapes directory exits non-zero.

## Non-goals

SHACL core constraint components, `sh:targetClass`, `sh:targetNode`,
positive `EXISTS`, SPARQL beyond the subset; removing Jena from tests;
cardano-tx-tools; the release (#101); wallet changes.
