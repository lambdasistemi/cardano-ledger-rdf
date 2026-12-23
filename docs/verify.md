# Judging a transaction before signing

`cq-rdf verify` answers one question for the person about to sign: **is this
transaction what its owners approved, and nothing else?**

!!! warning "Experimental"
    The vocabulary (`https://example.test/…`), the layout of a definition and
    the text the owners sign can still change. The design and its evidence are
    in `specs/transaction-definitions/` of the repository.

## Who gives what

| Input | What it is | Trusted? |
|---|---|---|
| `--definition` | the rules of one kind of transaction, for example a treasury disbursement | **yes**, by its identity |
| `--context` | the facts the rules rely on: the treasury's addresses, its scripts, where its owners are recorded | **yes**, by its identity |
| `--intent` | the terms: who is paid, how much, until when | no: it counts only with the owners' signatures |
| `--approval` | one owner's signature of the intent | no: it is checked |
| `--witness` | the proposer's account of what each part of the transaction is for | no: the rules check it |
| `--tx`, `--producer` | the transaction, and the ones that produced its inputs and reference inputs | no: the transaction ids tie them together |

```mermaid
flowchart LR
    W[witness] --> A{claims only?}
    A --> I{intent: its own<br/>terms, all of them?}
    I --> S{approved for this<br/>definition and context,<br/>signatures valid?}
    S --> G[graph made from<br/>the transaction]
    G --> R{rules}
    R -->|follows| Y[accept: exit 0]
    A -->|no| N[refuse: exit 1]
    I -->|no| N
    S -->|no| N
    R -->|breaks one| N
```

**Take the two identities from someone you trust, not from the proposer.**
Whoever chooses the context chooses who the owners are: with a context of
their own, a stranger can approve their own payment. For the same reason both
identities are required.

## Reading the answer

| Exit status | Meaning | Output |
|---|---|---|
| `0` | accept | `accept`, the transaction id, the two identities, the keys that signed the intent |
| `1` | refuse | `refuse:` and the reasons |
| `2` | no verdict: a file is missing or unreadable, a producer was not given, an identity differs | the reason, on stderr |

Only `0` means the transaction may be signed. Compare the transaction id it
prints with the one your wallet shows.

## What it does not check

- **Redeemers can change after you sign.** A signature covers the redeemers
  through a hash that also covers the network's cost models, which this
  command does not have. What is paid, minted and withdrawn is in the body,
  which the signature does cover.
- **Validity.** Whether the ledger accepts the transaction is for the node.
- **That an owner understood what they signed.** The signature is over a hash
  of the intent; show owners the intent itself.

## A definition

```text
definition/
├── witness-closure/*.shacl.ttl   what a witness may say, judged alone
├── intent-closure/*.shacl.ttl    what an intent must say, judged alone
├── rules/*.shacl.ttl             the rules, judged on everything together
└── facts/*.ttl                   facts that belong to the rules
```

A file anywhere else is an error. A context is a directory of `*.ttl` files.
The identity of either is computed as for a
[rule set package](rule-set-package.md#reproducing-an-identity). A complete
example, with two transactions, is `test/fixtures/definitions/amaru-disburse`.

## An intent and its approvals

An intent is a file of N-Triples without blank nodes: one statement a line,
the lines sorted by their bytes, none repeated. It names the network and the
identities of the definition and the context it was approved for. An edit to
either needs new approvals.

An owner approves it with a CIP-30 `signData` signature over the text

```text
cardano-transaction-intent-approval:v1:sha256:<SHA-256 of the file, in hex>
```

and an approval is the JSON object `signData` returns, with `signature` and
`key`.

The options are listed under [`cq-rdf verify`](cq-rdf.md#verify).
