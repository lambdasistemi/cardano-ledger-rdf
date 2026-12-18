# Provenance of the wallet fixture package

`packages/wallet` carries the rule of the wallet in the version 1 layout.
Three of its files are the wallet's fixtures, byte for byte, from
cardano-wallet-tools at commit `3edaaf6` (`test/fixtures/rules`):

| package file | wallet file |
|---|---|
| `rules/payment-minimum.shacl.ttl` | `shapes/payment-minimum.shacl.ttl` |
| `overlay/operator.ttl` | `overlay/operator.ttl` |
| `blueprints/order.cip57.json` | `blueprints/order.cip57.json` |

`wallet-source.sha256` holds the digests that `sha256sum` printed for the
wallet's files; the wallet specification checks the package against it
with `sha256sum -c`. The manifest and the example transactions are
written for this repository.
