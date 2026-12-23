# Spec — 109 a package root that is a symbolic link is refused however it is spelled

Issue: https://github.com/lambdasistemi/cardano-ledger-rdf/issues/109. Class:
changes behaviour (a root that was followed is refused).

## Story

A signer pins a rule set package and gives its directory to a tool. Shell
completion writes `link/` where `link` is a symbolic link. The package is
refused, as `docs/rule-set-package.md` says, exactly as when `link` is given.

## Requirements

- **trailing-root-link-refused** — given a symbolic link to a valid package,
  the roots `link/`, `link//` and `link/.` (and any run of these endings, such
  as `link/.//./`) are refused with `SymbolicLink` at the package root, by
  `loadRuleSetPackage` and by `packageIdentity`. A link that points nowhere is
  refused the same way with and without the ending.
- **real-root-unchanged** — a real package directory given bare and with each of
  those endings loads, and its identity is the one it had before this change.
- **root-spelling-kept** — removing an ending never names another path: `/` stays
  `/`, the empty path stays empty and is refused as a root that does not exist,
  and `.`, `./` and `./.` inside a package directory give that package. A root
  that is a regular file is still refused as not a directory with an ending.
- **parent-link-unchanged** — a symbolic link in a directory above the root is not
  part of the package: a package reached through one loads with the same
  identity, bare and with each ending.
- **changelog** — tx-rdf-rules' CHANGELOG names the fix.

## Out of scope

`..` segments. In `link/rules/..` the last segment is `..`, not the link, so the
link is above the root and is followed, as today.
