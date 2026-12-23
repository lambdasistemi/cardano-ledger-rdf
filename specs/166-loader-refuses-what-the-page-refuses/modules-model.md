# Modules

- `Cardano.Tx.Package.Tree` (tx-rdf-rules): owns names as bytes. Its exported types stay.
- `Cardano.Tx.RuleSet.Types`: rendering of a refused name.
- `Cardano.Tx.Blueprint`: owns which schema members are read; gains the refusing parser.
- `Cardano.Tx.RuleSet.Compile`: uses the refusing parser. The other callers do not change.
- `Cardano.Tx.Shacl.Iri` (tx-rdf-rules): becomes an exposed module; the one place that resolves
  a relative IRI. tx-rdf-core depends on it, never the reverse.
- `Cardano.Tx.Shacl.Lexical` (tx-rdf-rules): becomes an exposed module; the one place that says
  what white space, a comment, a name, a blank node label and a language tag are, and that
  writes a local name back.
- `Cardano.Tx.Quote` (tx-rdf-core, new): quoting of a name in a message, by the page's rule.
- `Cardano.Tx.Graph.Rules.Load.Parse.Turtle`: resolves names, and reads them with the functions
  of `Cardano.Tx.Shacl.Lexical`; gains the package's entry point, which also checks the
  identifier nodes no entity references, and the comparison of its statements with the graph's.
- `Cardano.Tx.Graph.Rules.Load.Naming`: owns the blank node label of an entity's identifier.
- `Cardano.Tx.RuleSet.Overlay`: uses that entry point; refuses an import seen in the graph,
  and an overlay whose two readings differ.
- `app/tx-graph/Main.hs`: output of the package commands only.
