# Modules — 109

`tx-rdf-rules` `Cardano.Tx.Package.Tree` only: it owns what a package root is.
`Cardano.Tx.RuleSet.Load` (tx-rdf-core) stays the single caller for the loader and
the identity. No new module, no new dependency.
