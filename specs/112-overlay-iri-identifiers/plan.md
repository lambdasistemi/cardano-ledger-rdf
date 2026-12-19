# Plan: overlay IRI identifiers (#112)

## Strategy

One bisect-safe slice, `overlay-iri-identifiers`, topology OWNER.

The Turtle overlay parser (`tx-rdf-core`, `Rules/Load/Parse/Turtle.hs`) is the
single loader behind the package overlay (`RuleSet/Overlay.compileOverlay`) and
the `cq-rdf overlay` / `tx-graph --rules` paths. The fix belongs there: an
identifier reference is a node (blank node or IRI), resolved against the subject
of the same node; every other object kind is refused by name. The canonical-IRI
refusal is a parser-level check so every path inherits it. `compileOverlay`
already maps blank identifier nodes to the canonical IRI; for an IRI identifier
node it keeps the node, which equals that IRI once the parser refused any other.

## Constraints

- Owned surface: `tx-rdf-core/src/Cardano/Tx/Graph/Rules/Load/**`,
  `tx-rdf-core/src/Cardano/Tx/RuleSet/Overlay.hs`, the overlay section of
  `docs/rule-set-package.md`, tests under `test/` and their fixtures (plus the
  `cardano-ledger-rdf.cabal` test-suite stanza only if a new spec module or
  fixture directory needs listing).
- Forbidden: `tx-rdf-rules/**`, `docs/cq-rdf.md` (lane #113), the emitter,
  package format, other repositories.
- Blank-node refusal messages stay byte-identical.

## Live boundary

The package loader reads files from disk; the epic fixture package is copied
into `test/fixtures/rule-set-packages/packages/` with its overlay in IRI form,
with a provenance note (source path and sha256 of the copied files), and checked
by the unit suite, which the hosted `CI unit` job runs.

## Slices

1. `overlay-iri-identifiers` — RED bundle (all requirements), then the fix and
   docs; one squashed `fix:` commit on top of the planning commit.
