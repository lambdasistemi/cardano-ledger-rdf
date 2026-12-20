# Provenance of the repayment fixture package

`packages/repayment` holds a rule that joins the inline datum of a payment
to an input the transaction spends, and seven example transactions.

## What comes from cardano-keri

The convict checkpoint transaction of cardano-keri (the Turtle at
`rules/fixtures/signer/checkpoint-convict.unaltered.ttl`, commit `58f1c63e`)
spends three inputs:

- `753971c5730a87cf1845c35cf8df764bc16766ffa38bfafc85edcffde5a77c6c`
  at indexes 0 and 1
- `bd29c133169d5146aceac8fdfe72e744ad9be0c8bcfcf2b9494e2a9b7e08b780`
  at index 0

The examples spend exactly these inputs. The transaction id
`a543776ba5c37451da0fc347455dee2c94c6900b73bdafa32bf4a30694d90907`
used by one control is not among them.

## What does not

The convict transaction's CBOR is not in cardano-keri: only its Turtle is.
The example transactions are therefore built in this repository
(`Fixtures.RuleSet.Transactions`), with a key-address output carrying the
inline datum `Constr 3 [Constr 0 [transaction id, output index]]`. That is
the shape of the repayment datum that cardano-keri issue 757 (pull request
758) will build; no transaction with such a datum exists there yet. The
real datum of the convict transaction (output 2,
`Constr 1 [Constr 1 [bytes, 2, 2]]`) is pinned from its raw bytes in
`PlutusDataStructureSpec`.

## The examples

| example | the datum names | expected |
|---|---|---|
| `repays-a-spent-input` | `753971c5…#1`, spent | silent |
| `repays-the-last-input` | `bd29c133…#0`, spent | silent |
| `repays-an-input-it-does-not-spend` | `a543776b…#7` | reported |
| `repays-an-index-of-another-spent-id` | `bd29c133…#1`: index spent for another id | reported |
| `repays-a-spent-index-of-an-unspent-id` | `a543776b…#0`: id not spent | reported |
| `repays-nothing` | no repayment datum | reported |
| `repays-another-index-of-a-spent-id` | `753971c5…#2`: id spent, index not | reported |
