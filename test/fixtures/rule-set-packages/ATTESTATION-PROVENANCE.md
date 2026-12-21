# Provenance of the attestation-token fixture package

`packages/attestation-token` holds a rule that finds an output carrying a
token of the attestation policy of the preprod registry of cardano-keri,
whatever the token's asset name, and five example transactions.

## What comes from cardano-keri

All from `docs/architecture/attestation-preprod-record.md` at commit
`58f1c63e` (`git -C /code/cardano-keri show 58f1c63e:docs/architecture/attestation-preprod-record.md`):

- The policy id of the published attestation policy,
  `ed40fe60b4437667784f3b56dd0681eb47595418c13b6dd9b659d3e6` (section 3,
  transaction `76fac9e6e4f52913e34ab4a576c5d2b92a2f92b356f533eb4388b18222b049ac`).
- The mint of one unit of the token
  `6cf0d34ae84fa344ee83226ce020009a39573eeb1b5f052f2055e410f1b523b7` at output 0
  (section 5, transaction
  `234151bf8a1f99584e7499ac9ee5cba899655d7d462556751084291d6fdbcc7e`): a
  32-byte name, the hash of the datum of its output.
- The script hash of the checkpoint register of the same registry,
  `0c16c12ce8ca60872cadd545d1282f07dc93b5d22a134e4425355734`
  (`deploy/preprod/m1-manifest.json`, `checkpoint.policyId`), used as the other
  policy of the control.

## What does not

- **The CBOR of none of these transactions is in a repository.** The issue
  names preprod transaction
  `8ac52b0cf4d6419fe861b51e66000754a280cc4cda0ccd7de34f2d68dc3d0557`; the
  record says it is the booking, which mints under three policies of the
  registry and holds no token of the attestation policy. The examples are built
  in this repository (`Fixtures.RuleSet.Transactions`) from the recorded
  values above: the policy, the token's name, one unit minted and paid to
  output 0. Their input ids and the datum of the real output are not the
  chain's: the examples carry no datum.
- **That the minted token belongs to the policy `ed40fe60…`** is read from the
  record's flow (the policy is published, then the token is minted with it),
  not from the CBOR of the mint.

## The examples

| example | token of output 0 | expected |
|---|---|---|
| `token-named-by-a-digest` | policy `ed40fe60…`, the 32-byte name of the record | silent |
| `token-with-a-short-name` | policy `ed40fe60…`, the name `attested` | silent |
| `token-with-the-empty-name` | policy `ed40fe60…`, the empty name | silent |
| `same-name-under-another-policy` | the register's policy, the name of the record | reported |
| `no-token` | none: lovelace only | reported |
