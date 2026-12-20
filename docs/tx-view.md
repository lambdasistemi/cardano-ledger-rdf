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
| `kind` | `fee`, `donation`, `input`, `output`, `mint` or `withdrawal`, in that order |
| `tx` | 64-hex id of the selected transaction |
| `ref` | input: `txid#index`; output: index; withdrawal: reward account; else `-` |
| `asset` | `ada` or `<policy hex>.<asset name hex>` |
| `label` | entity label of the asset, else `-` |
| `quantity` | integer, or `<unresolved>` |
| `party` | output: address, with `(label)` when an entity declares its payment credential; input: source address; `<mint>`; withdrawal account; else `-` |
| `trust` | `body`, or for inputs `resolved` or `unresolved` |

Input values come from the UTxO map the operator supplied when the graph
was built, not from the signed body: those rows say `resolved`. An input
with no entry has one row marked `unresolved` and no value. The `donation` row
appears only when the transaction donates to the treasury (body field 22): it
is rendered like `fee`, with the donated lovelace as its quantity. When every
input is resolved, the inputs and withdrawals equal the outputs plus the fee
plus the donation; an input with no entry has only its `<unresolved>` row, so
the rows of such a transaction do not balance. No row pairs an input
with an output. A fact the graph does not carry is printed as `<unknown>`.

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
