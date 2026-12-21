# Provenance of the configured-amount fixture package

`packages/configured-amount` holds a rule that a transaction pays the amount
its configuration fixes, and five example transactions with the transaction
that holds the configuration.

## What is real

The serialisation. Every transaction file is a Conway transaction serialised by
the ledger (`Fixtures.RuleSet.Transactions`, written with
`RULE_SET_FIXTURES_WRITE=1`, and checked byte for byte by the unit suite).

The shape of what the rule reads is the shape of the mainnet configuration
outputs that a real transaction reads as reference inputs: the Amaru treasury
swap `5fc04113…32ea` (`test/fixtures/amaru-treasury-swap/swap-1.source.md`)
reads two outputs that carry an inline datum, and the emitter specification
`ReferenceInputResolvedSpec` runs on that real transaction.

## What is built here

No configuration, amount or payment of this package is recorded on a chain:
none of the mainnet transactions kept in this repository reads a reference input
whose datum holds an amount, which is the value the rule must compare. The
configuration is invented for the rule: an output at the order script of the
fixture packages (`orderScriptHashHex`) whose inline datum is a constructor with
field 0 the amount, 2 500 000 lovelace (`configurationAmount`). Every example
spends one stub input (`stubTxIn 92`). All but `spends-the-configuration` read the
configuration, output 0 of `producers/configuration.hex`, as a reference input; that
one spends it instead.

## The examples

Each control has one fault, shown on the files by the specification.

| example | the transaction | expected |
|---|---|---|
| `pays-the-configured-amount` | reads the configuration, pays one output the configured amount | silent |
| `pays-the-configured-amount-among-outputs` | the same, among two other outputs | silent |
| `pays-one-lovelace-more` | the honest file with the amount of the output one lovelace more: one byte differs | reported |
| `pays-one-lovelace-less` | the honest file with the amount of the output one lovelace less: one byte differs | reported |
| `spends-the-configuration` | spends the configuration and does not read it, and pays the configured amount | reported |
