# Data model

| id | abstraction | fields / meaning | invariants |
|---|---|---|---|
| data-manifest | parsed `rule-set.json` | format (=1), name, version, vocabulary (iri, version), evidence (set of profile names), overlay (optional path), blueprints (script hash ↦ path), rules (list of rule entries) | every path satisfies relative-paths; rule files distinct; script hashes distinct; `overlay` evidence implies overlay present |
| data-rule-entry | one rule | rule file path; violating examples; satisfying examples | both example lists non-empty |
| data-example | one example | transaction file path; producer file paths | producers may be empty |
| data-evidence-profile | enumeration | `resolved-inputs`, `overlay`, `typed-datums` | names exactly as in the spec |
| data-vocabulary | IRI + version text | ontology IRI and its `owl:versionInfo` | supported iff in the emitter's declaration |
| data-identity | `sha256:<64 lowercase hex>` | SHA-256 of the canonical listing | equal listings ⇔ equal identities; rendered and parsed losslessly |
| data-package | compiled package | manifest, identity, per rule its compiled shapes, overlay (as the emitter consumes it), blueprints (as the emitter consumes them), decoded examples | exists only when every file loaded and compiled |
| data-refusal | refusal | file (package-relative path or the root) and a named reason with its details | one reason per refusal case of the spec; renders to one line naming file and reason |
| data-examples-report | per rule, per example | rule file, example file, expected (fires / silent), observed (fires / silent, or the evaluation refusal) | the package's examples hold iff every entry observed equals expected |
