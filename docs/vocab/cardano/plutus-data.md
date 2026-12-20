# Plutus data of a datum

Every `cardano:Datum` node the emitter writes for an inline datum (an
output's, a collateral return's) or for a datum of the witness set
carries its plutus data as a tree of nodes, always, whatever blueprints
the emitter was given. The table below says what else the datum node carries,
the raw bytes included. A rule reads a datum's fields with plain triple patterns, without decoding CBOR
and without a CIP-57 blueprint.

The datum node reaches the root of the tree through `cardano:hasPlutusData`.
The tree is added to what a datum node carried before; nothing is taken
away. A datum given only by its hash, with no witness, has no tree.

The rest of the datum node depends on the blueprints given to the emitter:

| case | besides `cardano:hasHash` and the tree |
|---|---|
| no blueprint for the script | `cardano:hasRawBytes`, the datum bytes in hex |
| a blueprint decodes the datum | the typed field predicates of the blueprint; no `cardano:hasRawBytes` |
| a blueprint is given and the decoding fails | `cardano:hasRawBytes` and a decode error literal |

## How the data is emitted

| plutus data | node | what it carries |
|---|---|---|
| constructor | `cardano:PlutusConstr` | `cardano:constrIndex` (`xsd:integer`) and one `cardano:hasField` edge per field |
| integer | `cardano:PlutusInteger` | `cardano:integerValue` (`xsd:integer`, any size, negatives included) |
| byte string | `cardano:PlutusBytes` | `cardano:bytesHex`: lowercase hex, a plain string literal, the form `cardano:hasTxId` nodes use |
| list | `cardano:PlutusList` | one `cardano:hasField` edge per item, as a constructor has; no `rdf:List` |
| map | `cardano:PlutusMap` | one `cardano:hasEntry` edge per key and value pair |

A field node, reached by `cardano:hasField`, has its 0-based
`cardano:fieldIndex` and a `cardano:fieldValue` edge to the value node of the
field. A map entry node, reached by `cardano:hasEntry`, has its 0-based
`cardano:entryIndex`, a `cardano:entryKey` edge and a `cardano:entryValue`
edge, both to value nodes. Order and arity are the data's: nothing is
merged, sorted or joined, and a map keeps duplicate keys.

Equal bytes are equal literals: the `cardano:bytesHex` of a `PlutusBytes`
node and that of a `cardano:hasTxId` node for the same 32 bytes are the same
literal, so a rule joins them with a shared variable.

## Example

A payment to a key address whose inline datum names the input it repays,
`Constr 3 [Constr 0 [transaction id, output index]]`, on a transaction
that spends that input. The datum node:

```turtle
_:edae9f19474a1f0886f3d77c885de8ef9aa4acab13d18a2d6cf5be99fa81a955_outputDatum1 a cardano:Datum ;
  cardano:hasHash <urn:cardano:id:DatumHash:44581adfca38d3866cb1fceca48ccade83bb9525d840dc2f43d3cd34998c1b92> ;
  cardano:hasRawBytes "d87c9fd8799f5820753971c5730a87cf1845c35cf8df764bc16766ffa38bfafc85edcffde5a77c6c00ffff" ;
  cardano:hasPlutusData _:edae9f19474a1f0886f3d77c885de8ef9aa4acab13d18a2d6cf5be99fa81a955_plutusData_outputDatum1 .
```

and its tree, as the emitter writes it (the blank-node names start with the
transaction id and are derived from the path in the tree):

```turtle
_:edae9f19474a1f0886f3d77c885de8ef9aa4acab13d18a2d6cf5be99fa81a955_plutusData_outputDatum1 a cardano:PlutusConstr ;
  cardano:constrIndex 3 ;
  cardano:hasField _:edae9f19474a1f0886f3d77c885de8ef9aa4acab13d18a2d6cf5be99fa81a955_plutusData_outputDatum1_f0 .

_:edae9f19474a1f0886f3d77c885de8ef9aa4acab13d18a2d6cf5be99fa81a955_plutusData_outputDatum1_f0 cardano:fieldIndex 0 ;
  cardano:fieldValue _:edae9f19474a1f0886f3d77c885de8ef9aa4acab13d18a2d6cf5be99fa81a955_plutusData_outputDatum1_f0v .

_:edae9f19474a1f0886f3d77c885de8ef9aa4acab13d18a2d6cf5be99fa81a955_plutusData_outputDatum1_f0v a cardano:PlutusConstr ;
  cardano:constrIndex 0 ;
  cardano:hasField _:edae9f19474a1f0886f3d77c885de8ef9aa4acab13d18a2d6cf5be99fa81a955_plutusData_outputDatum1_f0v_f0 ;
  cardano:hasField _:edae9f19474a1f0886f3d77c885de8ef9aa4acab13d18a2d6cf5be99fa81a955_plutusData_outputDatum1_f0v_f1 .

_:edae9f19474a1f0886f3d77c885de8ef9aa4acab13d18a2d6cf5be99fa81a955_plutusData_outputDatum1_f0v_f0 cardano:fieldIndex 0 ;
  cardano:fieldValue _:edae9f19474a1f0886f3d77c885de8ef9aa4acab13d18a2d6cf5be99fa81a955_plutusData_outputDatum1_f0v_f0v .

_:edae9f19474a1f0886f3d77c885de8ef9aa4acab13d18a2d6cf5be99fa81a955_plutusData_outputDatum1_f0v_f0v a cardano:PlutusBytes ;
  cardano:bytesHex "753971c5730a87cf1845c35cf8df764bc16766ffa38bfafc85edcffde5a77c6c" .

_:edae9f19474a1f0886f3d77c885de8ef9aa4acab13d18a2d6cf5be99fa81a955_plutusData_outputDatum1_f0v_f1 cardano:fieldIndex 1 ;
  cardano:fieldValue _:edae9f19474a1f0886f3d77c885de8ef9aa4acab13d18a2d6cf5be99fa81a955_plutusData_outputDatum1_f0v_f1v .

_:edae9f19474a1f0886f3d77c885de8ef9aa4acab13d18a2d6cf5be99fa81a955_plutusData_outputDatum1_f0v_f1v a cardano:PlutusInteger ;
  cardano:integerValue 0 .
```

A rule joins the repayment to a spent input by the shared `cardano:bytesHex`
value and the index (`rules/repayment-join.shacl.ttl` of the `repayment`
fixture package in this repository's tests runs this join in the subset the
wallet runs: no property paths, no `||`, no string functions).
