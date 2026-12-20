# Spec — 124 asset class nodes carry their policy and asset name

Issue: https://github.com/lambdasistemi/cardano-ledger-rdf/issues/124. Class:
changes behaviour (new triples; nothing removed).

## Story

A rule set author writes "this mint, or this output, carries a token of policy
P", where the asset name is not known in advance (a digest). Today an asset class
is only the node `urn:cardano:id:AssetClass:<policy><name>`, and the rule subset
cannot split an IRI. After this change, the author joins the asset class to its
policy and to its asset name with two triple patterns.

## Requirements

- **policy-on-every-asset-class** — every asset-class node the graph emits (an
  output's assets, a resolved input's assets, the mint, and any other place an
  asset class appears) has one `cardano:hasPolicy` edge. The edge goes to the
  policy's identifier node `urn:cardano:id:Policy:<hash>`, the node a mint
  redeemer already links to (#123) and the node an overlay entity names with
  `cardano:hasIdentifier`. A rule joins an output's token to an overlay-named
  policy with no string function.
- **asset-name-on-every-asset-class** — every asset-class node has one
  `cardano:hasAssetName` edge to a node carrying `cardano:bytesHex`, the asset
  name's bytes in lowercase hex. The empty asset name has `""`. Two asset classes
  of one policy with different names give different values. A name that is a
  32-byte digest is emitted like any other.
- **policy-rule** — a rule test on a cardano-keri transaction (the issue's
  example, preprod 8ac52b0cf4d6419fe861b51e66000754a280cc4cda0ccd7de34f2d68dc3d0557,
  or another with a token under a deployment script) finds the output carrying a
  token of the deployment's policy, whatever its asset name. A control in which
  the token is under another policy makes the rule report. Provenance is
  recorded; when the CBOR is not in a repository, the test builds the
  transaction from recorded inputs.
- **nothing-removed** — every triple emitted today stays; existing goldens
  change only by added triples.
- **vocabulary-declared** — `cardano:hasPolicy` and `cardano:hasAssetName` are
  declared (they are). Any new term is declared with its own label and comment,
  checked on parsed triples.
- **docs** — the vocabulary docs show the two edges on one consistent example,
  the empty asset name included.

## Out of scope

An output's assets as one triple each (#125). Asset-name decoding (UTF-8 or
CIP-67 labels).
