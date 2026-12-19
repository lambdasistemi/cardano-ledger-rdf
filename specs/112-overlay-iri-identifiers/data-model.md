# Data model (#112)

## Identifier reference

The object of a `cardano:hasIdentifier` triple of a `cardano:Entity` subject.

| form | accepted | resolves to |
|---|---|---|
| blank node `_:n` | yes | the subject `_:n` |
| IRI reference `<i>` | yes | the subject `<i>` |
| prefixed name, string, integer | no — refused naming the object | — |

State invariants of a resolved reference's subject (both forms):

- typed `cardano:Identifier`;
- exactly one `cardano:leafType` string literal, one of the known leaf types;
- exactly one `cardano:bytesHex` string literal;
- IRI form only: the IRI equals `urn:cardano:id:<leafType>:<bytesHex>`.

`EntityIdentifier` (existing type) is unchanged: a resolved reference of either
form yields `EntityIdentifier leafType bytesHex`.
