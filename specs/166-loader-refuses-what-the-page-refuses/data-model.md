# Data

- A path in `PackageTree` is the text its UTF-8 bytes spell. A refused name that is not UTF-8
  keeps each undecodable byte as the lone surrogate U+DC00 + byte, and prints as
  `\x{dc..}`.
- Schema members read: `title`, `schema`, `$ref`, `anyOf`, `dataType`, `index`, `fields`,
  `items`, `keys`, `values`. Without effect: `description`, `$comment`. Any other is refused.
- `Blueprint` and `BlueprintSchema` do not change.
- Two written names are one overlay node when they resolve to one IRI. How a name was written
  is kept where the page asks for a form: an entity's subject is a prefixed name, a
  reference is a blank node or an IRI.
- The statements the entity checks read and the statements that join the graph are the same,
  each as often as it is written.

New conformance cases, at least: a name that is not UTF-8 (built); an unread keyword alone and
beside `dataType`; one in a definition; a missing definition; an import through `@base`; an
import with an escape; a leaf type with a language tag, and a second one that is an IRI, on an
unreferenced node; an entity typed through `@base` without a label; a second label after a
carriage return that ends a comment. Loading: a blueprint
with `description`, `$comment`, an untyped schema and a recursive definition; an overlay with
every kind of name character Turtle allows.
