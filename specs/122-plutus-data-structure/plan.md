# Plan — 122

OWNER slice `plutus-data-structure`. RED: emitter golden and per-requirement
cases (structure on a key-address inline datum, integers big and negative,
bytes equal to a `hasTxId` node's hex, lists, maps, nothing removed), plus the
repayment join rule on the convict transaction and its control; failing at
main. GREEN: one structural walk of the datum's plutus data in the emitter (a
sibling module of Emit/Project.hs), called for every datum node; the vocabulary
terms; docs and CHANGELOG.
