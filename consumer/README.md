# tx-rdf-consumer

A Cabal project outside the repository's package set. It links
`tx-rdf-core` and `tx-rdf-rules` only, with the index states and
constraints of `lambdasistemi/cardano-wallet-tools`, and on one fixture
transaction it:

1. builds the transaction graph;
2. checks the rule in `shapes/` over it and prints the SHACL report;
3. renders the asset-flow view of that transaction, chosen by its id.

The flake check `consumer` builds it from a source tree that holds only
`consumer/`, `tx-rdf-core/` and `tx-rdf-rules/`, runs it, compares the
output with `expected/transcript.txt`, and fails when the solved plan has
another `cardano-ledger-conway` or `plutus-core`:

```bash
nix build .#checks.x86_64-linux.consumer
```

`fixtures/tx.cbor.hex` is the mainnet transaction
`a8de7b592e1ae77b92e1a2e21e41439c0721986f10f68a5126979aae4643d711`.
