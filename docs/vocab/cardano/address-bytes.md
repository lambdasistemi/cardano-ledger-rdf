# The bytes of an address

Every address node of the graph, whether the address is that of an output, of a
resolved input or of a collateral return, has `cardano:addressBytesHex`: the
**lowercase hex of the whole address as the ledger serialises it**. These are the
bytes its `cardano:bech32` form encodes: the header byte, which holds the address
type and the network, then the payment credential, then the stake part (a stake
credential, a pointer or nothing).

| property | value |
|---|---|
| `cardano:bech32` | the bech32 string of the address |
| `cardano:addressBytesHex` | the lowercase hex of the serialised address: header, payment credential, stake part |

The literal is the same for the same address wherever it appears, and addresses
that differ in one part, the stake part or only the network in the header, have
different literals. It is a plain string literal like `cardano:bytesHex`, so a rule
can compare the two by equality. Byron addresses are not emitted.

## Why it exists

A script datum can hold an address as the raw bytes the ledger serialises, a byte
string: a refund address kept in the datum of an order is one example. The graph
shows that field as a `cardano:PlutusBytes` node with `cardano:bytesHex`. A rule that
wants to compare it with the address of an output cannot assemble the address from
its credential and its header, because the rule subset has no string function. With
`cardano:addressBytesHex` it compares the two literals by plain equality.

## An example

A cancellation spends an order at the order script and pays the refund address that
the datum of the order names. The address of the spent order, at the script, has no
stake part:

```turtle
_:7007070707070707070707070707070707070707070707070707070707Addr a cardano:Address ;
  cardano:bech32 "addr_test1wqrswpc8qurswpc8qurswpc8qurswpc8qurswpc8qurswpcmxg9ua" ;
  cardano:addressBytesHex "7007070707070707070707070707070707070707070707070707070707" ;
  cardano:network 0 ;
  cardano:hasPaymentCredential _:7007070707070707070707070707070707070707070707070707070707CredPayment .
```

and the refund address, a base address of a key and a key, which the cancellation pays:

```turtle
_:0000112233445566778899aabbccddeeff00112233445566778899aabbffeeddccbbaa99887766554433221100ffeeddccbbaa998877665544Addr a cardano:Address ;
  cardano:bech32 "addr_test1qqqpzg3ng32kvaugnx4thnxaamlsqyfzxdz92enh3zv64wllamwuewa2nxy8wej4gsejyygqllhdmn9m42vcsamx24zqut8j86" ;
  cardano:addressBytesHex "0000112233445566778899aabbccddeeff00112233445566778899aabbffeeddccbbaa99887766554433221100ffeeddccbbaa998877665544" ;
  cardano:network 0 ;
  cardano:hasPaymentCredential _:0000112233445566778899aabbccddeeff00112233445566778899aabbffeeddccbbaa99887766554433221100ffeeddccbbaa998877665544CredPayment ;
  cardano:hasStakeCredential _:0000112233445566778899aabbccddeeff00112233445566778899aabbffeeddccbbaa99887766554433221100ffeeddccbbaa998877665544CredStake .
```

Field 0 of the datum of the order is the refund address as a byte string. Its
`cardano:bytesHex` is the `cardano:addressBytesHex` of the address above, character
for character:

```turtle
_:52176c45710dd06538177c00a9bc8d76b11c5269f21348687cf3e29493992af6_plutusData_resolvedInputDatum1_f0v a cardano:PlutusBytes ;
  cardano:bytesHex "0000112233445566778899aabbccddeeff00112233445566778899aabbffeeddccbbaa99887766554433221100ffeeddccbbaa998877665544" .
```

## A rule that compares them

The rule asks for an output at the address that the datum of a spent output names, by
equality of the two literals. The pattern below is the heart of the rule of the
`refund-address` package under `test/fixtures/rule-set-packages/packages`, in the
form that a transaction matches when it pays the refund address:

```sparql
$this cardano:hasOutput ?output .
$this cardano:hasInput ?input .
?input cardano:resolvedTo ?spent .
?spent cardano:hasDatum ?datum .
?datum cardano:hasPlutusData ?order .
?order cardano:hasField ?field .
?field cardano:fieldIndex 0 ;
    cardano:fieldValue ?refund .
?refund cardano:bytesHex ?hex .
?output cardano:atAddress ?address .
?address cardano:addressBytesHex ?hex .
```

The package states the rule the other way round, as the one that reports a
cancellation that pays no such output, and runs it over four cancellations of one
order: two that pay the refund address, and two that pay an address differing from it
in one part, the stake key only or the network only. The rule matches the first two
and neither of the others, because the literal of an address that differs in the
stake part or in the header is another string. Without the line that reads
`cardano:addressBytesHex` the pattern matches any output, and so it would accept
both of the others.

For ownership and the standard SPARQL `PREFIX` line, see the
[Vocabulary index](../../vocab.md). How the stake part of an address is shown is
described on [the stake reference of an address](stake-reference.md).
