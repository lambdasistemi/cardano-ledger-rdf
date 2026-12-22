# The output a reference input resolves to

A validator reads configuration from a reference input: a fee, a minimum tip, a
list of keys. A rule that must check an amount fixed by that configuration needs
the configuration's value, which is in the output the reference input names. A
graph built with the outputs the transaction reads (the caller passes them to
`emit`, and `cq-rdf` resolves them for the examples of a rule set package) gives
each `cardano:hasReferenceInput` input whose output is supplied a `cardano:resolvedTo` edge to a
`cardano:Output` node, as it gives one to a spent input
([the datum of a resolved output](resolved-datum.md)).

The block is the one a resolved spent input gets for the same output, written by
the same code: the address node (with its decomposition, its `cardano:bech32` and
its `cardano:addressBytesHex`, see [the hex of an address](address-bytes.md)),
`cardano:lovelace`, the assets, and `cardano:hasDatum` when the output has a
datum: an inline datum in full as a plutus tree (`cardano:hasPlutusData`) whose
root is any plutus data node (constructor, integer, bytes, list or map, see
[plutus data of a datum](plutus-data.md)), a datum hash with the tree when the
witness set of the transaction holds the data of that hash. An output with no datum has no
`cardano:hasDatum` edge. The block carries no reference script, whether or not
the output holds one, exactly as the block of a spent input does not.

A reference input whose output is not supplied is what it was: a
`cardano:Input` with `cardano:fromTxOutRef` and `cardano:txOutRef` and no
`cardano:resolvedTo`. So is one whose supplied output is paid to a Byron address,
which the graph cannot hold: it stays unresolved. A reference input resolves when
its output is supplied and paid to a Shelley-era address. No other triple of the
graph changes.

The blocks of a reference input have names of their own,
`resolvedReferenceInput<k>` for the output and `resolvedReferenceInputDatum<k>`
for its datum (with `plutusData_…` below it), `k` being the 1-based position of
the reference input. An output both spent and referenced in one transaction (the
ledger does not allow it, and a malformed input can hold it) therefore has two
whole blocks, `resolvedInput<k>` under the spent input and
`resolvedReferenceInput<k>` under the reference input, and no triple of one is
merged with a triple of the other.

## Example

A transaction that reads, as its only reference input, an output with the inline
datum `Constr 0 [1500000]`, a configuration holding an amount. The reference input
carries `cardano:resolvedTo`:

```turtle
_:c334453d64349c98fa7f8f7d49fe90f79a9c3eb8f37d23f207bc5d82d5599d9b_refInput1 a cardano:Input ;
  cardano:fromTxOutRef _:c334453d64349c98fa7f8f7d49fe90f79a9c3eb8f37d23f207bc5d82d5599d9b_refInputTxOutRef1 ;
  cardano:txOutRef "7777777777777777777777777777777777777777777777777777777777777777#0" ;
  cardano:resolvedTo _:c334453d64349c98fa7f8f7d49fe90f79a9c3eb8f37d23f207bc5d82d5599d9b_resolvedReferenceInput1 .
```

and the output block leads to the datum, and the datum to its data, where a rule
reads the amount (the `cardano:integerValue` of field 0) and compares it with the
`cardano:lovelace` of an output of the transaction:

```turtle
_:c334453d64349c98fa7f8f7d49fe90f79a9c3eb8f37d23f207bc5d82d5599d9b_resolvedReferenceInput1 a cardano:Output ;
  cardano:atAddress _:6000000000000000000000000000000000000000000000000000000002Addr ;
  cardano:lovelace 2000000 ;
  cardano:hasDatum _:c334453d64349c98fa7f8f7d49fe90f79a9c3eb8f37d23f207bc5d82d5599d9b_resolvedReferenceInputDatum1 .

_:c334453d64349c98fa7f8f7d49fe90f79a9c3eb8f37d23f207bc5d82d5599d9b_resolvedReferenceInputDatum1 a cardano:Datum ;
  cardano:hasHash <urn:cardano:id:DatumHash:7e765a9f9540c927bb51109a848bd7e17cbfce1797d1b91d10c8c304f76bc5e5> ;
  cardano:hasRawBytes "d8799f1a0016e360ff" ;
  cardano:hasPlutusData _:c334453d64349c98fa7f8f7d49fe90f79a9c3eb8f37d23f207bc5d82d5599d9b_plutusData_resolvedReferenceInputDatum1 .

<urn:cardano:id:DatumHash:7e765a9f9540c927bb51109a848bd7e17cbfce1797d1b91d10c8c304f76bc5e5> a cardano:Identifier ;
  cardano:leafType "DatumHash" ;
  cardano:bytesHex "7e765a9f9540c927bb51109a848bd7e17cbfce1797d1b91d10c8c304f76bc5e5" .

_:c334453d64349c98fa7f8f7d49fe90f79a9c3eb8f37d23f207bc5d82d5599d9b_plutusData_resolvedReferenceInputDatum1 a cardano:PlutusConstr ;
  cardano:constrIndex 0 ;
  cardano:hasField _:c334453d64349c98fa7f8f7d49fe90f79a9c3eb8f37d23f207bc5d82d5599d9b_plutusData_resolvedReferenceInputDatum1_f0 .

_:c334453d64349c98fa7f8f7d49fe90f79a9c3eb8f37d23f207bc5d82d5599d9b_plutusData_resolvedReferenceInputDatum1_f0 cardano:fieldIndex 0 ;
  cardano:fieldValue _:c334453d64349c98fa7f8f7d49fe90f79a9c3eb8f37d23f207bc5d82d5599d9b_plutusData_resolvedReferenceInputDatum1_f0v .

_:c334453d64349c98fa7f8f7d49fe90f79a9c3eb8f37d23f207bc5d82d5599d9b_plutusData_resolvedReferenceInputDatum1_f0v a cardano:PlutusInteger ;
  cardano:integerValue 1500000 .
```

The `configured-amount` package under
`test/fixtures/rule-set-packages/packages` holds such a rule, with an example
that pays the amount, two that pay one lovelace more or less, and one that
spends the configuration instead of reading it.
