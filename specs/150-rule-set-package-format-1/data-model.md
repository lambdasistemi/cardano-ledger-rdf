# Data — 150

## The index

One JSON object: `format` (the number 1), `cases`, `built`. Paths are relative to the
index's directory, with `/` separators.

A case has `name` (unique), `package`, optional `pin` (an identity given to the loader), and
exactly one outcome:

- `loads`: `{"identity": "sha256:…"}`
- `refused`: `{"reason": "<reason>", "file": "<path in the package>" | null}`, `null` for the root.

A built entry has `name`, `reason`, `file` and `build`, a sentence that says how to make it.

`<reason>` is the name in the page's refusal table, one for each constructor of
`RefusalReason`: malformed manifest, unknown format version, unsupported vocabulary,
unsupported construct, invalid content, missing file, path escaping the package,
symbolic link, special file, identity mismatch, undecodable example transaction,
unreadable file, limit exceeded, unrepresentable path.

Unknown fields, repeated names and a case with no outcome or two fail the reading.

## Cases

Valid: every directory of `packages/`, plus three new packages: one whose overlay names
identifiers by blank node and by IRI and uses every accepted leaf type; one whose overlay
has an identifier node that no entity references, under an IRI that is not the canonical
one; one that lists `typed-datums` and has no blueprint. The examples of
every valid package hold.

Refused, at least:

| reason | cases |
|---|---|
| malformed manifest | not JSON; not an object; unknown key; repeated key; missing key; bad name; empty version; unknown evidence name; repeated evidence name; `overlay` evidence without an overlay; script not 56 hex digits; one script with two blueprints; no rules; rule file without `.shacl.ttl`; rule listed twice; an empty example list |
| unknown format version | format 2 with keys format 1 does not know |
| unsupported vocabulary | an unknown version |
| unsupported construct | `sh:property`, `sh:targetNode`, `owl:imports`, `OPTIONAL`, `UNION`, a property path, a function call, `&&`, `FILTER EXISTS`, `COUNT`, a correlated subquery under `NOT EXISTS`, a total joined with a pattern |
| invalid content | rule not Turtle; shape without a target; overlay not Turtle; overlay with `owl:imports`; the four unsound references of the page; unknown leaf type; bytes of the wrong form, referenced and not; a blank-node property list; entity without a label; blueprint not CIP-57 |
| missing file | no manifest; a listed rule that is absent; the root a regular file |
| path escaping the package | a `..` segment; an absolute path; a path that names a directory; a path with a non-printable character; `rule-set.json` a directory |
| symbolic link | a link in the package; the root a link; the root a link with a trailing slash |
| identity mismatch | a valid package with another package's pin |
| undecodable example transaction | an example; a producer |
| limit exceeded | a rule nested past the depth limit |
| unrepresentable path | a file name with a tab |

Built: special file (a named pipe), unreadable file (no read permission), limit exceeded
(a file of 16 MiB and one byte), missing file (a root that does not exist).
