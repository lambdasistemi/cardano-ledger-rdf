# Functions model

New exported signatures (names fixed; argument types at the level shown;
internal helpers are the owner's).

| id | name | arguments | result | constraints |
|---|---|---|---|---|
| fn-load | `loadRuleSetPackage` | `expected :: Maybe PackageIdentity`, `root :: FilePath` | `IO (Either PackageRefusal RuleSetPackage)` | reads only under `root`; refuses on identity mismatch when `expected` is given; no network |
| fn-compile | `compileRuleSetPackage` | `expected :: Maybe PackageIdentity`, the package's files as relative path ↦ bytes | `Either PackageRefusal RuleSetPackage` | pure; `loadRuleSetPackage` is the reader followed by this |
| fn-read-tree | `readPackageTree` (tx-rdf-rules) | `limit :: Int`, `root :: FilePath` | `IO (Either` reader refusal, map`)` | each reader refusal maps to its own `PackageRefusal` reason |
| fn-identity | `packageIdentity` | `root :: FilePath` | `IO (Either PackageRefusal PackageIdentity)` | the identity-listing rule exactly |
| fn-identity-pure | `identityOfListing` | `files :: [(FilePath, ByteString)]` | `PackageIdentity` | pure; order of the input list irrelevant |
| fn-identity-render | `renderPackageIdentity` / `parsePackageIdentity` | `PackageIdentity` / `Text` | `Text` / `Either Text PackageIdentity` | round-trip |
| fn-refusal-render | `renderPackageRefusal` | `PackageRefusal` | `Text` | one line, names file and reason |
| fn-examples | `checkPackageExamples` | `package :: RuleSetPackage` | `[ExampleOutcome]` | pure; one entry per rule × example |
| fn-examples-hold | `examplesHold` | `[ExampleOutcome]` | `Bool` | true iff every outcome is as expected |
| fn-vocab | `supportedVocabularies` | — | `[(Text, Text)]` (IRI, version) | the single declaration; in `Cardano.Tx.Graph.Emit.Vocab` |
