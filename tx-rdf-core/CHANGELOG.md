# Revision history for tx-rdf-core

## Unreleased

- **Breaking.** An example with an unresolved input does not hold. When a rule
  set package lists `resolved-inputs` as evidence, the examples check
  (`checkPackageExamples`, `cq-rdf rules check`) no longer judges an example
  with an input or reference input that none of its producers resolves: it
  reports the example as failing and names each such input. A package whose
  examples spent placeholder inputs now fails the check; it loads as before,
  with the same identity, and the verdict on a transaction is unchanged. See
  `docs/rule-set-package.md`.
- A vocabulary version always gives the same graph. The new module
  `Cardano.Tx.Graph.Emit.Version` holds the versions the emitter writes;
  `emitVersion` writes the graph of the version it is given, `emit` and
  `emitWithDatums` that of the first one, and a rule set package is judged on
  the version its manifest names. A change to the graph now takes a new version;
  a wrong statement may still be corrected under the same one, announced here.
  No statement of `0.1.0-phaseA` changes with this. `cq-rdf overlay`, `body` and
  `blueprint`, and `tx-graph`, name the version they write on standard error and
  in their help. See `docs/vocab.md`.
- Breaking: `supportedVocabularies` moved from `Cardano.Tx.Graph.Emit.Vocab`
  to `Cardano.Tx.Graph.Emit.Version`. A caller changes its import.
- **Correction, breaking.** A constitutional-committee voter is typed
  `cardano:VoterCommitteeHot`. It was typed `cardano:VoterCommitteeCold`, which was
  false: a committee member votes with the hot credential, and the identifier beside
  the class always was the hot one (`CommitteeHotKey` or `CommitteeHotScript`).
  `cardano:VoterCommitteeCold` is gone from the emitter, the ontology and the
  exported vocabulary; a rule that names it has to name `cardano:VoterCommitteeHot`.
  The vocabulary version stays `0.1.0-phaseA`. No other statement changes.
- The ontology and `docs/vocab.md` say what `PaymentKey` means on a signer: a key
  hash that signs, whatever its role, which does not join with the same hash under
  another kind. Ontology sentences that promised otherwise (`hasRequiredSigner`) or
  said that a witness datum or script is the node of the body's datum or script are
  corrected: the hash identifier is shared, the nodes are not. No statement changes.
- A reference input carries its resolved output. A reference input whose output is
  supplied (the caller passes it to `emit`, or a rule set package example names its
  producer) and paid to a Shelley-era address gets `cardano:resolvedTo` to a
  `cardano:Output` node with the address node (its decomposition, `cardano:bech32` and
  `cardano:addressBytesHex`),
  `cardano:lovelace`, the assets and the datum, in the shape and by the same code as the
  output of a resolved spent input; the block carries no reference script, as a spent
  one does not. A rule reads a value in the inline datum of a configuration output
  read as a reference input with plain triple patterns, and compares it with an amount
  of the transaction. The nodes are named `resolvedReferenceInput<k>` and
  `resolvedReferenceInputDatum<k>`, so an output both spent and referenced has two
  whole blocks. A reference input whose output is not supplied, or is paid to a Byron address
  (which the graph cannot hold), stays unresolved: unchanged. No other triple changes:
  the golden graph `38-resolved-datum` gains the block of its reference input
  and the address node of that output. See
  `docs/vocab/cardano/reference-input-resolved.md` and the `configured-amount` package
  under `test/fixtures/rule-set-packages/packages`.
- An address node has `cardano:addressBytesHex`: the lowercase hex of the whole address
  as the ledger serialises it, the bytes its `cardano:bech32` encodes (the header byte,
  the payment credential and the stake part). Every address node has it, whether the
  address is that of an output, of a resolved input or of a collateral return, and the
  same address has the same literal wherever it appears. A rule compares it by equality
  with a `cardano:bytesHex` datum field that holds an address as a byte string, which the
  rule subset could not do by assembling the address from its parts. No other triple
  changes. See `docs/vocab/cardano/address-bytes.md` and the `refund-address` package
  under `test/fixtures/rule-set-packages/packages`.
- The output of a resolved input carries its datum. A spent output with an inline
  datum gets `cardano:hasDatum` to a `cardano:Datum` node in the shape of the datum
  of an output of the transaction: `cardano:hasHash`, the typed fields a blueprint
  gives or `cardano:hasRawBytes`, and the `cardano:hasPlutusData` tree. One with a
  datum hash gets `cardano:hasDatum` with `cardano:hasHash`, and the tree when the
  data is in the witness set of the transaction or in the new map of known datums;
  one with no datum is unchanged. `emitWithDatums` is `emit` with that map, and a
  rule set package example passes the witness datums of its producers (the new
  `exampleDatums` field of `PackageExample`). `projectBody` takes the same map. A graph
  with no resolved datum is byte for byte what it was. See
  `docs/vocab/cardano/resolved-datum.md`.
- Breaking, two exported signatures. `Cardano.Tx.Graph.Emit.Project.projectBody`
  takes a further argument, the known datums (`Map DataHash (Data ConwayEra)`),
  after the blueprints: a caller that has none passes `Map.empty`, or calls `emit`
  (unchanged) or `emitWithDatums`. `Cardano.Tx.RuleSet.PackageExample` has a
  further field, `exampleDatums`, last: a caller that builds one by position adds
  `Map.empty`, or builds it with record syntax and names the field.
