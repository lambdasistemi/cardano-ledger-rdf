# Plan (#113)

**Strategy.** Extend the abstract syntax, the parser and the evaluator of
`Cardano.Tx.Shacl.Sparql` for the four constructs; keep every other refusal.
Apache Jena (`shacl-differential`) is the semantic oracle; new behaviour is
proved by corpus shapes × graphs plus focused `rules-tests` specs.

**Constraints.** Pure library, no new dependency. Fail closed. Evaluation
stays inside the step and results budgets. `fourmolu`, `hlint`,
`-Werror`, Haddock on exports (`haddock-coverage`).

**Live boundary.** The real-transaction graphs come from `cq-rdf` over the
epic fixtures (transaction CBOR + resolved inputs + overlay); the exact
command that produced each committed graph is written in that graph's
header comment.

**Slices (one PR, bisect-safe commits, owner's order):**

1. `distinct-modifier`
2. `integer-arithmetic`
3. `subquery` and `sum-aggregate` (aggregates are only useful joined)
4. `value-conservation-rule`, `one-result-per-output` (corpus + real graphs)
5. `documented-subset`

Every commit builds and keeps `rules-unit` and `shacl-differential` green
except the RED commit(s), which are marked as such.
