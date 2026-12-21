# Provenance of the refund-address fixture package

`packages/refund-address` holds a rule that a cancellation pays the refund
address named by the datum of the order it spends, and four example
transactions with the transaction that holds the order.

## What is real

The serialisation. Every transaction file is a Conway transaction serialised by
the ledger (`Fixtures.RuleSet.Transactions`, written with
`RULE_SET_FIXTURES_WRITE=1`, and checked byte for byte by the unit suite). The
refund address held in the datum is the ledger's serialisation of an address
(`serialiseAddr`): the header byte, the payment credential and the stake part.

## What is built here

No order, cancellation or refund address of this package is recorded on a
chain. The order is invented for the rule: an output at the order script of the
fixture packages (`orderScriptHashHex`) whose inline datum is a constructor with
field 0 the refund address as a byte string and field 1 an amount. The refund
address is a base address of a payment key and a stake key, both chosen
(`Cardano.Tx.Graph.Emit.AddressBytesFixtures`), on the test network.

## The examples

All four spend the same order (`producers/order.hex`, output 0) and nothing
else. Each control has one fault, shown on the files by the specification: the
address of the output is the honest one with one part changed, and the rest of
the file is byte for byte the honest file.

| example | the output pays | expected |
|---|---|---|
| `cancel-pays-the-refund-address` | the refund address | silent |
| `cancel-pays-the-refund-address-among-outputs` | two key outputs, and the refund address between them | silent |
| `cancel-pays-another-stake-key` | the refund address with another stake key; same network, same payment key, same kind of credential | reported |
| `cancel-pays-the-other-network` | the refund address on the main network; same credentials, only the network bits of the header | reported |
