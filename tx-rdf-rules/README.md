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

## Fail closed

A rule set loads whole or not at all. An empty set, an unreadable or
malformed file, a shape without a target or a constraint, a statement that
is not part of a shape, and any construct outside the subset below refuse the
whole set, naming the construct, the file and, where known, the line.

## Shapes

A shape has `sh:targetSubjectsOf` targets and `sh:sparql` constraints, and may
have `sh:severity`, `rdfs:label` and `rdfs:comment`. A constraint has one
`sh:select` and one plain string `sh:message`, and may have `sh:prefixes`
and `sh:severity`. Property shapes, other targets and `owl:imports` are not
supported.

A query is `SELECT` with `$this` projected, over triple patterns (`a`, `;`
and `,` included), `FILTER` with one of `=`, `!=`, `<`, `<=`, `>`, `>=`, and
`FILTER NOT EXISTS`. A group inside a group, `OPTIONAL`, `UNION`, property
paths, functions, `&&`, `||`, `!`, arithmetic, subqueries and solution
modifiers are not supported.

## Semantics

Results agree with Apache Jena SHACL, which the repository's
`shacl-differential` check compares on every shape and graph of the corpus.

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
- **Duplicates.** Each solution of a query is one result.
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
