# Functions model (public surface of `Cardano.Tx.Shacl`; signatures only)

| ID | Name | Arguments | Result | Constraints |
|---|---|---|---|---|
| fn-load-dir | `loadShapesDirectory` | `limits :: Limits`, `dir :: FilePath` | `IO (Either Refusal ShapeSet)` | refuses missing, unreadable, empty (no `*.shacl.ttl`) directory and any refused file; reads only `*.shacl.ttl` in sorted order |
| fn-load-sources | `loadShapes` | `limits :: Limits`, `sources :: [(FilePath, ByteString)]` | `Either Refusal ShapeSet` | pure; empty list refuses |
| fn-read-graph | `readTurtleGraph` | `limits :: Limits`, `path :: FilePath`, `bytes :: ByteString` | `Either Refusal Graph` | pure; `path` used only in messages |
| fn-validate | `validate` | `limits :: Limits`, `shapes :: ShapeSet`, `graph :: Graph` | `Either Refusal Report` | pure; bound exhaustion is a refusal |
| fn-fails | `reportFails` | `threshold :: Severity`, `report :: Report` | `Bool` | Info never fails; Warning fails only at warning threshold |
| fn-render | `renderReport` | `report :: Report` | `ByteString` | empty when conforming; Turtle validation report otherwise |
| fn-default-limits | `defaultLimits` | — | `Limits` | named defaults documented |
| fn-typed-ns | typed-predicate namespace constant (S2, `tx-rdf-core`) | — | `Text` | equals the namespace used by corpus shapes and by `cq-rdf body`/`blueprint` |

Type names (`Limits`, `Refusal`, `ShapeSet`, `Graph`, `Report`, `Severity`)
are fixed; their constructors are the commit owner's.
