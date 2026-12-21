# Provenance of the swap-destination fixture package

`packages/swap-destination` holds a rule that reads a field of the datum of an
output the transaction spends, and two example transactions.

## What is real

Both examples are the cancellation of a swap order on mainnet, with its producer:

- `examples/cancel-pays-the-destination.hex` is the serialised transaction
  `84b2bb78f7f5dd2beb2830e8e6e88fd853a8f70ea73b161f0a0327de8c70146f`, byte for
  byte the file `body.cbor.hex` of `test/fixtures/mainnet-txbuild/swap-cancel-issue-8`.
  It spends output 0 and output 2 of `59e10ca5…4d64dfe` and reads
  `f5f1bdfa…2cf2#0` as a reference input.
- `producers/59e10ca5e03b8d243c699fc45e1e18a2a825e2a09c5efa6954aec820a4d64dfe.hex`
  is the producer, byte for byte the file of the same name (`.cbor.hex`) under
  `swap-cancel-issue-8/producer-txs`. Its output 0 is the order: it carries the
  inline datum with hash
  `4386a7e7ca000f26586d27c952b45f3e26e1da89db4ad88a4d57624b01aebd79`, whose
  field 3 is the destination, the script
  `32201dc1e82708364c6c42a53f89f675314bb9ad5da2734aa10baa0d`. Output 0 of the
  cancellation pays exactly that script.

The fixture directory came into this repository with the extraction of the
transaction toolkit (`74a1316`); this repository holds no record of the node or
provider it was fetched from.

## What is derived

Two controls, each the file above with one byte changed, so each has one fault and
its transaction id is not the one on chain.

`examples/cancel-pays-another-address.hex`: the first byte of the payment script
hash of output 0 (`32` becomes `33`), the first occurrence of the hash in the
transaction. Reproduce it with

    sed '0,/32201dc1e82708364c6c42a53f89f675314bb9ad5da2734aa10baa0d/s//33201dc1e82708364c6c42a53f89f675314bb9ad5da2734aa10baa0d/' \
        examples/cancel-pays-the-destination.hex

`examples/cancel-pays-a-key-with-the-script-bytes.hex`: the address type byte of
output 0 (`31`, a script payment credential with a script stake credential,
becomes `01`, a key and a key), so output 0 pays the key `32201dc1…`, with the
same 28 bytes as the script. Reproduce it with

    sed 's/58393132201dc1e82708/58390132201dc1e82708/' \
        examples/cancel-pays-the-destination.hex

## The examples

| example | the datum names | output 0 pays | expected |
|---|---|---|---|
| `cancel-pays-the-destination` | `32201dc1…` | `32201dc1…` | silent |
| `cancel-pays-another-address` | `32201dc1…` | `33201dc1…` | reported |
| `cancel-pays-a-key-with-the-script-bytes` | `32201dc1…` | the key `32201dc1…` | reported |
