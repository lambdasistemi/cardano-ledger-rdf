# tx-view

`tx-view` reads one canonical Turtle graph file and renders a named
packaged projection. It is the local, offline presentation step after
[`cq-rdf body`](cq-rdf.md#body) (or its deprecated
[`tx-graph`](tx-graph.md) compat alias) has emitted `.ttl`.

```bash
tx-view --graph lattice.ttl --view cli-tree
```

```text
tx-view - packaged-view dispatcher over canonical Turtle graphs

Usage: tx-view --graph FILE [--view NAME] [--tx TXID] [--out FILE]

Available options:
  --graph FILE   Canonical Turtle graph file (from cq-rdf body).
  --view NAME    Packaged view name. Default: "cli-tree".
  --tx TXID      Transaction asset-flow renders (64 hex digits).
                 Required when the graph holds more than one.
  --out FILE     Output destination. Default: stdout.
  -h,--help      Show the help text.
```

## Inputs

`--graph FILE` must point at a single `.ttl` file in the canonical Turtle
subset emitted by `cq-rdf body`. The command has no network access and
does not read CBOR, an overlay, or a directory of graphs.

The file may be a one-transaction graph or a merged lattice assembled by
concatenating `cq-rdf body` Turtle output. The `json-ld` and
`entity-occurrences` views project the parsed file as a whole. The
`cli-tree` text view renders the first `cardano:Transaction` subject found
by the current in-repo reader; for per-transaction presentation, run it
against individual `.ttl` files emitted with `cq-rdf body --out FILE`.
`asset-flow` renders the transaction named by `--tx`, and refuses a graph
with several transactions when none is named.

Use `--out FILE` to write the rendered bytes to a file instead of stdout:

```bash
tx-view --graph lattice.ttl --view json-ld --out lattice.jsonld
```

## Packaged Views

### cli-tree

Text tree for a transaction body: inputs, reference inputs, outputs,
assets, datum/reference-script details, minting, withdrawals,
certificates, proposals, collateral, and fee. This is the default view.

```bash
tx-view --graph tx.ttl --view cli-tree
```

### asset-flow

The value one transaction moves, one tab-separated row per movement:

```text
kind  tx  ref  asset  label  quantity  party  trust
```

```bash
tx-view --graph tx.ttl --view asset-flow
tx-view --graph lattice.ttl --view asset-flow --tx <txid>
```

| Column | Content |
|---|---|
| `kind` | `fee`, `donation`, `deposit`, `input`, `output`, `mint`, `withdrawal` or `refund`, in that order |
| `tx` | 64-hex id of the selected transaction |
| `ref` | input: `txid#index`; output: index; withdrawal: reward account; deposit and refund: what it is for (a certificate class such as `RegDeposit`, or `Proposal`); else `-` |
| `asset` | `ada` or `<policy hex>.<asset name hex>` |
| `label` | entity label of the asset, else `-` |
| `quantity` | integer; `<unresolved>` for an input with no entry; `<unknown>` for a deposit or refund whose amount the graph does not carry |
| `party` | output: address, with `(label)` when an entity declares its payment credential; input: source address; `<mint>`; withdrawal account; else `-` |
| `trust` | `body`, or for inputs `resolved` or `unresolved` |

Input values come from the UTxO map the operator supplied when the graph
was built, not from the signed body: those rows say `resolved`. An input
with no entry has one row marked `unresolved` and no value. The `donation` row
appears only when the transaction donates to the treasury (body field 22): it
is rendered like `fee`, with the donated lovelace as its quantity.

A `deposit` row is a deposit the transaction pays and a `refund` row a deposit it
takes back. Both are rendered like `fee`: asset `ada`, label and party `-`, trust
`body`; the `ref` names what the deposit is for and the quantity is the deposit the
graph carries for it, never one taken from protocol parameters. Deposits come from
stake, pool and DRep registration certificates (including the combined certificates
that register and delegate) and from proposals; refunds from stake and DRep
deregistration certificates. Certificates come before proposals, each in body order.
A deposit the graph does not carry is printed as `<unknown>`: a pool registration
(whether it pays a deposit depends on whether the pool is already registered, which
the transaction does not show) and an older registration or deregistration form with
no deposit field (`LegacyRegistration`, `LegacyDeregistration`). Such a row means the
rows cannot be balanced. A pool retirement refunds at the epoch boundary, not in the
transaction, so it has no row.