- The asset-flow view shows the deposits a transaction pays and the deposits it
  takes back. A `deposit` row follows the `donation` row for each stake, pool and
  DRep registration certificate (including the combined certificates that register
  and delegate) and each proposal; a `refund` row follows the withdrawals for each
  stake and DRep deregistration certificate. Both are rendered like `fee`, with the
  certificate class (or `Proposal`) as `ref` and the deposit the graph carries as
  quantity, `<unknown>` when it carries none (a pool registration, an older
  registration or deregistration form). With every input resolved and every deposit and refund known, inputs plus
  refunds plus withdrawals equal outputs plus fee plus donation plus deposits;
  a pool registration or an older form has an `<unknown>` row and no balance. Rows
  of transactions without deposits are unchanged. See `docs/tx-view.md`.
- The overlay loader keeps every literal property of a Turtle entity: its
  predicate, its lexical form and its datatype or language tag reach the
  overlay that `cq-rdf overlay --in` writes, so a rule can match an entity by
  its `cardano:bech32`. Typed literals (`"7"^^xsd:integer`, a bare integer) and
  language tagged strings are read instead of refused, and `EntityDecl` has a
  new field, `entityLiterals`. The label and the identifiers are unchanged. See
  `docs/overlay-yaml.md`.
- An address whose stake reference is a pointer has one `cardano:hasStakePointer`
  edge to a `cardano:StakePointer` node carrying the pointer's slot, transaction
  index and certificate index as integers (`cardano:pointerSlot`,
  `cardano:pointerTransactionIndex`, `cardano:pointerCertificateIndex`). An address
  with a stake credential keeps `cardano:hasStakeCredential`, and one with no stake
  reference has neither edge, so "no stake reference" is the absence of both.
  `cardano:bech32` and every triple emitted before are unchanged. See
  `docs/vocab/cardano/stake-reference.md`.
- A value-bearing subject has one `cardano:hasAsset` edge to each asset entry of
  its `cardano:hasAssetValue` list (an output, the output of a resolved input, the
  collateral return): the same `cardano:Asset` node the list cell points at, with
  its asset class and quantity, so a rule matches an asset of an output with one
  triple pattern and no property path. A subject with no multi-asset value has
  none. The list and every triple emitted before are unchanged. See
  `docs/vocab/cardano/output-assets.md`.
- An asset class node leads to its policy and to its asset name: every
  `urn:cardano:id:AssetClass:...` node the emitter writes (the value of an
  output, a resolved input, a resolved collateral input, the collateral return,
  and the mint) has one `cardano:hasPolicy` edge to the identifier node of its
  policy, the node a mint redeemer links to, and one `cardano:hasAssetName`
  edge to the node `urn:cardano:id:AssetName:<policy><name>`, named by the asset
  class so graphs of different transactions agree on it, whose
  `cardano:bytesHex` is the asset name in lowercase hex, empty for the empty
  name. Triples emitted before are unchanged. See
  `docs/vocab/cardano/asset-classes.md`.
- A redeemer node leads to what it drives: `cardano:redeemerFor` reaches the
  output reference of the spent input, the withdrawal, certificate or
  proposal node, the identifier node of the minted policy, or the identifier
  node of the voter, by the redeemer's ledger index; no edge when the body
  holds nothing at that index. Withdrawal and certificate redeemers are typed
  by the blueprints of the script like spend and mint redeemers, and the data
  of every redeemer carries its plutus data tree. See
  `docs/vocab/cardano/redeemers.md`.
- Every datum node carries its plutus data as a tree: `cardano:hasPlutusData`
  leads to `cardano:PlutusConstr`, `PlutusInteger`, `PlutusBytes`,
  `PlutusList` and `PlutusMap` nodes, with explicit-index `cardano:hasField`
  and `cardano:hasEntry` nodes. Inline datums (including the collateral
  return's) and datums of the witness set are covered. The triples a datum
  node already carried (`cardano:hasRawBytes`, the typed fields of a blueprint
  decoding, or the decode error) are unchanged. See
  `docs/vocab/cardano/plutus-data.md`.
- The view reader reads the escapes of a string literal (`\t \b \n \r \f \" \' \\`), so a graph
  whose `cardano:decodeError` quotes a value is read instead of refused with
  `unexpected character: \`; the literal holds the unescaped text. An escape of any
  other character, or a literal that ends inside one, is refused with a message
  naming the escape ([#131](https://github.com/lambdasistemi/cardano-ledger-rdf/issues/131)).
- The asset-flow view renders a `donation` row, right after the `fee` row, when
  the transaction donates to the treasury (body field 22). It is rendered like
  `fee`; a transaction without a donation has no such row.
- Add `Cardano.Tx.RuleSet`: load a rule set package (version 1) from a
  directory, with its identity, its refusals and the check that every rule
  fires on its examples. See `docs/rule-set-package.md`.
- Add `supportedVocabularies` to `Cardano.Tx.Graph.Emit.Vocab`.
- The library now depends on `tx-rdf-rules`, which reads package directories;
  it has no direct dependency on `directory`, `filepath` or `unix`.

## 0.4.0.0

Initial split from `cardano-ledger-rdf`.
