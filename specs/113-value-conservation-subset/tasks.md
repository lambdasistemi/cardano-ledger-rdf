# Tasks: the rule subset expresses value conservation

**Branch**: `feat/113-value-conservation-subset` · **Plan**: [plan.md](plan.md)

## Planning

- [X] value-conservation-planning Record spec, plan, models and tasks for #113.

## Slice value-conservation-subset

- [ ] distinct-modifier `SELECT DISTINCT` at every SELECT; REDUCED refused.
- [ ] integer-arithmetic `+ - *` and parentheses in FILTER operands over integers; `/` and unary arithmetic refused.
- [ ] subquery `{ SELECT … }` group element projecting `$this`, joined with its group.
- [ ] sum-aggregate `(SUM(?v) AS ?w)` with optional `GROUP BY` variables; other aggregates and HAVING refused.
- [ ] jena-agreement Corpus shapes and graphs for each construct; `shacl-differential` clean.
- [ ] value-conservation-rule The issue's rule fires/passes on synthetic graphs and reports nothing on the real internal-movement transaction.
- [ ] one-result-per-output DISTINCT rule reports each violating vendor-payment output once.
- [ ] bounded-work Steps and results bounds cover subqueries, grouping and DISTINCT.
- [ ] documented-subset `docs/cq-rdf.md`, `tx-rdf-rules/README.md`, module header.

## Finalization

- [ ] value-conservation-finalize PR body, CI green, finalization audit, ready for review.
