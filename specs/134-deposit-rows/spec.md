# Spec — 134 the asset-flow view shows deposits paid and refunded

Issue: https://github.com/lambdasistemi/cardano-ledger-rdf/issues/134. Class:
changes behaviour.

## Story

A signer reads the asset-flow view of a transaction that registers a stake
credential. Every input is resolved, yet the right-hand rows sum to 2 ADA less
than the inputs, because the registration deposit appears on no row. With deposit
rows, the view balances and shows where the 2 ADA went.

## Requirements

- **deposit-paid-rows** — a transaction that pays a deposit has one row per
  deposit, rendered like `fee`, on the outgoing side. Deposits come from stake,
  pool and DRep registration certificates (including the Conway combined
  certificates that register and delegate) and from proposal procedures. Each row
  names what it pays for (the certificate or proposal) and its amount, as read
  from the graph.
- **deposit-refund-rows** — a transaction that takes a deposit back has one row
  per refund on the incoming side. Refunds come from stake and DRep
  deregistration certificates (a pool retirement refunds at the epoch boundary,
  not in the transaction).
- **balances** — for a transaction whose inputs are all resolved, in lovelace, inputs plus
  refunds plus withdrawals equal outputs plus fee plus donation plus deposits
  paid, in the view. This is shown on the issue's example (10 000 000 in;
  6 800 000 out, 200 000 fee, 1 000 000 donation, 2 000 000 deposit) and on a
  deregistration example. The test computes both sides from the rendered rows.
  The control is today's view, which does not balance on either example.
- **amounts-from-the-graph** — the amounts come from the deposit values the graph
  already carries (#9, #10, #4), not from protocol parameters. A certificate
  whose deposit the graph does not carry (an older certificate form) gets no
  invented amount: the view says the amount is unknown, and the balance check
  reports it as unbalanced for that reason.
- **rest-unchanged** — transactions without deposits render exactly as before.
  The existing asset-flow goldens are unchanged.
- **docs** — the asset-flow documentation shows the deposit and refund rows on
  the examples.

## Decisions

- **Row kinds:** `deposit` and `refund`. The order is fee, donation, deposit,
  input, output, mint, withdrawal, refund. The `ref` is the certificate class or
  `Proposal`, in body order (A-001).
- **Unknown amounts:** a pool registration carries no deposit in the graph, and
  a re-registration pays none. Legacy stake registration and deregistration
  (recognised by decoding their CBOR) carry none either. These rows show
  `<unknown>`, and the balance reports the transaction as not balanceable for
  that reason.
- **Fixture limit:** the fixtures are Conway transactions built in the tests and
  passed through the emitter, not transactions read from chain. This is a named
  limit recorded in the decision record.

## Out of scope

Pool reward refunds paid later by the ledger (not in the transaction).
Treasury withdrawals by proposals.
