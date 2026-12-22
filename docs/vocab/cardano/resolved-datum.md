# The datum of a resolved output

A graph built with the outputs the transaction spends (the caller passes them to
`emit`, and `cq-rdf` resolves them for the examples of a rule set package) gives each spent input a
`cardano:resolvedTo` edge to a `cardano:Output` node with its address, its
value and, when the spent output has one, its datum. A rule that needs a field
of the datum of a spent output, for example the address a script's datum
commits a refund to, reads it from that node with plain triple patterns,
exactly as it reads the datum of an output of the transaction.

A reference input resolves to the same block, written by the same code: see
[the output a reference input resolves to](reference-input-resolved.md).

The resolved output carries `cardano:hasDatum` to a `cardano:Datum` node in the
shape of the datum of an output of the transaction
([plutus data of a datum](plutus-data.md)). What the node carries depends on
the spent output:

| the spent output has | the datum node carries |
|---|---|
| no datum | no `cardano:hasDatum` edge: the resolved output is what it was before |
| an inline datum | `cardano:hasHash`, the form the blueprints give (the typed fields, or `cardano:hasRawBytes` with no blueprint for the script) and `cardano:hasPlutusData`, the tree of the data |
| a datum hash, and the data is known | `cardano:hasHash` and `cardano:hasPlutusData` |
| a datum hash, and the data is not known | `cardano:hasHash` alone: nothing is invented |

The data of a datum hash is known when the witness set of the transaction holds
a datum of that hash, or when the caller supplied it (`emitWithDatums`, which
`Cardano.Tx.RuleSet` fills with the witness datums of an example's producers).
The witness set of the transaction is read first.

The nodes of a resolved output's datum have names of their own
(`resolvedInputDatum<k>`, and `plutusData_resolvedInputDatum<k>` below it, with
`k` the 1-based position of the input), so they cannot be the nodes of the
datum of an output (`outputDatum<k>`) or of a datum of the witness set
(`datumWitness<k>`).

## Example

A transaction that spends an output with the inline datum
`Constr 0 [bytes "refund", 1]`, with no blueprint. The resolved output carries
`cardano:hasDatum` to the datum node below, and the node leads to its data:

```turtle
_:ce49319f5e41f76097519faaa1480d157f93d23886c2bf2305730eb9bc3af638_resolvedInput1 a cardano:Output ;
  cardano:atAddress _:6000000000000000000000000000000000000000000000000000000002Addr ;
  cardano:lovelace 2000000 ;
  cardano:hasDatum _:ce49319f5e41f76097519faaa1480d157f93d23886c2bf2305730eb9bc3af638_resolvedInputDatum1 .

_:ce49319f5e41f76097519faaa1480d157f93d23886c2bf2305730eb9bc3af638_resolvedInputDatum1 a cardano:Datum ;
  cardano:hasHash <urn:cardano:id:DatumHash:c64405427289d3af6637cb09c45539137340ce5704b836b893f3ee7e535dfdbd> ;
  cardano:hasRawBytes "d8799f46726566756e6401ff" ;
  cardano:hasPlutusData _:ce49319f5e41f76097519faaa1480d157f93d23886c2bf2305730eb9bc3af638_plutusData_resolvedInputDatum1 .

<urn:cardano:id:DatumHash:c64405427289d3af6637cb09c45539137340ce5704b836b893f3ee7e535dfdbd> a cardano:Identifier ;
  cardano:leafType "DatumHash" ;
  cardano:bytesHex "c64405427289d3af6637cb09c45539137340ce5704b836b893f3ee7e535dfdbd" .

_:ce49319f5e41f76097519faaa1480d157f93d23886c2bf2305730eb9bc3af638_plutusData_resolvedInputDatum1 a cardano:PlutusConstr ;
  cardano:constrIndex 0 ;
  cardano:hasField _:ce49319f5e41f76097519faaa1480d157f93d23886c2bf2305730eb9bc3af638_plutusData_resolvedInputDatum1_f0 ;
  cardano:hasField _:ce49319f5e41f76097519faaa1480d157f93d23886c2bf2305730eb9bc3af638_plutusData_resolvedInputDatum1_f1 .

_:ce49319f5e41f76097519faaa1480d157f93d23886c2bf2305730eb9bc3af638_plutusData_resolvedInputDatum1_f0 cardano:fieldIndex 0 ;
  cardano:fieldValue _:ce49319f5e41f76097519faaa1480d157f93d23886c2bf2305730eb9bc3af638_plutusData_resolvedInputDatum1_f0v .

_:ce49319f5e41f76097519faaa1480d157f93d23886c2bf2305730eb9bc3af638_plutusData_resolvedInputDatum1_f0v a cardano:PlutusBytes ;
  cardano:bytesHex "726566756e64" .

_:ce49319f5e41f76097519faaa1480d157f93d23886c2bf2305730eb9bc3af638_plutusData_resolvedInputDatum1_f1 cardano:fieldIndex 1 ;
  cardano:fieldValue _:ce49319f5e41f76097519faaa1480d157f93d23886c2bf2305730eb9bc3af638_plutusData_resolvedInputDatum1_f1v .

_:ce49319f5e41f76097519faaa1480d157f93d23886c2bf2305730eb9bc3af638_plutusData_resolvedInputDatum1_f1v a cardano:PlutusInteger ;
  cardano:integerValue 1 .
```

A rule reads the data below the resolved output with the same triple patterns
as for the datum of an output. The `swap-destination` fixture package of the
repository reads the destination a swap order's datum names (the script its
field 3 holds) and requires an output of the transaction to pay it.
