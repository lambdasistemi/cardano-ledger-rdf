# Plan — 171, 172

Three commits that change behaviour, each building and passing on its own:
the correction, #171, #172.

## Modules

| module | responsibility | change |
|---|---|---|
| `Cardano.Tx.Graph.Emit.Version` (new, exposed) | what a vocabulary version is; the supported ones; the emitter that takes one | depends on `Emit.Project` and `Emit.Witness`; nothing below it knows versions |
| `Cardano.Tx.Graph.Emit.Vocab` | the terms | gives up `supportedVocabularies` to the module above |
| `Cardano.Tx.Graph.Emit` | the public surface | re-exports the version type, the list and `emitVersion`; `emit` and `emitWithDatums` are the first version |
| `Cardano.Tx.RuleSet` (`Compile`, `Types`, `Examples`) | packages | the loader finds the version by the manifest's pair and keeps it in the package |
| `app/tx-graph/Main.hs` | the commands | the version line and the help |
| `Fixtures.VocabularyGraphs` (new, test support) | recorded inputs and graphs, the comparison | reads and writes `test/fixtures/vocabulary-versions/<version>/<case>/` |

## Data

- `VocabularyVersion`: `versionOntology :: Text`, `versionName :: Text`,
  `versionStatements :: EmitterInput -> [BodySection]`.
- `EmitterInput`: `inputTransaction`, `inputResolved`, `inputDatums`,
  `inputEntities`, `inputBlueprints`; the types `emitWithDatums` takes now.
- `RuleSetPackage` gains `packageGraphVersion :: VocabularyVersion`.
  `packageVocabulary` stays a pair and equals that version's pair.
- A recorded case: the transaction, the resolved outputs, the known datums and
  the blueprints as bytes, and `graph.nt`, one statement a line, sorted.

## Functions

- `supportedVersions :: [VocabularyVersion]`;
  `supportedVocabularies :: [(Text, Text)]`, derived from it.
- `emitVersion :: VocabularyVersion -> Map DataHash (Data ConwayEra) -> ConwayTx -> ResolvedUTxO -> [EntityDecl] -> [(ScriptHash, Blueprint, Text)] -> Either EmitError EmittedGraph`
- `emit`, `emitWithDatums`: signatures unchanged, fixed at `0.1.0-phaseA`; their
  documentation says so and points to the next one.
- `emitForPackage :: RuleSetPackage -> Map DataHash (Data ConwayEra) -> ConwayTx -> ResolvedUTxO -> Either EmitError EmittedGraph`,
  exported by `Cardano.Tx.RuleSet`: the package's version and blueprints. The
  examples check uses it.
- `compileRuleSetPackageWith :: [VocabularyVersion] -> Maybe PackageIdentity -> PackageTree -> Either PackageRefusal RuleSetPackage`;
  `compileRuleSetPackage` is that with `supportedVersions`.

## Proof

- The comparison is tried on a recorded graph with one statement added, one
  removed and one changed, and on one with its blank nodes renamed and its
  lines shuffled. The first three fail and the last passes.
- The version tests are red against an emitter that accepts a version and
  ignores it, and against a loader that finds the version and judges on the
  first.
- The emitter's source is measured once with program coverage over the recorded
  cases. Each statement-writing expression not reached gets a case, or a line in
  the pull request with its reason.
