# Provenance of the internal-movement fixture package

`packages/internal-movement` is the package of a treasury's internal
movement rule: the rule file, its violating and satisfying examples and the
overlay naming five treasury scripts.

Source: the directory
`/home/paolino/.orch-runtime/cardano-wallet-tools/epic-45/fixtures/internal-movement`
on the machine where the package was written (a package of the
cardano-wallet-tools treasury work), whose overlay was written with
blank-node identifiers.

Every file of the package is the source file byte for byte, except
`overlay/treasury.ttl`: there each blank-node identifier
`_:ps_<hex>` is written as its IRI `<urn:cardano:id:PaymentScript:<hex>>`
and nothing else changed.

| file | what it holds |
|---|---|
| `internal-movement-source.sha256` | the `sha256sum` of every source file except the overlay, as printed for the source; `sha256sum -c` run in the package directory passes |
| `internal-movement-overlay-source.sha256` | the `sha256sum` of the source overlay (blank-node form) |

The overlay in the package is checked against the second digest: writing each
IRI identifier back as `_:ps_<hex>` must give a file with that digest.
