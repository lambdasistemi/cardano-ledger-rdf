# Provenance of the stake-reference fixture package

`packages/stake-reference` holds a rule that an output at the state script of the
preprod registry of cardano-keri has no stake reference, and nine example
transactions. The same addresses are the ones of the emitter specification
(`Cardano.Tx.Graph.Emit.StakePointerFixtures`).

## What comes from cardano-keri

At commit `58f1c63e`:

- The state script hash, `f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a`
  (`git -C /code/cardano-keri show 58f1c63e:docs/architecture/registry-identities.md`,
  the table of the registry's identities). The rule names the script by this hash
  and not by a whole address.
- The checkpoint register,
  `0c16c12ce8ca60872cadd545d1282f07dc93b5d22a134e4425355734`
  (`deploy/preprod/m1-manifest.json`, `checkpoint.policyId`), used as the other
  script, to pay a pointer address that the rule does not name.
- The statement of the gap this closes, in `docs/user/signer-rules.md`: the output
  at a registry script is judged by its payment credential, and the graph reads a
  pointer stake reference and no stake reference alike, so the payment rule cannot
  tell them apart (the row "the stake reference of an output at a registry script").

## What does not

- **No pointer address of the registry is recorded.** cardano-keri has no
  transaction that pays the state script with a pointer; the examples are built in
  this repository (`Fixtures.RuleSet.Transactions`), and the bytes of every address
  come from the ledger's serialisation of the address built here. The numbers of
  the pointers are chosen: `(2498243, 27, 3)`, `(2498243, 27, 4)` and
  `(70000, 5, 11)`, none with two equal numbers, so a transposition is visible; the
  slot of the first two does not fit in one byte or two.
- **The stake credentials are not those of any registry address.** The fact policy
  hash (`af4e57a8…`) is used as a key hash and the change policy hash (`d68e7877…`)
  as a script hash, both from `registry-identities.md`. The rule does not read
  them: it asks only whether the address has a stake credential edge.
- **The two key examples are built, not recorded:** a payment key whose hash is the 28 bytes
  of the state script. A key and a script are different credentials with the same bytes; the
  rule must name the script by its kind and its bytes.
- The inputs of the transactions are stubs; the rule reads only the outputs.

## The examples

| example | the outputs | expected |
|---|---|---|
| `no-stake-reference` | state script, no stake reference; a key output | silent |
| `pointer-at-another-script` | state script, none; checkpoint register, pointer `(2498243, 27, 3)` | silent |
| `pointer-stake-reference` | state script, pointer `(2498243, 27, 3)`; a key output | reported |
| `another-pointer` | state script, pointer `(70000, 5, 11)` | reported |
| `pointer-among-outputs` | state script, none; state script, pointer `(2498243, 27, 4)` | reported |
| `key-stake-credential` | state script, key stake credential | reported |
| `script-stake-credential` | state script, script stake credential | reported |
| `key-with-the-script-bytes-and-a-stake-credential` | a payment key whose hash has the bytes of the state script, with a key stake credential | silent |
| `key-with-the-script-bytes-and-a-pointer` | the same key, with the pointer `(2498243, 27, 3)` | silent |
