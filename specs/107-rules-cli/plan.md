# Plan: #107

## Strategy

One OWNER slice `rules-cli` on branch `feat/107-rules-cli`, base origin/main 9a7fa60.
The CLI stays a thin shell over `Cardano.Tx.RuleSet`; the only library addition is
the graph-against-package validation export.

## Constraints

- No Java or network at runtime (`cq-rdf-closure` check stays green); no
  preprod/mainnet transactions; examples are synthetic.
- `tx-rdf-core` stays free of filesystem packages (`scripts/check-tx-rdf-core-deps.py`).
- Haddock on every export (`haddock-coverage`), fourmolu/hlint/cabal-fmt clean (`lint`).
- `--shapes` output and exit codes unchanged.

## Live boundaries

None beyond the process boundary: the CLI is exercised as a subprocess by the exe
specs (`CQ_RDF_EXE`), and by the case-study CI check on the built binary.

## Acceptance lines (checkpoint order is the owner's)

1. `shacl-rules-option` + `shapes-deprecated-one-release` + `identity-pin-option`
2. `rules-check-command` + `rules-id-command` + `one-loader`
3. `case-study-package` + `case-study-semantics-kept` + `case-study-in-ci`
   (attested-disbursement stays in `shapes/` as an overlay check, ruling A-001)
4. `docs-pin-workflow`
5. `release-notes` (final commit subject)
