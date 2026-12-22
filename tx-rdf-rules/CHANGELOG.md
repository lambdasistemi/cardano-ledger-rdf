# Changelog

## Unreleased

- A shape may target a class with `sh:targetClass`: its focus nodes are the
  nodes typed with the class or a subclass of it (`rdfs:subClassOf` in the
  data graph), in union with the shape's other targets. `Shape` gains a
  `shapeClasses` field beside `shapeTargets`.
  **Breaking:** the exported record `Shape` of `Cardano.Tx.Shacl.Shapes` has
  a new field, so code that builds or matches `Shape` by position must add it.
- Rule queries accept `||` in `FILTER` with SPARQL 1.1 section 17.2
  semantics, as a new `Or` constructor of `Filter`. `&&` stays
  refused. cardano-keri's three signer rules load.
  **Breaking:** the exported type `Filter` of `Cardano.Tx.Shacl.Sparql` has
  a new constructor, so code that matches every constructor of `Filter` must
  add it.
- Rule queries gain `SELECT DISTINCT`, integer arithmetic (`+`, `-`, `*`,
  brackets) in `FILTER`, subqueries, and `SUM` totals with `GROUP BY`.
  Each stays within the step and result limits; the other aggregates,
  division, `HAVING` and function calls stay refused.
- Add `Cardano.Tx.Package.Tree`: read a directory into memory, refusing
  symbolic links, special files, unlistable names and over-long files. The
  library gains `unix`.
- `readPackageTree` refuses a root that is a symbolic link also when its
  path ends in `/` or `/.`. Such a root was followed before.

## 0.4.0.0

- First release: Turtle reader, SPARQL SELECT subset, SHACL driver for
  `sh:targetSubjectsOf` shapes with `sh:sparql` constraints.
