#!/usr/bin/env bash
# Experiment 2: a parameterised, witnessed disburse on mainnet transaction
# 4f64f292…. Verification is two steps: the witness alone must pass the
# closure check, then T + C + p + K + W must pass coverage and the disburse
# shapes. Each case prints accept/refuse and the step that refused.
# Usage: run.sh [CQ_RDF]   (default: nix run .#cq-rdf --)
set -u
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
cq=${1:-}
T=4f64f292d2b8d74f9bade3bdcafb92302b79b6589208147c995e55057b7696b4
failed=0
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
check() { if [ -n "$cq" ]; then "$cq" shacl --shapes "$1"; else (cd "$repo" && nix run .#cq-rdf -- shacl --shapes "$1"); fi; }
claim() { echo "[] wit:of <urn:cardano:tx:$T> ; wit:effect cardano:$1 ; wit:key $2 ; wit:role db:$3 ."; }
# verify NAME EXPECT GRAPH CONTEXT INTENT WITNESS [SCOPES_UTXO]   (EXPECT: accept | refuse)
verify() {
  local name=$1 want=$2 g=$3 c=$4 p=$5 w=$6 s=${7:-scopes-utxo.ttl} got step="" rc
  # exit 1 is a refusal; any other non-zero exit (2: unusable graph or
  # shapes) is an ERROR and never counts as a refusal.
  { echo "<urn:closure> <urn:closure#check> <urn:closure> ."; cat "$w"; } | check closure > "$tmp/out" 2>&1; rc=$?
  if [ "$rc" = 1 ]; then
    got=refuse; step="(closure)"
  elif [ "$rc" != 0 ]; then
    got=ERROR; step="(closure: $(tail -1 "$tmp/out"))"
  else
    cat "$g" base-effects.ttl "$c" "$s" $p roles.ttl "$w" | check shapes > "$tmp/out" 2>&1; rc=$?
    if [ "$rc" = 1 ]; then
      got=refuse; step="($(grep -o 'resultMessage "[^"]*' "$tmp/out" | sed 's/resultMessage "//; s/ {\?[^ ]*//' | cut -c1-60 | sort -u | head -2 | paste -sd'|' -))"
    elif [ "$rc" != 0 ]; then
      got=ERROR; step="($(tail -1 "$tmp/out"))"
    else got=accept; fi
  fi
  local verdict=ok; [ "$got" = "$want" ] || { verdict=UNEXPECTED; failed=1; }
  printf '%-46s %-6s expected=%-6s %s %s\n' "$name" "$got" "$want" "$verdict" "$step"
}
cd "$here"
G=graph.ttl; C=context.ttl; P=intent.ttl; W=witness.ttl
# variants
printf '%s\n' "@prefix cardano: <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#> ." "[] a cardano:Entity ; cardano:hasIdentifier <urn:cardano:id:PaymentKey:00000000000000000000000000000000000000000000000000000bad> ." | cat $W - > "$tmp/w-h.ttl"
{ cat $W; echo "db:stealing a wit:Role ."; } > "$tmp/w-h2.ttl"
sed '0,/wit:role db:payerChange ./s//wit:role db:payerChange , db:treasuryRemainder ./' $W > "$tmp/w-h3.ttl"
sed 's/addr1q8qrds2nnx7clx3kcpp2l0eu45twmdcahsfu9m0xcwy59j6xz3vs0hnfaz9nhje8z34kfnds4jyk7hs6dnrag6e2lfgqtyf4rl/addr1qx9aqvsf6gne2640jec828s25gzhk5wp2day8u24kf8mrs2v0zyuvk80fay35dx008p45ts0u6cdrv9g2maetq8jm8psznjcrz/' $P > "$tmp/p1.ttl"
sed 's/int:quantity 18750000000/int:quantity 18000000000/' $P > "$tmp/p2.ttl"
sed 's/0abab118fb103b983b177fb80c247803f3b5ff7f5d98202ddd2f071b017cb23d#0/0abab118fb103b983b177fb80c247803f3b5ff7f5d98202ddd2f071b017cb23d#1/' $P > "$tmp/p3.ttl"
sed 's/int:validUntil 196296876/int:validUntil 196000000/' $P > "$tmp/p7.ttl"
grep -v 'hasRequiredSigner <urn:cardano:id:PaymentKey:f3ab64b0' $G > "$tmp/g4.ttl"; grep -v 'PaymentKey:f3ab64b0' $W > "$tmp/w4.ttl"
sed 's/cardano:quantity 248542293 ./cardano:quantity 248000000 ./' $G > "$tmp/g6.ttl"
sed 's/"e7b395a93d49a17994d66df0e4778a01dee05e7711e6612f28d97b63e4e6311c#2" ./"e7b395a93d49a17994d66df0e4778a01dee05e7711e6612f28d97b63e4e6311c#0" ./' $C > "$tmp/c8.ttl"
sed '0,/wit:role db:treasurySpend/s//wit:role db:feeFunding/' $W > "$tmp/w9.ttl"
{ cat $G; cat <<EOT
<urn:cardano:tx:$T> cardano:hasOutput <urn:cardano:utxo:$T:3> .
<urn:cardano:utxo:$T:3> a cardano:Output ; cardano:hasIndex 3 ; cardano:lovelace 1189560 ;
  cardano:atAddress _:01c036c15399bd8f9a36c042afbf3cad16edb71dbc13c2ede6c38942cb46145907de69e88b3bcb27146b64cdb0ac896f5e1a6cc7d46b2afa50Addr ;
  cardano:hasAsset _:dupAsset .
_:dupAsset a cardano:Asset ; cardano:hasIdentifier <urn:cardano:id:AssetClass:c48cbb3d5e57ed56e276bc45f99ab39abe94e6cd7ac39fb402da47ad0014df105553444d> ; cardano:quantity 18750000000 .
EOT
} > "$tmp/g5.ttl"; { cat $W; claim hasOutput "<urn:cardano:utxo:$T:3>" beneficiary; } > "$tmp/w5.ttl"
sed 's/int:anchor/int:scope ctx:network_compliance ; int:anchor/; s/^int:p a int:Disburse/int:q a int:Disburse/' $P | cat $P - > "$tmp/p10.ttl"
: > "$tmp/none.ttl"
verify "A   the transaction, its witness, the intent"  accept $G $C $P $W
verify "0   no witness"                                refuse $G $C $P "$tmp/none.ttl"
verify "N   no intent"                                 refuse $G $C "$tmp/none.ttl" $W
verify "N2  two intents"                               refuse $G $C "$tmp/p10.ttl" $W
verify "H   witness declares the attacker a treasury"  refuse $G $C $P "$tmp/w-h.ttl"
verify "H2  witness declares a new role"               refuse $G $C $P "$tmp/w-h2.ttl"
verify "H3  witness gives one claim two roles"         refuse $G $C $P "$tmp/w-h3.ttl"
verify "P1  signer intends another beneficiary"        refuse $G $C "$tmp/p1.ttl" $W
verify "P2  signer intends another amount"             refuse $G $C "$tmp/p2.ttl" $W
verify "P3  intent anchored on an unspent UTxO"        refuse $G $C "$tmp/p3.ttl" $W
verify "P4  only the scope owner signs"                refuse "$tmp/g4.ttl" $C $P "$tmp/w4.ttl"
verify "P5  beneficiary paid twice"                    refuse "$tmp/g5.ttl" $C $P "$tmp/w5.ttl"
verify "P6  remainder short of USDM"                   refuse "$tmp/g6.ttl" $C $P $W
verify "P7  valid later than the intent allows"        refuse $G $C "$tmp/p7.ttl" $W
verify "P8  reference input not a scope deployment"    refuse $G "$tmp/c8.ttl" $P $W
verify "P9  treasury input claimed as fee funding"     refuse $G $C $P "$tmp/w9.ttl"
# redeemers (gap A)
grep -v 'wit:role db:permissionsAction' $W > "$tmp/wr1.ttl"
sed '0,/cardano:integerValue 18750000000 ./s//cardano:integerValue 19000000000 ./' $G > "$tmp/gr2.ttl"
sed '0,/cardano:integerValue 1189560 ./s//cardano:integerValue 5000000 ./' $G > "$tmp/gr3.ttl"
sed '0,/cardano:constrIndex 3 ;/s//cardano:constrIndex 0 ;/' $G > "$tmp/gr4.ttl"
sed 's/wit:role db:permissionsAction/wit:role db:disburseAction/' $W > "$tmp/wr5.ttl"
verify "R1  withdrawal redeemer unclaimed"             refuse $G $C $P "$tmp/wr1.ttl"
verify "R2  one redeemer releases more USDM"           refuse "$tmp/gr2.ttl" $C $P $W
verify "R3  one redeemer releases other lovelace"      refuse "$tmp/gr3.ttl" $C $P $W
verify "R4  one redeemer is Reorganize, not Disburse"  refuse "$tmp/gr4.ttl" $C $P $W
verify "R5  withdrawal redeemer claimed as disburse"   refuse $G $C $P "$tmp/wr5.ttl"
# treasury ADA riding along with a USDM payment
sed 's/cardano:lovelace 138045595 /cardano:lovelace 38045595 /; s/cardano:lovelace 1189560 /cardano:lovelace 101189560 /; s/cardano:integerValue 1189560 /cardano:integerValue 101189560 /' $G > "$tmp/gl1.ttl"
sed 's/int:quantity 18750000000 ;/int:quantity 18750000000 ] ./; /int:lovelace 1189560/d' $P > "$tmp/pl2.ttl"
verify "L1  100 ADA more to the payee, redeemers agree"   refuse "$tmp/gl1.ttl" $C $P $W
verify "L2  the payment states no lovelace"               refuse $G $C "$tmp/pl2.ttl" $W
# approval policy from the scopes datum (gap B)
grep -v "cardano:hasReferenceInput _:${T}_refInput1 ;" $G > "$tmp/gq1.ttl"
grep -v '"11ace24a7b0caad4a68a38ef2fff18185dc9ea604e84425dab487cae94e4cf54#0" ; wit:role' $W > "$tmp/wq1.ttl"
sed 's/cardano:quantity 1 ./cardano:quantity 2 ./' scopes-utxo.ttl > "$tmp/sq2.ttl"
sed 's/"8bd03209d227956aaf9670751e0aa2057b51c1537a43f155b24fb1c1"/"00000000000000000000000000000000000000000000000000000001"/' scopes-utxo.ttl > "$tmp/sq3.ttl"
awk '/_plutusData_outputDatum1_f2v a cardano:PlutusConstr/{f=1} f && /cardano:constrIndex 0/{sub(/constrIndex 0/,"constrIndex 3"); f=0} {print}' scopes-utxo.ttl > "$tmp/sq4.ttl"
verify "Q1  scopes UTxO not referenced by T"           refuse "$tmp/gq1.ttl" $C $P "$tmp/wq1.ttl"
verify "Q2  scopes UTxO without the scopes NFT"        refuse $G $C $P $W "$tmp/sq2.ttl"
verify "Q3  datum names another owner for the scope"   refuse $G $C $P $W "$tmp/sq3.ttl"
verify "Q4  datum owner is not a single-key signature" refuse $G $C $P $W "$tmp/sq4.ttl"
# metadata against the intent's rationale (gap C)
sed 's/int:event "disburse"/int:event "withdraw"/' $P > "$tmp/pm1.ttl"
sed 's/int:destinationLabel "Crypto Accounting Group"/int:destinationLabel "Someone Else"/' $P > "$tmp/pm2.ttl"
sed 's/cardano:hasMetadatum _:'"$T"'_auxiliaryData1_md1694 ./cardano:hasMetadatum _:'"$T"'_auxiliaryData1_md1694 , _:extra674 .\n_:extra674 cardano:metadataLabel 674 ./' $G > "$tmp/gm3.ttl"
verify "M1  intent says withdraw, metadata disburse"   refuse $G $C "$tmp/pm1.ttl" $W
verify "M2  intent names another destination"         refuse $G $C "$tmp/pm2.ttl" $W
verify "M3  an extra metadata label (674)"            refuse "$tmp/gm3.ttl" $C $P $W
exit $failed
