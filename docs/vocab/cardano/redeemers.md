# Redeemers: what they drive and what they carry

Every `cardano:Redeemer` node the emitter writes says which item of the
transaction it drives, and carries the plutus data of its argument as a tree.
A rule follows the redeemer from the item with plain triple patterns, without
matching a purpose string and an index by hand, and without decoding CBOR.

## The edge to what the redeemer drives

`cardano:redeemerFor` leads from the redeemer to the node the graph already
writes for the item at the redeemer's ledger index. The index counts into the
list the ledger sorts or keeps, not into the order the inputs were written:

| purpose | `cardano:redeemerFor` leads to |
|---|---|
| `"Spend"` | the output reference node of the spent input, the one its `cardano:fromTxOutRef` reaches |
| `"Mint"` | the identifier node of the minted policy (`cardano:leafType "Policy"`) |
| `"Withdraw"` | the withdrawal node of the reward account |
| `"Cert"` | the certificate node |
| `"Propose"` | the proposal node |
| `"Vote"` | the identifier node of the voter |

A policy that mints two assets has one redeemer and one edge, to the policy's
identifier node, not one edge per asset. A voter that casts two votes has one
redeemer and one edge, to the voter's identifier node. The identifier node is
the one an operator entity reaches through `cardano:hasIdentifier`, so a rule
can say "the redeemer of the policy of entity X". There is one edge per
redeemer, always, and none when the transaction has no node for the redeemer's
index: a redeemer of an index the body does not hold keeps its purpose and
index, and has no node to lead to.

## An example

A transaction spends an input of a script. Its redeemer is the constructor `0`
with the integer `42`, and a blueprint of the script names the single field
`amount`. The redeemer node carries the edge to the output reference of the
spent input:

```turtle
_:9ddfb80fc2d6d217b378088a19481e8440af576a06840b08d686aeefc91194f8_redeemer1 a cardano:Redeemer ;
  cardano:hasPurpose "Spend" ;
  cardano:hasIndex 0 ;
  cardano:redeemerFor _:9ddfb80fc2d6d217b378088a19481e8440af576a06840b08d686aeefc91194f8_inputTxOutRef1 ;
  cardano:hasData _:9ddfb80fc2d6d217b378088a19481e8440af576a06840b08d686aeefc91194f8_redeemerData1 ;
  cardano:hasExUnits _:9ddfb80fc2d6d217b378088a19481e8440af576a06840b08d686aeefc91194f8_exUnits1 .
```

Its data node carries the typed field the blueprint gives the argument, and
the root of the plutus data tree:

```turtle
_:9ddfb80fc2d6d217b378088a19481e8440af576a06840b08d686aeefc91194f8_redeemerData1 a cardano:Datum ;
  cardano:hasHash <urn:cardano:id:DatumHash:fcaa61fb85676101d9e3398a484674e71c45c3fd41b492682f3b0054f4cf3273> ;
  :Go_amount 42 ;
  cardano:hasPlutusData _:9ddfb80fc2d6d217b378088a19481e8440af576a06840b08d686aeefc91194f8_plutusData_redeemerData1 .

<urn:cardano:id:DatumHash:fcaa61fb85676101d9e3398a484674e71c45c3fd41b492682f3b0054f4cf3273> a cardano:Identifier ;
  cardano:leafType "DatumHash" ;
  cardano:bytesHex "fcaa61fb85676101d9e3398a484674e71c45c3fd41b492682f3b0054f4cf3273" .
```

The tree is the one every datum carries (see
[Plutus data of a datum](plutus-data.md)): a constructor node, its field, the
value of the field.

```turtle
_:9ddfb80fc2d6d217b378088a19481e8440af576a06840b08d686aeefc91194f8_plutusData_redeemerData1 a cardano:PlutusConstr ;
  cardano:constrIndex 0 ;
  cardano:hasField _:9ddfb80fc2d6d217b378088a19481e8440af576a06840b08d686aeefc91194f8_plutusData_redeemerData1_f0 .

_:9ddfb80fc2d6d217b378088a19481e8440af576a06840b08d686aeefc91194f8_plutusData_redeemerData1_f0 cardano:fieldIndex 0 ;
  cardano:fieldValue _:9ddfb80fc2d6d217b378088a19481e8440af576a06840b08d686aeefc91194f8_plutusData_redeemerData1_f0v .

_:9ddfb80fc2d6d217b378088a19481e8440af576a06840b08d686aeefc91194f8_plutusData_redeemerData1_f0v a cardano:PlutusInteger ;
  cardano:integerValue 42 .
```

The execution budget is as it was:

```turtle
_:9ddfb80fc2d6d217b378088a19481e8440af576a06840b08d686aeefc91194f8_exUnits1 a cardano:ExUnits ;
  cardano:memoryUnits 0 ;
  cardano:cpuUnits 0 .
```

## What the data node carries besides the tree

`cardano:hasHash` and `cardano:hasPlutusData` are always there. The rest
depends on the blueprints given to the emitter and on the script the
redeemer is for:

| case | besides `cardano:hasHash` and the tree |
|---|---|
| no blueprint for the script | `cardano:hasRawBytes`, the bytes in hex |
| a blueprint decodes the argument | the typed field predicates of the blueprint; for a spend or mint redeemer no `cardano:hasRawBytes`, for a withdrawal or certificate redeemer, which no blueprint typed before, `cardano:hasRawBytes` as well |
| a blueprint is given and decoding fails | `cardano:hasRawBytes` and a `cardano:decodeError` literal |
| no node for the index (the body holds no item there) | the same as the three cases above, whichever applies; the redeemer has no `cardano:redeemerFor` edge |

The script of a redeemer is found from the item it drives: the payment
credential of the spent output, the minted policy, the credential of the
reward account, or the credential of the certificate. A blueprint therefore
types the redeemers of spending, minting, withdrawal and certificate scripts.
A proposal redeemer is not typed: the graph carries a guard script hash only
for a parameter change or treasury withdrawals proposal that names one
(`cardano:hasGuardPolicy` on its governance action node), and a blueprint is
not looked up by it by this change.
Of the voters, only a DRep script voter and a committee hot script voter carry
a script hash; a DRep key, committee hot key or pool voter carries none. This
change links vote and proposal redeemers but does not type them: they carry
the raw bytes and the tree.

Nothing a redeemer node carried before is removed: its purpose, its index, its
hash, its execution budget, its raw bytes or typed fields all stay. The edge
and the tree are added.
