# Data model (#113)

- **Query** gains: whether it is DISTINCT; a projection whose items are a
  variable or an aggregate binding (SUM over a variable, bound to a
  variable); the grouping variables (possibly none) and whether the query
  aggregates at all.
- **Group element** gains a subquery (a Query).
- **Filter operand** becomes an expression: a term, or a binary `+`/`-`/`*`
  of two expressions.
- Invariants: a subquery projects `$this`; every non-aggregate projected
  variable of an aggregating query is grouped; grouping variables are
  variables; arithmetic results are `xsd:integer` literals in canonical
  lexical form.
