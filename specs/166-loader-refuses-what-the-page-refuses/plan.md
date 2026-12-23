# Plan

Three slices, in the order 165, 166, 167. Each is one commit in the pull request, with its
tests, conformance cases and page edits.

1. **file-names**: read the directory with the byte interface of `unix`, already a
   dependency. The program writes package text as UTF-8 bytes. Tests start the built
   `cq-rdf` once per locale; the unit check of CI runs them.
2. **blueprint-schemas**: one schema parser with two policies. The package loader uses the one
   that refuses what it does not read, then resolves every reference.
3. **overlay-names**: the entity reader resolves escapes, `@base` and prefixes with the function
   the graph reader uses, and compares nodes by resolved name. The imports check also looks
   at the resolved statements.

Based on 17edf3b (pull request 168, which contains 164). Both merge first.
