# Data — 122

Vocabulary proposal (final names may differ if they clash with an existing term; record any change in decisions.md):
- datum node `cardano:hasPlutusData` → value node.
- `cardano:PlutusConstr`: `cardano:constrIndex` xsd:integer; `cardano:hasField` → field node.
- field node: `cardano:fieldIndex` xsd:integer; `cardano:fieldValue` → value node.
- `cardano:PlutusInteger`: `cardano:integerValue` xsd:integer.
- `cardano:PlutusBytes`: `cardano:bytesHex` (existing property, same lexical form and datatype as on `hasTxId` nodes).
- `cardano:PlutusList`: `cardano:hasField` entries, as for a constructor.
- `cardano:PlutusMap`: `cardano:hasEntry` → entry node with `cardano:entryIndex`, `cardano:entryKey` → value node and `cardano:entryValue` → value node.
