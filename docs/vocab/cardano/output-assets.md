# An output's assets: a list, and one edge per asset

An output that holds assets other than lovelace has its assets as an `rdf:List`
behind `cardano:hasAssetValue`: a list cell for each asset, each cell leading to a
`cardano:Asset` entry that carries the asset's class (`cardano:hasIdentifier`) and
its `cardano:quantity`. The same output also has one `cardano:hasAsset` edge to
each of those entries. They are the same nodes: the node a list cell leads to with
`rdf:first` is the node the edge leads to.

| edge | from | to |
|---|---|---|
| `cardano:hasAssetValue` | a value-bearing subject: an output, the output of a resolved input, the collateral return | the head of the list of its assets |
| `cardano:hasAsset` | the same subject | one `cardano:Asset` entry of that list; one edge per entry |

Lovelace is not an entry: it is the subject's `cardano:lovelace`. A subject that
holds only lovelace has no `cardano:hasAssetValue` and no `cardano:hasAsset`. The
list and everything written before the edges stay as they were; the edges are
added.

## An example

An output holds two assets, one under each of two policies: three units of `alpha`
under the first, five units of the empty asset name under the second. The output
has the list's head and the two edges:

```turtle
<urn:cardano:utxo:759ca288add0d48e0a7e84522c7febeb5139082d9799369979be206896cfd455:0> a cardano:Output ;
  cardano:hasIndex 0 ;
  cardano:atAddress _:7009090909090909090909090909090909090909090909090909090909Addr ;
  cardano:lovelace 2000000 ;
  cardano:hasAssetValue _:759ca288add0d48e0a7e84522c7febeb5139082d9799369979be206896cfd455_outputMultiAsset1 ;
  cardano:hasAsset _:759ca288add0d48e0a7e84522c7febeb5139082d9799369979be206896cfd455_assetEntry_output1_1 ;
  cardano:hasAsset _:759ca288add0d48e0a7e84522c7febeb5139082d9799369979be206896cfd455_assetEntry_output1_2 .
```

The first cell of the list leads to the first entry, the one the first edge leads
to:

```turtle
_:759ca288add0d48e0a7e84522c7febeb5139082d9799369979be206896cfd455_outputMultiAsset1 rdf:first _:759ca288add0d48e0a7e84522c7febeb5139082d9799369979be206896cfd455_assetEntry_output1_1 ;
  rdf:rest _:759ca288add0d48e0a7e84522c7febeb5139082d9799369979be206896cfd455_outputMultiAsset1_tail1 .

_:759ca288add0d48e0a7e84522c7febeb5139082d9799369979be206896cfd455_assetEntry_output1_1 a cardano:Asset ;
  cardano:hasIdentifier <urn:cardano:id:AssetClass:11111111111111111111111111111111111111111111111111111111616c706861> ;
  cardano:quantity 3 .
```

and the second cell, the last, leads to the second entry:

```turtle
_:759ca288add0d48e0a7e84522c7febeb5139082d9799369979be206896cfd455_outputMultiAsset1_tail1 rdf:first _:759ca288add0d48e0a7e84522c7febeb5139082d9799369979be206896cfd455_assetEntry_output1_2 ;
  rdf:rest rdf:nil .

_:759ca288add0d48e0a7e84522c7febeb5139082d9799369979be206896cfd455_assetEntry_output1_2 a cardano:Asset ;
  cardano:hasIdentifier <urn:cardano:id:AssetClass:12121212121212121212121212121212121212121212121212121212> ;
  cardano:quantity 5 .
```

The asset class nodes the entries lead to are described in
[Asset classes](asset-classes.md).

## What a rule does with them

A rule that asks for an output holding a token of a policy, among any number of
other assets, matches one triple from the output to the entry, then the entry's
asset class and its policy:

```sparql
?output cardano:hasAsset ?entry .
?entry cardano:hasIdentifier ?class .
?class cardano:hasPolicy ?policy .
?policy cardano:bytesHex "11111111111111111111111111111111111111111111111111111111" .
```

Before the edges, a rule could reach an entry of the list at a known position by a
join of fixed length: `?output cardano:hasAssetValue ?assets . ?assets rdf:first
?entry .` for the first, with `?assets rdf:rest ?rest . ?rest rdf:first ?entry .`
for the second, and so on. "Some entry, at any position" needs a property path
(`rdf:rest*/rdf:first`), which the rule subset refuses. With one edge per entry,
that membership is one triple pattern. The `attestation-among-assets` package under
`test/fixtures/rule-set-packages/packages` holds such a rule, with examples of a
registry creation that holds the token of the attestation policy among three other
assets, and controls where it does not.

A quantity is read the same way: `?entry cardano:quantity ?quantity .`
