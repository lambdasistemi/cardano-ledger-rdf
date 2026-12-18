# SHACL shapes — Amaru Treasury May 2026

This directory ships the shape that checks the operator's overlay
rather than a transaction. The transaction invariant of the case
study, `self-swap`, is a rule of the
[rule set package](../rule-set/rule-set.json), checked with
`cq-rdf rules check` and run with `cq-rdf shacl --rules`.
`attested-disbursement` judges the operator's overlay, so it stays
here: `cq-rdf shacl --shapes <dir>` runs every shape in the
directory in one pass and exits non-zero on violations. The
`--shapes` option is deprecated in favour of `--rules` for rules
that judge transactions; this shape is the one that remains.

## Shape shipped

| Shape file | Invariant |
|---|---|
| [`attested-disbursement.shacl.ttl`](attested-disbursement.shacl.ttl) | Every `treasury:OffChainEntity` declared with `treasury:paidVia` has at least one `treasury:Attestation` linked. |

## Reproduce on the May 2026 lattice

The package and this shape run as the last stage of the case study's reproduce
pipe documented in [`../README.md`](../README.md):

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

The repository's tests run the package and this shape file through
`cq-rdf shacl` over small planted graphs: a conforming one exits 0 with no output,
and each planted violation exits 1 naming its shape. They do not run
the full May 2026 lattice, which is not stored in the repository.

## Notes

- `cq-rdf shacl` autoscans the directory for `*.shacl.ttl` files;
  add a shape by dropping a new `*.shacl.ttl` file in here.
- Shapes use `sh:targetSubjectsOf` targets and `sh:sparql`
  constraints; `cq-rdf shacl` refuses other constructs by name. See
  [the supported subset](../../../cq-rdf.md#supported-shapes).
- The `tx:` prefix used by the package's `rules/self-swap.shacl.ttl` resolves to
  `https://lambdasistemi.github.io/cardano-rdf/fixtures/tx#` —
  that is the namespace `cq-rdf` body and blueprint passes bind
  `:` to inside each emitted transaction block.
