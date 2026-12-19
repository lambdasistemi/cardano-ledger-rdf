# Changelog

## Unreleased

- Rule queries gain `SELECT DISTINCT`, integer arithmetic (`+`, `-`, `*`,
  brackets) in `FILTER`, subqueries, and `SUM` totals with `GROUP BY`.
  Each stays within the step and result limits; the other aggregates,
  division, `HAVING` and function calls stay refused.
- Add `Cardano.Tx.Package.Tree`: read a directory into memory, refusing
  symbolic links, special files, unlistable names and over-long files. The
  library gains `unix`.

## 0.4.0.0

- First release: Turtle reader, SPARQL SELECT subset, SHACL driver for
  `sh:targetSubjectsOf` shapes with `sh:sparql` constraints.
