# Data model: #107

No new persistent data. Reused: `RuleSetPackage`, `PackageIdentity`,
`PackageRefusal`, `ExampleOutcome`, `Expectation`, `Observation` (data-model of #106).

| abstraction | fields / validation | invariant |
|---|---|---|
| shacl input source | exactly one of: shapes directory (deprecated), rule set package directory with optional pinned identity | both or neither is a usage error; identity only with a package |
| `rules check` verdict | identity, name, version, vocabulary (IRI, version), outcomes | exit 0 iff `examplesHold outcomes`; every non-held outcome is printed with its rule file |
| case-study package | manifest `format: 1`, `name` lowercase-dash, `vocabulary` = the supported pair, `evidence` as needed, `overlay` = Turtle form of the case-study overlay, `blueprints` = the Sundae order blueprint by script hash | loads with `loadRuleSetPackage Nothing`; `examplesHold` true |
