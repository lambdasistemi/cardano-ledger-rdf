# Plan — 150

Two slices, one commit owner, in order. Neither edits `tx-rdf-core/src` or
`tx-rdf-rules/src`.

1. **conformance-suite** — the index, the invalid packages, the test that runs them. RED:
   the test executes the loader on the index and fails because reasons have no case; the
   packages then turn it green reason by reason.
2. **normative-page** — `docs/rule-set-package.md` rewritten as the specification, with tests
   that tie its refusal rows to the type and the index. RED: those tests fail on the
   present page (its reason list is typed by hand and three reasons are untested).

The branch contains `fix/109-root-link-trailing-slash` (pull request 164): the suite holds
the linked root spelled with a trailing slash.

Limits: a committed package stays small. The 16 MiB file, the named pipe and the file
without read permission are built by the test.