No row pairs an input with an output. A fact the graph does not carry is printed as `<unknown>`.

When every input is resolved and every deposit and refund amount is known, the rows
balance: inputs plus refunds plus withdrawals equal outputs plus fee plus donation
plus deposits, in lovelace. A transaction with a pool registration or an older
registration or deregistration form has a row with the quantity `<unknown>` and does
not balance in the rows. A transaction that
registers a stake credential (10 000 000 in; 6 800 000 out, 200 000 fee, 1 000 000
donation, 2 000 000 deposit):

```text
fee	82931dd7fc92de113ca0900d2aaf1d49ddd0d2ba9e6abd5994b8495a252b5bcf	-	ada	-	200000	-	body
donation	82931dd7fc92de113ca0900d2aaf1d49ddd0d2ba9e6abd5994b8495a252b5bcf	-	ada	-	1000000	-	body
deposit	82931dd7fc92de113ca0900d2aaf1d49ddd0d2ba9e6abd5994b8495a252b5bcf	RegDeposit	ada	-	2000000	-	body
input	82931dd7fc92de113ca0900d2aaf1d49ddd0d2ba9e6abd5994b8495a252b5bcf	0000000000000000000000000000000000000000000000000000000000000001#0	ada	-	10000000	addr1qx9aqvsf6gne2640jec828s25gzhk5wp2day8u24kf8mrs2v0zyuvk80fay35dx008p45ts0u6cdrv9g2maetq8jm8psznjcrz	resolved
output	82931dd7fc92de113ca0900d2aaf1d49ddd0d2ba9e6abd5994b8495a252b5bcf	0	ada	-	6800000	addr1qy5yrukx9ysjqqa79jrl6qkql7glhqwcnycjjqmdwk962j89fcz6lc7tj6k5yegw8zdnj7chytcfrr9fwlernl2etg2qdhrzz0	body
```

A transaction that deregisters it (5 000 000 in and the 2 000 000 refund pay for
6 800 000 out and 200 000 fee):

```text
fee	c7985253abce3539a429e668e292146b198738ee97d519fb373cd9ae9a96ebbb	-	ada	-	200000	-	body
input	c7985253abce3539a429e668e292146b198738ee97d519fb373cd9ae9a96ebbb	0000000000000000000000000000000000000000000000000000000000000001#0	ada	-	5000000	addr1qx9aqvsf6gne2640jec828s25gzhk5wp2day8u24kf8mrs2v0zyuvk80fay35dx008p45ts0u6cdrv9g2maetq8jm8psznjcrz	resolved
output	c7985253abce3539a429e668e292146b198738ee97d519fb373cd9ae9a96ebbb	0	ada	-	6800000	addr1qy5yrukx9ysjqqa79jrl6qkql7glhqwcnycjjqmdwk962j89fcz6lc7tj6k5yegw8zdnj7chytcfrr9fwlernl2etg2qdhrzz0	body
refund	c7985253abce3539a429e668e292146b198738ee97d519fb373cd9ae9a96ebbb	UnRegDeposit	ada	-	2000000	-	body
```

The view refuses, with one line on stderr and a non-zero exit: a graph with
no transaction; a graph with several and no `--tx` (the line names their
ids); an id the graph does not hold; and a `--tx` value that is not 64
lowercase hex digits. `--tx` with any other view is refused too.

### entity-occurrences

Tab-separated rows summarising operator-declared entities and the number
of explicit identifier leaf sites on each declaration.

```bash
tx-view --graph lattice.ttl --view entity-occurrences
```

### json-ld

Deterministic JSON-LD projection of the parsed Turtle graph, with the same
subjects, predicates, and objects represented under `@context` and
`@graph`.

```bash
tx-view --graph lattice.ttl --view json-ld
```

## Shipped SPARQL Contract

`views/no-stub-triples.rq` is shipped with the repository as a SPARQL
gate/query contract. It finds `cardano:Input` or `cardano:Output` subjects
that have only their `rdf:type` triple, which would indicate an emitted
stub. It is not a current `tx-view --view` name.

Run it directly with a SPARQL engine:

```bash
arq --data lattice.ttl --query views/no-stub-triples.rq
```

## Direct SPARQL

Packaged views are convenience projections. For custom analysis, query the
same Turtle graph directly:

```bash
arq --data lattice.ttl --query my.rq
```

This is the right path for questions that are not one of the packaged
`tx-view --view` names.
