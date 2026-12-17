# Data model

| ID | Abstraction | Fields / shape | Invariants |
|---|---|---|---|
| data-term | RDF term | IRI (absolute text), blank node (label scoped to one document), literal (lexical form, datatype IRI, optional language tag) | term equality is RDF term equality: same kind and same components; `"1"^^xsd:integer` ≠ `"01"^^xsd:integer` as terms; plain string = `xsd:string` |
| data-graph | graph | set of triples, indexed for subject/predicate/object lookup | duplicates collapse; data-graph blank nodes never unify with shape-file blank nodes |
| data-shape | shape | shape IRI or bnode; targets (subjects-of predicate IRIs); constraints; shape-level severity | at least one target and one constraint, else refused by name |
| data-constraint | SPARQL constraint | constraint node, parsed query, message template(s), severity, prefixes | query parsed and checked at load; unsupported construct refuses; effective severity = the shape's `sh:severity`, else `sh:Violation` (as SHACL defines and Jena reports); a `sh:severity` on the constraint node is accepted only when it equals the effective severity, otherwise the rule set refuses naming `sh:severity on the constraint` |
| data-result | validation result | source shape, focus node, value (optional), severity, message, source constraint | one result per solution row; duplicate solution rows are kept, as Jena reports them (checked by the differential) |
| data-report | report | conforms flag, results | rendered as `sh:ValidationReport` Turtle; empty output when conforming |
| data-refusal | load/validation refusal | named construct or limit, file path, line when known | every refusal names its cause; no partial shape set is returned |
| data-limits | limits | input bytes, nesting depth, result count, evaluation steps | defaults are named constants; exceeding any is a refusal, never truncation |
| data-diff-row | differential row | (shape, focus, value, severity, message) with blank-node labels normalized | compared as multisets between Jena and the library |
