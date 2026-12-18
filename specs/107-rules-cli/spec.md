# Spec: cq-rdf reads rule set packages; package check command; release

Issue: lambdasistemi/cardano-ledger-rdf#107 · Epic: #105 (invariants 1–7 bind) ·
Depends on: #106 (format and loader, merged at 0ecab0f).

Class: **changes behaviour** (new CLI surface over the shared loader).

## User stories

- **Signer / pipeline author.** I check a transaction graph against a published
  package with `cq-rdf shacl --rules PACKAGE`, pinning the identity I reviewed with
  `--identity`, and get the same 0/1/2 gate as before.
- **Publisher.** I run `cq-rdf rules check PACKAGE` before publishing: it prints the
  package identity and vocabulary version and runs every rule's examples; it fails
  naming each rule that misbehaves. `cq-rdf rules id PACKAGE` prints only the
  identity, for scripts.
- **Reader of the case study.** The Amaru treasury rules are a package under
  `docs/case-studies/2026-05-amaru-treasury/`, checked by CI, and the docs walk
  through publish → pin → check end to end.

## Requirements

| name | requirement |
|---|---|
| `shacl-rules-option` | `cq-rdf shacl --rules DIR` loads DIR with the shared loader (`loadRuleSetPackage`) and validates the stdin graph, joined with the package overlay, against the shapes of every rule. Exit 0 conforms (or below `--severity`), 1 at/above threshold, 2 when the graph or the package cannot be used; a package refusal prints `renderPackageRefusal` on stderr and no report. |
| `shapes-deprecated-one-release` | `--shapes DIR` behaves exactly as before (stdout, stderr, exit). Exactly one of `--shapes` / `--rules` is required; giving both or neither is a usage error. `cq-rdf shacl --help` marks `--shapes` deprecated and names `--rules` as its replacement. |
| `identity-pin-option` | `--identity IDENTITY` (text `sha256:<64 hex>`, parsed by `parsePackageIdentity`) on `shacl --rules` and on `rules check` passes the pin to the loader; a differing package is refused naming both identities (shacl: exit 2). `--identity` without `--rules` is a usage error. A malformed identity is a usage error. |
| `rules-check-command` | `cq-rdf rules check DIR [--identity I]` loads DIR, prints the identity, the package name and version, and the vocabulary IRI and version, then one line per (rule, example) outcome. Exit 0 when `examplesHold`; exit 1 when not, printing, for each rule with a wrong outcome, a line naming the rule file and each offending example with what was expected and observed (fires on satisfying / silent on violating / could not be evaluated, with its reason); exit 2 on a package refusal (stderr, `renderPackageRefusal`). |
| `rules-id-command` | `cq-rdf rules id DIR` loads DIR through the shared loader and prints exactly `renderPackageIdentity` plus one newline on stdout, nothing else; exit 0. A refusal prints the refusal on stderr, nothing on stdout, exit 2. Its value equals the shell recipe of `docs/rule-set-package.md`. |
| `one-loader` | No manifest parsing, identity computation, overlay joining or example evaluation is implemented in `app/`. The graph-against-package validation is one exported function of `Cardano.Tx.RuleSet` (so cardano-wallet-tools#40 reuses it), used by `cq-rdf shacl --rules`. |
| `case-study-package` | The case-study rules are one version 1 package under `docs/case-studies/2026-05-amaru-treasury/` (no second copy of a rule file in `docs/`). Every rule has ≥1 violating and ≥1 satisfying example transaction; examples are synthetic Conway transactions built and pinned by the fixture generator pattern of #106. The package carries `self-swap` only. `attested-disbursement` judges the operator's overlay, not transactions, so it stays outside the package as an overlay-integrity check in `shapes/`, unchanged; the case-study docs say so where the package is introduced (ruling A-001; #107 acceptance line 4 amended). |
| `case-study-semantics-kept` | The case-study specs (`ShapesAmaruMay2026Spec`, case-study cases of `CqRdfExeSpec`) keep their assertions: the planted pass graph conforms, each planted violation still fails naming its rule, now against the package rule files. A rule file may be rewritten so it also fires on the package examples' evidence (resolved inputs, `cardano:resolvedTo`), never weakened on the planted graphs. |
| `case-study-in-ci` | A hosted CI job runs `cq-rdf rules check` on the case-study package and fails when it exits non-zero. |
| `docs-pin-workflow` | `docs/cq-rdf.md` documents `shacl --rules`, `--identity`, `rules check`, `rules id` and the deprecation; `docs/rule-set-package.md` gains a section walking publisher `rules check` → `rules id` → consumer `shacl --rules DIR --identity ID`, run against the case-study package with its real identity; the case-study README and shapes README text are updated to the package. `mkdocs build --strict` passes. |
| `release-notes` | The final behaviour commit subject is a `feat:` naming the new format use and the commands, so the release planner's notes name them; per-package versions come from the planner. The release itself is cut by the project owner after merge. |

## Rejection behaviour

Every refusal names the file (or package root) and the reason (epic invariant 5);
nothing is skipped silently: an example that cannot be evaluated is a failure of
`rules check`, never a pass.

## Out of scope

Format or loader changes beyond the one validation export; wallet changes
(cardano-wallet-tools#40); network fetching; package signing; SHACL subset
extensions; #109 (root link with trailing slash).
