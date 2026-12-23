# tx-rdf-rules

Checks SHACL SPARQL rules over an RDF graph, in pure Haskell. It spawns no
process, opens no network connection and fetches no import.

```haskell
import Cardano.Tx.Shacl

check :: FilePath -> FilePath -> ByteString -> IO (Either Refusal Report)
check directory path graph = do
    loaded <- loadShapesDirectory defaultLimits directory
    pure $ do
        rules <- loaded
        readTurtleGraph defaultLimits path graph
            >>= validate defaultLimits rules
```

`reportFails` says whether a report has a result at or above a severity, and
`renderReport` writes it as a SHACL validation report in Turtle.

Which of this a rule set package may use is specified in
[the rule set package format](https://github.com/lambdasistemi/cardano-ledger-rdf/blob/main/docs/rule-set-package.md#rules).

## Fail closed

A rule set loads whole or not at all. An empty set, an unreadable or
malformed file, a shape without a target or a constraint, a statement that
is not part of a shape, and any construct outside the subset below refuse the
whole set, naming the construct, the file and, where known, the line.

## Shapes

A shape has `sh:targetSubjectsOf` and `sh:targetClass` targets, at least one,
and `sh:sparql` constraints, and may have `sh:severity`, `rdfs:label` and
`rdfs:comment`. A constraint has one `sh:select` and one plain string
`sh:message`, and may have `sh:prefixes` and `sh:severity`. Property shapes,
the other targets (`sh:targetNode`, `sh:targetObjectsOf`) and `owl:imports`
are not supported.

A query is `SELECT` (or `SELECT DISTINCT`) with `$this` projected, over triple
patterns (`a`, `;` and `,` included), subqueries, `FILTER` with one of `=`,
`!=`, `<`, `<=`, `>`, `>=` between integer expressions, comparisons joined
by `||`, and `FILTER NOT EXISTS`. An expression is made of variables, terms, `+`, `-`, `*` and
brackets, read through the productions of SPARQL 1.1 section 19.8
(`Expression` down to `PrimaryExpression`): `*` binds tighter than `+` and
`-`, which associate to the left, and a signed number after an operand is
added (`?a -2 * ?b` is `?a + (-2 * ?b)`). `||` binds looser than the
comparisons and associates to the left; each of its operands is a comparison
or another disjunction.

A subquery is `{ SELECT ... }` standing as an element of a group (an element
may be followed by a `.`), or `SELECT ...` as the whole of a group, also
under `NOT EXISTS`. It must project `$this`, which is
the only variable bound when it is evaluated, and it joins with its group on
the variables it projects. A `SELECT` may total with `(SUM(expression) AS
?w)` and group with `GROUP BY ?a ?b ...` (variables only): every projected
variable that is not a total must be grouped, and `?w` must be a variable not
already in scope in that `SELECT`.

Two uses of a subquery are refused, because answering them by evaluating the
subquery alone would differ from SPARQL: a subquery under `FILTER NOT EXISTS`
that projects anything but `$this` and variables local to that `NOT EXISTS`
group, that is, a variable the query mentions outside it
(`correlated subquery under NOT EXISTS`), and a subquery whose total is also
in a triple pattern of an enclosing group (`aggregate alias joined with a
pattern`). A filter or the projection may read the total.

Refused, each naming itself: a group inside a group that is not a subquery,
`OPTIONAL`, `UNION`, property paths, function calls (of any name, IRI or
built-in), `&&`, `!`, `IN`, `NOT IN`, division, unary `+` and `-`
before anything but a number, a comparison used as an operand, a filter
without a comparison, `REDUCED`, `SELECT *`, `COUNT`, `AVG`, `MIN`, `MAX`,
`SAMPLE`, `GROUP_CONCAT`, `SUM(DISTINCT ...)`, `HAVING`, `GROUP BY` over an
expression, `ORDER BY`, `LIMIT`, `OFFSET` and `VALUES`.

## Semantics

Results agree with Apache Jena SHACL, which the repository's
`shacl-differential` check compares on every shape and graph of the corpus.

- **Targets.** `sh:targetClass C` targets every node of the data graph with
  `rdf:type` `C`, or with a class that is an `rdfs:subClassOf*` of `C` in the
  data graph (SHACL section 2.1.3.2); the subclass statements of the shapes
  file are not read. A shape's targets are a union: a node that several
  targets select is one focus node. A class that is not an IRI is refused.
- **Terms.** Patterns match by RDF term identity: `1` does not match
  `"01"^^xsd:integer`. A plain string is an `xsd:string`; language tags
  ignore case.
- **Comparisons.** `=` and `!=` compare integers (with their derived types)
  and booleans by value, everything else by identity. Terms of different
  kinds are unequal; two different literals of an unknown datatype, or
  ill-formed ones, are a type error. `<`, `<=`, `>`, `>=` compare integers. A comparison in a
  value space that is not implemented (decimals, floating point, dates and
  times, the order of strings) refuses the validation, because answering
  false could hide a violation.
- **Filter errors are false.** So is a filter that reads an unbound variable.
  `NOT EXISTS` sees the bindings of the groups around it.
- **Disjunction.** `||` follows SPARQL 1.1 section 17.2: an operand that is an
  error, or reads an unbound variable, is false unless the other operand is
  true, whichever side it is on. An operand in a value space that is not
  implemented makes the disjunction refuse the validation, unless the other
  operand is true.
- **Duplicates.** Each solution of a query is one result; under `DISTINCT`,
  each distinct row of the projected variables is. A grouped query gives one
  row per group.
- **Arithmetic.** `+`, `-` and `*` are over integers (with their derived
  types) and give an `xsd:integer`. An operand that is not a number, or is
  unbound, is a type error and makes the filter false. A decimal, float,
  double, date, time or duration operand refuses the validation, because
  answering false could hide a violation.
- **Sums.** `SUM` adds the integer its expression is worth in each solution of
  a group. A solution whose expression is a type error makes the total an
  error: `?w` stays unbound and the row stays. A decimal, float or double
  value refuses the validation.
- **Subqueries.** A subquery is evaluated with only `$this` bound, and joined on
  the variables it projects. It is evaluated once for each time its group is
  evaluated: once for each focus node, and once for each solution of the
  enclosing group when it stands under `NOT EXISTS`. Each evaluation is
  charged to the step budget.
- **Work and limits.** Subquery evaluation, grouping and duplicate removal
  spend evaluation steps. Each `SELECT` keeps at most `maxResults` rows (after
  `DISTINCT` and grouping), and so does the whole report. Nothing is
  truncated: past a limit the validation is refused.
- **Value and message.** A result's value is `?value` when the query projects
  and binds it, and the focus node otherwise. `{?var}` and `{$var}` in a
  message are replaced by the projected value, an IRI as `<iri>` and a
  literal as its lexical form; an unbound or unprojected placeholder stays as
  written.
- **Severity.** A result takes its shape's `sh:severity`, or `sh:Violation`.
  Jena ignores a severity written on a constraint, so one is accepted only
  when it says the same and refused otherwise. What an author wrote is never
  ignored.
- **Prefixes.** A query sees the `sh:declare` declarations of its
  `sh:prefixes` and its own `PREFIX` lines, which win. It does not see the
  prefixes of the Turtle document. An undeclared or malformed prefix refuses.
- **Blank nodes.** A blank node of the data graph is scoped to that document,
  can be a focus node or a value, and is written `_:label` in messages. Blank
  nodes of different shape files are different. A blank node written in a
  query is refused.

## Turtle

Shape files and data graphs are read with `@prefix`, `PREFIX`, `@base`, IRIs
and prefixed names, `a`, `;`, `,`, blank node property lists and labels, the
four string forms with language tags and datatypes, and integer, decimal and
boolean shorthand. Collections, the double shorthand and `BASE` are refused.

## Limits

`Limits` bounds the bytes of input, the nesting depth, the number of results
and the work of a validation. Passing a limit refuses, naming it; nothing is
truncated. The defaults are 16 MiB, 64, 10 000 and 10 000 000.
