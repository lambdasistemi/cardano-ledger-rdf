# Spec: the rule subset expresses value conservation (#113)

**Issue**: lambdasistemi/cardano-ledger-rdf#113 · **Parent**: lambdasistemi/cardano-wallet-tools#45
**Class**: changes behaviour (the SPARQL subset of `tx-rdf-rules`).

## User story (P1)

A treasury signer writes the rule *"the fee payer gets back at most what it
put in, minus the fee"* as a SHACL-SPARQL constraint, loads it with
`cq-rdf shacl --rules` / `cq-rdf rules check`, and gets exactly one result per
offending payer of a transaction, with Apache Jena agreeing.

## Requirements

- **distinct-modifier** `SELECT DISTINCT` is accepted at every `SELECT`
  (top level and subquery). Solutions are projected onto the projected
  variables and duplicates removed. `REDUCED` stays refused.
- **integer-arithmetic** A `FILTER` comparison operand may be an arithmetic
  expression over `+`, `-` and `*`, with parentheses, `*` binding tighter,
  left associative. Operands are terms or variables. Integers (with their
  derived types) give `xsd:integer`. A non-numeric or unbound operand is a
  type error (the filter is false). A decimal, float, double, date, time or duration operand refuses the
  validation (value space not implemented; Jena defines date and duration
  arithmetic). Expressions are parsed through the SPARQL 1.1 productions
  [110]–[120] (amendment 2026-12-19). `/` stays refused,
  named `division`; a unary `+`/`-` before a variable or parenthesis stays
  refused, named `unary arithmetic`.
- **subquery** `{ SELECT … WHERE { … } [GROUP BY …] }` is accepted as an
  element of a group, including a `NOT EXISTS` group. It must project `$this`
  (otherwise the rule set is refused as invalid: `subquery does not project
  $this`). It is evaluated with only `$this` bound to the focus node and
  joined with its surrounding group on the variables it projects. Subquery
  nesting counts toward the nesting-depth limit. A `.` may follow it. Refused,
  because Jena answers them differently (amendment 2026-12-19, from a probe
  investigation): a subquery under `FILTER NOT EXISTS` projecting a variable
  other than `$this` that the query mentions outside that group
  (`correlated subquery under NOT EXISTS`), and an aggregate alias that a
  triple pattern of an enclosing group binds
  (`aggregate alias joined with a pattern`).
- **sum-aggregate** A `SELECT` projection may contain `(SUM(?v) AS ?w)`, with
  an optional `GROUP BY ?a ?b …` (variables only). Every projected variable
  that is not an aggregate must be grouped, otherwise invalid. With
  `GROUP BY`, one row per group and no row when there are no solutions;
  without it, one row, and `SUM` over no solutions is `0` — not delivered: a
  `SUM` query must project `$this`, which must then be grouped, so an
  ungrouped `SUM` is refused. A sum of integers
  is an `xsd:integer`; a decimal/float/double value refuses the validation; a
  non-numeric value makes the sum an error and leaves `?w` unbound.
  `COUNT`, `AVG`, `MIN`, `MAX`, `SAMPLE`, `GROUP_CONCAT`, `SUM(DISTINCT …)`,
  `HAVING`, `GROUP BY` over an expression and any non-aggregate projection
  expression stay refused, each naming itself.
- **jena-agreement** Every new construct is covered by corpus shapes with a
  firing and a passing graph, and `shacl-differential` reports no difference
  from Jena. Where a form cannot be made to agree with Jena, it is refused
  (fail closed) and listed in the PR as not delivered.
- **value-conservation-rule** The value-conservation rule (per transaction
  and payer credential: sum of lovelace returned > sum of lovelace spent −
  fee is a violation) is a corpus shape. It fires on a synthetic graph whose
  payer has two or more inputs and two or more outputs and where every
  payer output is at most every payer input (so the per-pair rule
  `FILTER (?ol > ?il)` does not fire), and passes on a balanced one. On the
  Amaru treasury internal-movement transaction of the epic fixtures
  (transaction, resolved inputs and treasury overlay) it reports nothing.
- **one-result-per-output** The "pays neither a treasury script nor a
  payer" rule of the epic prototype, with `DISTINCT`, reports each violating
  output of the vendor-payment transaction (two treasury inputs) exactly
  once; without `DISTINCT` it reports each twice.
- **bounded-work** Subquery evaluation, grouping and duplicate removal spend
  evaluation steps; the solutions any `SELECT` keeps (after `DISTINCT`) are
  bounded by `maxResults`. No new limit; nothing is truncated.
- **documented-subset** `docs/cq-rdf.md` "Supported shapes",
  `tx-rdf-rules/README.md` and the `Cardano.Tx.Shacl.Sparql` module header
  state the new constructs, their semantics and what stays refused.

## Rejection behaviour

Fail closed is unchanged: anything outside the subset above refuses the
whole rule set, naming the construct, file and line.

## Non-goals

`OPTIONAL`, `UNION`, `BIND`, `VALUES`, property paths, functions, `&&`,
`||`, other aggregates, `HAVING`, division, decimal arithmetic. Rule set
package format, overlay loading (`tx-rdf-core`, lane #112) and
`docs/rule-set-package.md` are not touched.

## Observable success

On the branch, the corpus value-conservation shape loads and fires/passes
as stated, Jena agrees, and `rules-unit`, `shacl-differential`, `lint`,
`haddock-coverage` and `case-study-rules` are green; on `origin/main` the
same shape is refused at load.
