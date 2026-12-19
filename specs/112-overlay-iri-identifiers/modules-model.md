# Modules model (#112)

| module | change | responsibility after the change |
|---|---|---|
| `Cardano.Tx.Graph.Rules.Load.Parse.Turtle` (tx-rdf-core) | changed | Resolves each `cardano:hasIdentifier` reference — blank node or IRI — to its `cardano:Identifier` subject; refuses every other object kind by name; refuses an IRI identifier that is not the canonical `urn:cardano:id:` IRI of its own literals. See `data-model.md` (identifier reference) and `functions-model.md`. |
| `Cardano.Tx.RuleSet.Overlay` (tx-rdf-core) | unchanged unless needed | Compiles the overlay; relies on the parser for the canonical-IRI refusal. A change is admitted only if `iri-and-blank-forms-compile-equal` cannot hold otherwise. |

Dependency direction is unchanged: `RuleSet.Overlay` → `Rules.Load.Parse.Turtle`.
No new module.
