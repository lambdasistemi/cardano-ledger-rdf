# Functions model (#112)

No exported signature changes. `parseRulesTurtleText`,
`parseRulesTurtleImports`, `parseRulesTurtleImportsWithFile` and
`compileOverlay` keep their types; their accepted input widens as in
`spec.md`.

Module-internal functions of `Cardano.Tx.Graph.Rules.Load.Parse.Turtle` that
today carry a blank-node name (`collectHasIdentifierBnodes`,
`extractHasIdentifiers`, `resolveIdentifier`, `requireIdentifierType`,
`requireSingleLiteral`) may instead carry the reference node; their names and
internal signatures are the commit owner's.
