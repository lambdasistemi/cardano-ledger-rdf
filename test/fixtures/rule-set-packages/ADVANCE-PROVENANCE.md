# Provenance of the register-advance fixture package

`packages/register-advance` holds a rule about an advance of the
`checkpoint_register` validator of cardano-keri, and six example transactions.

## What comes from cardano-keri

- The validator and its spend redeemer
  `Advance { payee_output_index, bond, successor_index }` with
  `bond = Keep | Deposit { signatures }`: `onchain/validators/checkpoint_register.ak`
  at commit `58f1c63e` (`git -C /code/cardano-keri show 58f1c63e:onchain/validators/checkpoint_register.ak`).
  Constructor indices are those of the source: `Advance` 0, `Convict` 1,
  `Retired` 2, `Freeze` 3, `TopUp` 4, `Release` 5, `Suspend` 6, `Settle` 7,
  `RefuteEarlier` 8; `Keep` 0, `Deposit` 1.
- The script hash of the validator on preprod,
  `0c16c12ce8ca60872cadd545d1282f07dc93b5d22a134e4425355734`
  (`deploy/preprod/m1-manifest.json`, `checkpoint.policyId`, same commit).

## What does not

- **The blueprint is written here.** `onchain/plutus.json` is not tracked
  (`.gitignore` of cardano-keri). The copy in the working tree of
  `/code/cardano-keri` is an older build (9 July 2026, sha256
  `32e1f5c7a0194b7147b4792c413e9c4f72516aec47cc49de0a22e032c05dcb51`) with no
  `checkpoint_register` validator. `deploy/preprod/m1-manifest.json` records the
  sha256 of the deployed blueprint, `14ee3f3d5d9617a5cdd13f885477d5ec132d0567e56ea118d1927c7528e587df`,
  but the file is in no repository. `blueprints/checkpoint-register.cip57.json`
  therefore holds only the spend redeemer, with the field titles and
  constructor indices of the source.
- **The transaction named in the issue is not an advance.** Issue 123 cites
  preprod transaction `8ac52b0cf4d6419fe861b51e66000754a280cc4cda0ccd7de34f2d68dc3d0557`;
  `docs/architecture/attestation-preprod-record.md` says that transaction is the
  booking: it spends only wallet outputs and no script output. The advance of
  that record is `7798182a7b8389dd0963dc4a7929516b8ed0635fe4bc43f0bdb4ebca7f3d8d2d`.
  The CBOR of neither transaction is in a repository.
- The example transactions are built in this repository
  (`Fixtures.RuleSet.Transactions`): a producer whose first output is at the
  register script address, a producer of the wallet input each advance also
  spends, and advances that spend the register output with an `Advance` or a
  `Convict` redeemer. Their input ids are those of the builders, not the
  chain's.
- The premium (`1000000` lovelace) in the rule is the example registry's
  parameter, not a value read from the chain.

## The examples

| example | redeemer | expected |
|---|---|---|
| `keep-pays-the-payee` | `Advance 1 Keep 0`; output 1 pays 2 ada | silent |
| `deposit-needs-no-payee` | `Advance 9 Deposit 0`: the payee is not read when the bond is deposited | silent |
| `convict-is-not-an-advance` | `Convict`: the rule does not apply | silent |
| `keep-names-the-successor` | `Advance 0 Keep 0`: the payee index is the successor's | reported |
| `keep-names-a-missing-index` | `Advance 9 Keep 0`: no output 9 | reported |
| `keep-pays-less-than-the-premium` | `Advance 1 Keep 0`; output 1 pays 0.5 ada | reported |
