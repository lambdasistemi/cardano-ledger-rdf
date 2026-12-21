# Provenance of the overlay-literals fixture

`burn.overlay.ttl` is `rules/fixtures/signer/burn.overlay.ttl` of
cardano-keri (`github.com/lambdasistemi/cardano-keri`), at commit
`57e0a16ec78156106e7487d9ba97d4eb57dcd868` of `main`
(`git -C <checkout> show 57e0a16:rules/fixtures/signer/burn.overlay.ttl`),
with one line added to the entity `:signer_payer`:

```
  cardano:bech32 "addr_test1vrujxvwcstf4upvh332cx54xd3slga5r3c0zl5wy4elup4s36t0ct" ;
```

That is the whole address of the payer (the change output of the burn
transaction), which cardano-keri today writes only in the label of the
entity `:signer_payer_address`. Nothing else differs from the source file:
`diff <(git -C <checkout> show 57e0a16:rules/fixtures/signer/burn.overlay.ttl) burn.overlay.ttl`
prints that one added line.

The other address used by the rule specification,
`addr_test1vr8pg57ykrvash37ewcd04svqrh7hwadtcjzvt6vfe63vhsmlgumq`, is the
second key address of `rules/fixtures/signer/burn.altered.ttl` of the same
commit.
