# Data model

## Asset-flow row (TSV, one per line, tab-separated, newline-terminated)

Fields in order:

| Field | Meaning |
|---|---|
| `kind` | `input`, `output`, `mint`, `withdrawal`, `fee` |
| `tx` | full 64-hex id of the selected transaction |
| `ref` | `input`: full out-ref `txid#index`; `output`: output index; `mint`: `-`; `withdrawal`: reward account; `fee`: `-` |
| `asset` | `ada`, or `<policy hex>.<asset name hex>` (full identity) |
| `label` | entity label of the asset when bound, else `-` |
| `quantity` | integer, or `<unresolved>` on an unresolved input row |
| `party` | `output`: destination address (bech32) plus `(<entity label>)` when bound; `input`: source address of a resolved input, or `<unresolved>`; `mint`: `<mint>`; `withdrawal`: account label or id; `fee`: `-` |
| `trust` | `input`: `resolved` or `unresolved`; every other kind: `body` |

Invariants: an input row never carries a destination; an output row never
names an input; an unresolved input row has exactly one row with quantity
`<unresolved>` and no asset value rows; row order is fee, inputs (body
order), outputs (index order), mints, withdrawals.

## Transaction selection

`selection` is a full 64-hex transaction id or absent. Absent is valid only
when the graph holds exactly one transaction. Refusals: no transaction,
several transactions and no selection (listing ids), selection absent from
the graph, selection not 64 lowercase hex.

## Positional blank-node scope

Positional labels take the prefix `<full txid>_`; content-addressed families
(`hash_`, `cred_`, address decomposition) stay unscoped as today.

## Package versions

Three Cabal files, each its own `version:`. Repository tag `v<main version>`.
Release notes and the annotated tag message carry one line per package
`<name> <version>`, the tag's commit hash, and the
`source-repository-package` stanza with `--sha256`.
