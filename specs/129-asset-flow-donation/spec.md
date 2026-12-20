# 129 — the asset-flow view shows the treasury donation

Issue: https://github.com/lambdasistemi/cardano-ledger-rdf/issues/129

## User story

A consumer of the asset-flow view (cwt's signer view among them) reads the rows
of a transaction that donates to the treasury and sees the donated lovelace.

## Requirements

- **donation-row** — a transaction whose graph carries `cardano:hasDonation`
  (body field 22) gets one row of kind `donation`, rendered like `fee`:
  ref `-`, asset `ada`, label `-`, quantity the donated lovelace, party `-`,
  trust `body`. It comes right after the `fee` row.
- **no-donation-no-row** — a transaction with no donation (field 22 absent) gets
  no `donation` row; every existing golden of the view stays byte-identical.
- **rows-balance** — on a donating fixture, the lovelace of resolved inputs plus
  withdrawals equals outputs plus fee plus donation (a test states it, for that fixture: resolved inputs, no certificate; the view promises no balance in general, since it shows no deposits or refunds, https://github.com/lambdasistemi/cardano-ledger-rdf/issues/134).
- **contract-says-it** — `views/asset-flow.rq`'s contract header lists the
  `donation` kind and its place in the order; docs that list the row kinds and
  the CHANGELOG of tx-rdf-core name it, and say what the view does not show.

## Out of scope

Any other body field the view does not show.
