# Functions model: #107

| name | arguments | result | constraint |
|---|---|---|---|
| `validateWithPackage` (exported from `Cardano.Tx.RuleSet`) | `limits :: Limits`, `package :: RuleSetPackage`, `graph :: Graph` | `Either Refusal Report` | validates `graph` joined with the package overlay against the shapes of every rule; pure; Haddock'd |
| `cq-rdf shacl` options | `--rules DIR`, `--identity IDENTITY`, existing `--shapes DIR`, `--out FILE`, `--severity` | — | see spec `shacl-rules-option` |
| `cq-rdf rules check` | positional `PACKAGE`, `--identity IDENTITY` | exit 0/1/2 | see spec `rules-check-command` |
| `cq-rdf rules id` | positional `PACKAGE` | exit 0/2 | see spec `rules-id-command` |
