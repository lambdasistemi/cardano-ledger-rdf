# Modules model (#113)

| Module | Responsibility change | Depends on |
|---|---|---|
| `Cardano.Tx.Shacl.Sparql.Syntax` | represents DISTINCT, aggregate projections, GROUP BY, subquery group elements and arithmetic operands (data-model.md) | `Cardano.Tx.Shacl.Rdf` |
| `Cardano.Tx.Shacl.Sparql.Parse` | accepts the four constructs; refuses the rest by name | Syntax, Lexical, Refusal, Bounds |
| `Cardano.Tx.Shacl.Sparql.Eval` | evaluates subqueries, grouping/SUM, DISTINCT, arithmetic within the budget | Syntax, Compare, Bounds, Refusal |
| `Cardano.Tx.Shacl.Sparql.Compare` | may gain integer arithmetic over literal values (or a sibling module under `Sparql/`) | Rdf, Refusal |
| `Cardano.Tx.Shacl.Sparql` | module header documents the subset | re-exports |
| `Cardano.Tx.Shacl.Validate` | only if projection handling needs the new `Query` shape | Sparql |

Dependency direction is unchanged: nothing under `Sparql/` imports
`Validate`. No module outside `tx-rdf-rules` changes except `docs/cq-rdf.md`.
