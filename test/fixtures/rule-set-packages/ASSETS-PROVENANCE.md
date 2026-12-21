# Provenance of the attestation-among-assets fixture package

`packages/attestation-among-assets` holds a rule that finds an output holding a
token of the attestation policy of the preprod registry of cardano-keri among
several other assets, with one triple pattern from the output to its asset
entry, and four example transactions.

## What comes from cardano-keri

From `docs/architecture/attestation-preprod-record.md` at commit `58f1c63e`
(`git -C /code/cardano-keri show 58f1c63e:docs/architecture/attestation-preprod-record.md`):

- The transaction that creates the registry,
  `0359540cd9617cc65ae3d60c47fbb2df308032aafe97f28579e012c27e6c1f22` (section 1,
  the example of issue 125), and the state token of the registry,
  `f2eda709…` `.` `ebec1270f96a9fc7295c6c57f6f44456c7db1427f0f677b7fb84ac4b0a201a53`.
- The policy id of the published attestation policy,
  `ed40fe60b4437667784f3b56dd0681eb47595418c13b6dd9b659d3e6` (section 3), and the
  name of the token minted under it,
  `6cf0d34ae84fa344ee83226ce020009a39573eeb1b5f052f2055e410f1b523b7` (section 5).

From `docs/architecture/registry-identities.md` at the same commit: the fact
policy `af4e57a8c1e04310655ecb3129aab7e1b4dd099da5a2793bd312f248` and the change
policy `d68e7877bcd55715258be8f2eb65fc9ca1e6f2ceb98d530e928055a8`. From
`deploy/preprod/m1-manifest.json` (`checkpoint.policyId`): the checkpoint register
`0c16c12ce8ca60872cadd545d1282f07dc93b5d22a134e4425355734`, used as the other
policy of the controls.

## What does not

- **The CBOR of the registry creation is in no repository.** The record names the
  transaction by its id, block and slot, not by its outputs. The examples are
  built in this repository (`Fixtures.RuleSet.Transactions`) from the recorded
  policies and names. They have the shape the issue asks about, an output at the
  registry's state script holding several assets, one of them the attestation
  token, and not the chain's inputs, values or datums.
- **The names of the fact and change tokens** (`fact`, `change`) and the name
  `checkpoint` under the checkpoint register are not recorded; the examples give
  them these names. The rule does not read them.
- **That the registry creation holds an attestation token** is not read from the
  record: the record shows the token minted by a later transaction. The examples
  show the shape, an output holding the token among several assets, with the
  token minted in the same transaction.

## The examples

By policy, the order in which the ledger lists an output's assets, the token of
the attestation policy (`ed40fe60…`) comes after the fact (`af4e57a8…`) and
change (`d68e7877…`) tokens and before the state token (`f2eda709…`), so it is
neither the first entry of the list nor the last.

| example | the assets of its outputs | expected |
|---|---|---|
| `token-among-three-other-assets` | output 0: state, fact, change and the attestation token | silent |
| `token-in-the-second-output` | output 0: state, fact, change; output 1: the attestation token and a token of the checkpoint register | silent |
| `token-missing-from-the-output` | output 0: state, fact, change | reported |
| `same-name-under-another-policy` | output 0: state, fact, change and the attestation token's name under the checkpoint register | reported |
