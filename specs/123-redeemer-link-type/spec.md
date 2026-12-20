# Spec — 123 redeemers linked to what they drive and typed by the package's blueprints

Issue: https://github.com/lambdasistemi/cardano-ledger-rdf/issues/123. Class:
changes behaviour (new triples; nothing removed).

## Story

A rule set author writes a rule about a redeemer: which input, policy,
withdrawal or certificate it drives, and what its fields say. Today a redeemer
node carries only `cardano:hasPurpose`, `cardano:hasIndex` and raw data. The
inputs and mint entries carry no matching index, and a redeemer of a script the
package's blueprints name is typed for some purposes only. After this change the
author follows one edge from the redeemer to what it drives and reads its fields
by name, as for a datum.

## Requirements

- **redeemer-linked** — every redeemer node has one edge to the node the graph
  emits for what it drives. For a spend redeemer, that is the spent input's
  output-reference node, the same node the transaction's input list uses. For a
  mint redeemer, it is the policy's shared identifier node
  (`urn:cardano:id:Policy:<hash>`): the graph has one mint node per policy and
  asset name, while the ledger's index counts policies. For a withdrawal redeemer, it is
  the withdrawal's node, and for a certificate redeemer, the certificate's node.
  For a vote redeemer, it is the voter's identifier node (the graph has one
  voter node per vote). For a proposal redeemer, it is the proposal's node. When the graph emits no node for that kind of item, the
  decision record names the gap and no edge is invented. The index the ledger
  uses (input order, policy order, and so on) is the one resolved, and a test
  shows it on a transaction where the sorted order differs from the order
  written in the body.
- **redeemer-typed-by-package** — a redeemer of a script that the package's
  blueprints name (`blueprints-by-script`, docs/rule-set-package.md) is typed by
  that blueprint's redeemer schema, as a datum is. This holds for the spend,
  mint, withdrawal and certificate purposes. The script hash comes from the spent
  input's payment credential, the policy id, the reward account's script
  credential or the certificate's script credential. A redeemer the blueprint
  does not decode keeps today's failure record. A withdrawal or certificate
  redeemer, untyped before, keeps its `cardano:hasRawBytes` beside the typed
  fields (nothing-removed). Spend and mint redeemers keep today's behaviour.
- **redeemer-structure** — every redeemer data node carries its plutus data
  structure (`cardano:hasPlutusData`, the tree #122 added for datums), whether
  or not a blueprint types it.
- **advance-rule** — on a cardano-keri advance (the `checkpoint_register`
  validator's `Advance { payee_output_index, bond, successor_index }` spend
  redeemer; issue example: preprod transaction
  8ac52b0cf4d6419fe861b51e66000754a280cc4cda0ccd7de34f2d68dc3d0557), a rule
  test reads `payee_output_index` and `bond` from the redeemer of the spent
  register input. It reaches that redeemer from the input by the new edge and
  joins the index to the transaction's output at that index. A control in which
  the redeemer names another index makes the rule report. Provenance of the
  transaction and the blueprint is recorded; when the transaction's CBOR is not
  in a repository, the test builds it from recorded inputs, as #122 did.
- **nothing-removed** — every triple a redeemer node, a datum node or an input
  carries today is still there; existing goldens change only by added triples.
- **vocabulary-declared** — each new term is declared in the vocabulary with its
  own label and comment, checked on parsed triples.
- **docs** — the vocabulary docs show the redeemer edge and the typed fields on
  one consistent example, and state what is emitted in each case: no blueprint,
  decoded, failed, and no node to link.

## Out of scope

Certificate deposits and refunds (#134). Script-context reconstruction beyond the
link. Any change to cwt.
