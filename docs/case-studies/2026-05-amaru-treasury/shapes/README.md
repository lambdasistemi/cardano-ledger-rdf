# SHACL shapes — Amaru Treasury May 2026

This directory ships the operator-authored SHACL shapes that the
May 2026 case study enforces as invariants. Each `*.shacl.ttl`
file declares one invariant; `cq-rdf shacl --shapes <dir>` runs
every shape in the directory in one pass and exits non-zero on
violations.

## Shapes shipped

| Shape file | Invariant |
|---|---|
| [`self-swap.shacl.ttl`](self-swap.shacl.ttl) | Every operator-issued Sundae OrderDatum routes its output back to `network_compliance`. Machine form of [Q11](../queries/q11-self-swap-validation.md). |
| [`attested-disbursement.shacl.ttl`](attested-disbursement.shacl.ttl) | Every `treasury:OffChainEntity` declared with `treasury:paidVia` has at least one `treasury:Attestation` linked. |

## Reproduce on the May 2026 lattice

These shapes run as the last stage of the case study's reproduce
pipe documented in [`../README.md`](../README.md):

```bash
cq-rdf overlay --in overlay.yaml > overlay.ttl
xargs -P8 -n1 cq-rdf body --provider blockfrost < selections.txt > bodies.ttl
cat overlay.ttl bodies.ttl \
  | cq-rdf blueprint --blueprints blueprints/ \
  > package.ttl
cq-rdf shacl --shapes shapes/ < package.ttl
```

The repository's tests run these shape files through `cq-rdf shacl`
over small planted graphs: a conforming one exits 0 with no output,
and each planted violation exits 1 naming its shape. They do not run
the full May 2026 lattice, which is not stored in the repository.

## Notes

- `cq-rdf shacl` autoscans the directory for `*.shacl.ttl` files;
  add a shape by dropping a new `*.shacl.ttl` file in here.
- Shapes use `sh:targetSubjectsOf` targets and `sh:sparql`
  constraints; `cq-rdf shacl` refuses other constructs by name. See
  [the supported subset](../../../cq-rdf.md#supported-shapes).
- The `tx:` prefix used by `self-swap.shacl.ttl` resolves to
  `https://lambdasistemi.github.io/cardano-rdf/fixtures/tx#` —
  that is the namespace `cq-rdf` body and blueprint passes bind
  `:` to inside each emitted transaction block.
