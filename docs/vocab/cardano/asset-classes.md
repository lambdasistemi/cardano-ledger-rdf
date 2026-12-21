# Asset classes: their policy and their asset name

Every asset class node the transaction graph writes, `urn:cardano:id:AssetClass:<policy><name>`,
leads to the two things it is made of, so a rule can join a token to its policy or
to its asset name with triple patterns, without a string function on the IRI.

| edge | leads to | what the node carries |
|---|---|---|
| `cardano:hasPolicy` | the identifier node of the policy, `urn:cardano:id:Policy:<hash>` | `cardano:leafType "Policy"` and the policy hash as `cardano:bytesHex` |
| `cardano:hasAssetName` | the node of the asset name, `urn:cardano:id:AssetName:<policy><name>`, the same suffix as the asset class | the asset name's bytes as `cardano:bytesHex`, in lowercase hex |

Every asset class node a transaction carries has one of each. They are written
wherever the asset class node is written: the value of an output, of a resolved
input, of a resolved collateral input and of the collateral return, and the mint.
The policy node is the one a mint redeemer links to with `cardano:redeemerFor`, and
the one an overlay entity names with `cardano:hasIdentifier`, so one policy is one
node wherever it appears. The name node is named by the asset class alone, so the
graphs of two transactions that hold the same asset class name the same node, and
merged they still give the asset class one policy and one asset name.

The empty asset name has an empty `cardano:bytesHex`, `""`, and its own node. Two
asset classes of one policy with different names give different values, and a name
that is a 32-byte digest is written like any other name: 64 lowercase hex digits.
The name is not decoded: no UTF-8 reading and no CIP-67 label.

## An example

An output holds two asset classes of one policy: the empty asset name, and the
name `alpha`. The first asset class node, with its policy node and the node of
its empty name:

```turtle
<urn:cardano:id:AssetClass:11111111111111111111111111111111111111111111111111111111> a cardano:Identifier ;
  cardano:leafType "AssetClass" ;
  cardano:bytesHex "11111111111111111111111111111111111111111111111111111111" ;
  cardano:hasPolicy <urn:cardano:id:Policy:11111111111111111111111111111111111111111111111111111111> ;
  cardano:hasAssetName <urn:cardano:id:AssetName:11111111111111111111111111111111111111111111111111111111> .

<urn:cardano:id:Policy:11111111111111111111111111111111111111111111111111111111> a cardano:Identifier ;
  cardano:leafType "Policy" ;
  cardano:bytesHex "11111111111111111111111111111111111111111111111111111111" .

<urn:cardano:id:AssetName:11111111111111111111111111111111111111111111111111111111> cardano:bytesHex "" .
```

The second, of the same policy, whose name node carries `616c706861`, the bytes of
`alpha`:

```turtle
<urn:cardano:id:AssetClass:11111111111111111111111111111111111111111111111111111111616c706861> a cardano:Identifier ;
  cardano:leafType "AssetClass" ;
  cardano:bytesHex "11111111111111111111111111111111111111111111111111111111616c706861" ;
  cardano:hasPolicy <urn:cardano:id:Policy:11111111111111111111111111111111111111111111111111111111> ;
  cardano:hasAssetName <urn:cardano:id:AssetName:11111111111111111111111111111111111111111111111111111111616c706861> .

<urn:cardano:id:AssetName:11111111111111111111111111111111111111111111111111111111616c706861> cardano:bytesHex "616c706861" .
```

In the graph of the transaction the Turtle repeats the block of an asset class
node in each section that mentions it, as it does for every identifier; each of
those blocks holds the two edges, once.

## What a rule does with them

A rule that asks for an output carrying a token of a policy, whatever the asset
name, names the policy by its bytes:

```sparql
?output cardano:hasAsset ?entry .
?entry cardano:hasIdentifier ?class .
?class cardano:hasPolicy ?policy .
?policy cardano:bytesHex "11111111111111111111111111111111111111111111111111111111" .
```

and one that asks for an asset name adds `?class cardano:hasAssetName ?name .
?name cardano:bytesHex "616c706861" .`. The pattern reaches any asset of an
output by one triple, `cardano:hasAsset`, described in
[An output's assets](output-assets.md). The `attestation-token` package under
`test/fixtures/rule-set-packages/packages` holds a rule with examples that carry a
token whatever its name and controls whose token is under another policy; the
`attestation-among-assets` package finds the token among several assets of an
output.

## An overlay entity reaches the edges through the transaction

The edges belong to the transaction graph: it writes them on the asset classes the
transaction carries. An operator entity that names an asset class gets its
identifier node from the overlay, and the overlay's block for that IRI has no
edges of its own. In the joint graph of the multi-asset transfer, the overlay
writes the entity `usdm` and a block for its asset class:

```turtle
:usdm a cardano:Entity ;
  rdfs:label "usdm" ;
  cardano:hasIdentifier <urn:cardano:id:AssetClass:c48cbb3d5e57ed56e276bc45f99ab39abe94e6cd7ac39fb402da47ad5553444d> .

<urn:cardano:id:AssetClass:c48cbb3d5e57ed56e276bc45f99ab39abe94e6cd7ac39fb402da47ad5553444d> a cardano:Identifier ;
  cardano:leafType "AssetClass" ;
  cardano:bytesHex "c48cbb3d5e57ed56e276bc45f99ab39abe94e6cd7ac39fb402da47ad5553444d" .
```

and an output of the transaction holds that asset class, so the transaction's
block for the same IRI gives it the edges:

```turtle
<urn:cardano:id:AssetClass:c48cbb3d5e57ed56e276bc45f99ab39abe94e6cd7ac39fb402da47ad5553444d> a cardano:Identifier ;
  cardano:leafType "AssetClass" ;
  cardano:bytesHex "c48cbb3d5e57ed56e276bc45f99ab39abe94e6cd7ac39fb402da47ad5553444d" ;
  cardano:hasPolicy <urn:cardano:id:Policy:c48cbb3d5e57ed56e276bc45f99ab39abe94e6cd7ac39fb402da47ad> ;
  cardano:hasAssetName <urn:cardano:id:AssetName:c48cbb3d5e57ed56e276bc45f99ab39abe94e6cd7ac39fb402da47ad5553444d> .
```

A join that starts at the entity (`?entity cardano:hasIdentifier ?class .
?class cardano:hasPolicy ?policy .`) finds the policy when the transaction holds
the asset class, and finds nothing when the entity is read alone, or when the
transaction does not hold that asset class.
