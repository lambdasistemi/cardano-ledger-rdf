# The stake reference of an address

An address of the Shelley era has a payment part and a stake part, and the stake
part is one of three things: a stake credential, a pointer, or nothing. The graph
tells the three apart by the edges of the address node:

| stake reference of the address | edge from the address node | leads to |
|---|---|---|
| a stake credential (a key or a script) | `cardano:hasStakeCredential` | a `cardano:StakeCredential` node with the credential's `cardano:Identifier` |
| a pointer | `cardano:hasStakePointer` | a `cardano:StakePointer` node with the three numbers of the pointer |
| none (an enterprise address) | neither | |

An address has at most one of the two edges. **No stake reference is the absence
of both edges.** An address with a pointer has no `cardano:hasStakeCredential`, so
a rule that only asks whether that edge is absent also accepts the pointer address:
it cannot tell a pointer from no stake reference. The pointer is not resolved to the
credential it points at: that needs chain state, which the graph of one transaction
does not have.

The full address stays in `cardano:bech32` of the address node, whatever its stake
reference: the addresses of one script that differ only in their stake reference
have different `cardano:bech32` literals, and the address node of each is a node of
its own.

The whole address as the ledger serialises it is also `cardano:addressBytesHex`; see
[the bytes of an address](address-bytes.md).

## An example

One script, the state script of the preprod registry of cardano-keri, is paid by three
outputs, at three addresses that differ only in their stake reference. The first has
a stake credential, a key:

```turtle
_:10f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687aaf4e57a8c1e04310655ecb3129aab7e1b4dd099da5a2793bd312f248Addr a cardano:Address ;
  cardano:bech32 "addr_test1zrewmfcfeq2lq36j4j2xmevv20lypqq6xn8llxwxv99ks740fet63s0qgvgx2hktxy564dlpknwsn8d95funh5cj7fyqpscxuk" ;
  cardano:addressBytesHex "10f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687aaf4e57a8c1e04310655ecb3129aab7e1b4dd099da5a2793bd312f248" ;
  cardano:network 0 ;
  cardano:hasPaymentCredential _:10f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687aaf4e57a8c1e04310655ecb3129aab7e1b4dd099da5a2793bd312f248CredPayment ;
  cardano:hasStakeCredential _:10f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687aaf4e57a8c1e04310655ecb3129aab7e1b4dd099da5a2793bd312f248CredStake .
```

and its stake credential node leads to the identifier of the key:

```turtle
_:10f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687aaf4e57a8c1e04310655ecb3129aab7e1b4dd099da5a2793bd312f248CredStake a cardano:StakeCredential ;
  cardano:hasIdentifier <urn:cardano:id:StakeKey:af4e57a8c1e04310655ecb3129aab7e1b4dd099da5a2793bd312f248> .

```

The second has a pointer. Its address node has `cardano:hasStakePointer` and no
`cardano:hasStakeCredential`:

```turtle
_:50f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a8198bd431b03Addr a cardano:Address ;
  cardano:bech32 "addr_test12rewmfcfeq2lq36j4j2xmevv20lypqq6xn8llxwxv99ks75pnz75xxcrvvfhy5" ;
  cardano:addressBytesHex "50f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a8198bd431b03" ;
  cardano:network 0 ;
  cardano:hasPaymentCredential _:50f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a8198bd431b03CredPayment ;
  cardano:hasStakePointer _:50f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a8198bd431b03StakePointer .
```

The pointer node carries the three numbers of the pointer as integers:
`cardano:pointerSlot`, `cardano:pointerTransactionIndex` and
`cardano:pointerCertificateIndex`:

```turtle
_:50f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a8198bd431b03StakePointer a cardano:StakePointer ;
  cardano:pointerSlot 2498243 ;
  cardano:pointerTransactionIndex 27 ;
  cardano:pointerCertificateIndex 3 .
```

The third has no stake reference, and neither edge:

```turtle
_:70f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687aAddr a cardano:Address ;
  cardano:bech32 "addr_test1wrewmfcfeq2lq36j4j2xmevv20lypqq6xn8llxwxv99ks7sn4pwvv" ;
  cardano:addressBytesHex "70f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a" ;
  cardano:network 0 ;
  cardano:hasPaymentCredential _:70f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687aCredPayment .
```

The payment credential of each of the three leads to the same identifier,
`urn:cardano:id:PaymentScript:f2eda709…`, whatever the stake part of its address.

## What a rule does with them

A rule that says "an output at script S has no stake reference" names the script by
its payment credential, not by the whole address, and by the kind of that credential as
well as its bytes (`cardano:leafType "PaymentScript"`): a payment key whose hash has the
same 28 bytes is another credential, with `cardano:leafType "PaymentKey"`, and is not the
script. The rule reports an output at the script whose address has a stake
reference. A stake reference is a credential or a pointer, and the rule subset has no
alternative of two patterns, so the rule has one constraint for each edge. The first reports an output at the script whose address has a stake credential:

```sparql
?output cardano:atAddress ?address .
?address cardano:hasPaymentCredential ?credential .
?credential cardano:hasIdentifier ?identifier .
?identifier cardano:bytesHex "f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a" .
?identifier cardano:leafType "PaymentScript" .
?address cardano:hasStakeCredential ?stake .
```

and the second one whose address has a pointer:

```sparql
?output cardano:atAddress ?address .
?address cardano:hasPaymentCredential ?credential .
?credential cardano:hasIdentifier ?identifier .
?identifier cardano:bytesHex "f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a" .
?identifier cardano:leafType "PaymentScript" .
?address cardano:hasStakePointer ?pointer .
```

An output with no stake reference matches neither, and so does an output of another
script, with whatever stake reference. The `stake-reference` package under
`test/fixtures/rule-set-packages/packages` holds the rule with examples of each kind
of stake reference, and its specification runs the rule written with only the first
constraint, the rule as it had to be written before the pointer edge, over the same
examples: it passes every output that has a pointer.
