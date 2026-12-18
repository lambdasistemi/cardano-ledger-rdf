# Amaru Treasury May 2026 — case-study package

This directory ships the May 2026 Amaru Treasury operator package: the
overlay declaring entities and off-chain accountability, the rule set
package that encodes the transaction invariants (its rules, their
example transactions, the overlay and the CIP-57 blueprint that types
the Sundae order datum), the SHACL shape that checks the overlay, and
the human-readable presentation and SPARQL evidence. The full prose is in [`case.md`](case.md); this file
documents the reproduce pipe.

## Reproduce

```bash
cq-rdf overlay --in overlay.yaml > overlay.ttl
xargs -P8 -n1 cq-rdf body --provider blockfrost --token "$BLOCKFROST_PROJECT_ID" \
  < selections.txt > bodies.ttl
cat overlay.ttl bodies.ttl \
  | cq-rdf blueprint --blueprints rule-set/blueprints/ \
  > package.ttl
cq-rdf shacl --rules rule-set < package.ttl
cq-rdf shacl --shapes shapes/ < package.ttl
```

`package.ttl` is the typed lattice the case study's SPARQL queries run
against. `cq-rdf shacl --rules rule-set` reads it on stdin and exits
non-zero on any rule violation; a zero exit means the operator-
declared transaction invariants hold against the real on-chain data.

## The rule set package

[`rule-set/`](rule-set/rule-set.json) is a version 1 [rule set package](../../rule-set-package.md):
a manifest, one rule (`self-swap`), four synthetic example
transactions (two that violate it, two that satisfy it), the overlay
and the Sundae blueprint. The package is checked, and its identity
printed, with the executable the reproduce pipe uses:

```bash
cq-rdf rules check rule-set
cq-rdf rules id rule-set
```

`rules check` exits 0 when every example behaves as the manifest says;
the repository's CI runs it. The identity of this version of the
package is `sha256:3d4dbdfd8bdfd2e66855596ad14448946c8f728b39cd790b6e3ebb09baf48c6c`; pin it with
`cq-rdf shacl --rules rule-set --identity sha256:3d4dbdfd8bdfd2e66855596ad14448946c8f728b39cd790b6e3ebb09baf48c6c`.

`attested-disbursement` is not in the package: it judges the
operator's overlay, not a transaction, so it stays a shape file in
[`shapes/`](shapes/README.md) and runs with `cq-rdf shacl --shapes`.

`xargs -P8` provides eight-way parallel CBOR fetching against
Blockfrost; substitute Koios (`--provider koios`), a local CBOR
directory (`--provider file <path>`), or any of the other providers
documented in `cq-rdf body --help` as appropriate. With Blockfrost,
export `BLOCKFROST_PROJECT_ID` and pass `--token "$BLOCKFROST_PROJECT_ID"`
to `cq-rdf body`.

## Files in this package

| Path | Role |
|---|---|
| [`overlay.yaml`](overlay.yaml) | Operator overlay: entities, vendors, attestations, with `imports: [treasury]`. |
| [`selections.txt`](selections.txt) | One Cardano transaction id per line — the 101-tx lattice. |
| [`rule-set/`](rule-set/rule-set.json) | The rule set package: the `self-swap` rule (Q11 as a rule), its example transactions, the overlay in Turtle, and the vendored SundaeSwap V3 CIP-57 blueprint (Apache-2.0) in `rule-set/blueprints/`, which types the Sundae order datum so the rule can reach `tx:OrderDatum_destination`. |
| [`shapes/`](shapes/README.md) | The `attested-disbursement` shape, which checks the overlay. |
| `queries/` | One Markdown page per SPARQL query (Q0 through Q11), explaining and exhibiting the result. Reachable via [`case.md`](case.md). |
| [`case.md`](case.md) | Operator-facing presentation. |
| [`selection.md`](selection.md) | How the 101-tx lattice was assembled. |

The operator overlay relies on the case-study-external `treasury`
vocab (declared via `imports:`); `cq-rdf overlay` emits the matching
`owl:imports` so downstream SPARQL and SHACL tools can resolve the
predicate provenance.
