# Provenance of the cardano-keri copies

Copied from lambdasistemi/cardano-keri at commit
`c32c04fe44aee751036328fde5fbb7add1f0533f`, the revision the rule subset is
asked to read (issue 120).

- `shapes/ckeri-*.shacl.ttl`: the three rules of `rules/`, byte for byte
  after one comment line naming the source.
- `graphs/ckeri-NAME-unaltered.ttl`, `graphs/ckeri-NAME-altered.ttl`: each
  fixture of `rules/fixtures/signer/`, followed by the output of
  `cq-rdf overlay --in rules/fixtures/signer/NAME.overlay.ttl`
  (cardano-ledger-rdf 0.5.2.0), the graph `scripts/check-signer-rules.sh`
  of that commit validates. Each file's first lines say so.
- `graphs/ckeri-NAME.held`: the `.held` file of a fixture, byte for byte:
  the step pays a payee the signer cannot name, so the payment rule reports
  the transaction as built.
- `graphs/ckeri-burn-rule-*.ttl`: `rules/fixtures/burn.ttl` (and
  `second-burn.ttl`) with a converted overlay of `rules/fixtures/`, as
  `scripts/check-attestation-burn-rule.sh` of that commit assembles them.
