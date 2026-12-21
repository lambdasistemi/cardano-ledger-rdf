#!/usr/bin/env bash
# Experiment 3: the contingency disburse 18d57a4f… against the SAME package K,
# context C and scopes datum as experiment 2 (../experiment-disburse), with
# its own intent and witness. Contingency needs every owner of the scopes
# datum to sign. Same two-step verification and reporting as experiment 2:
# exit 1 is a refusal, any other non-zero exit an ERROR.
# Usage: run.sh [CQ_RDF]   (default: nix run .#cq-rdf --)
set -u
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
k=$here/../experiment-disburse
cq=${1:-}
T=18d57a4f104df4cc776104ce626958e2110122392e4c4c7671edc8861b48452e
failed=0
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
check() { if [ -n "$cq" ]; then "$cq" shacl --shapes "$1"; else (cd "$repo" && nix run .#cq-rdf -- shacl --shapes "$1"); fi; }
verify() { # NAME EXPECT GRAPH CONTEXT INTENT WITNESS
  local name=$1 want=$2 g=$3 c=$4 p=$5 w=$6 got step="" rc
  { echo "<urn:closure> <urn:closure#check> <urn:closure> ."; cat "$w"; } | check "$k/closure" > "$tmp/out" 2>&1; rc=$?
  if [ "$rc" = 1 ]; then got=refuse; step="(closure)"
  elif [ "$rc" != 0 ]; then got=ERROR; step="(closure: $(tail -1 "$tmp/out"))"
  else
    cat "$g" "$k/base-effects.ttl" "$c" "$k/scopes-utxo.ttl" "$p" "$k/roles.ttl" "$w" | check "$k/shapes" > "$tmp/out" 2>&1; rc=$?
    if [ "$rc" = 1 ]; then
      got=refuse; step="($(grep -o 'resultMessage "[^"]*' "$tmp/out" | sed 's/resultMessage "//; s/ {\?[^ ]*//' | cut -c1-60 | sort -u | head -2 | paste -sd'|' -))"
    elif [ "$rc" != 0 ]; then got=ERROR; step="($(tail -1 "$tmp/out"))"
    else got=accept; fi
  fi
  local verdict=ok; [ "$got" = "$want" ] || { verdict=UNEXPECTED; failed=1; }
  printf '%-46s %-6s expected=%-6s %s %s\n' "$name" "$got" "$want" "$verdict" "$step"
}
cd "$here"
G=graph.ttl; C=$k/context.ttl; P=intent.ttl; W=witness.ttl
grep -v 'hasRequiredSigner <urn:cardano:id:PaymentKey:97e0f6d6' $G > "$tmp/g1.ttl"; grep -v 'PaymentKey:97e0f6d6' $W > "$tmp/w1.ttl"
sed 's/int:lovelace 205000000000/int:lovelace 200000000000/' $P > "$tmp/p2.ttl"
sed 's/addr1xyezq8wpaqnssdjvd3p220uf7e6nzjae44w6yu625y965rfjyqwur6p8pqmycmzz55lcnan4x99mnt2a5fe54ggt4gxs8thzgk/addr1x90mk0jjjhppr36ethwj8kewpgyrxyc7q6qucl4gqru96dzlhvl999wzz8r4jhway0djuzsgxvf3up5pe3l2sq8ct56qtjz6ah/' $P > "$tmp/p3.ttl"
sed 's/int:scope ctx:contingency/int:scope ctx:network_compliance/' $P > "$tmp/p4.ttl"
sed 's/cardano:lovelace 3852000000000 ./cardano:lovelace 3851000000000 ./' $G > "$tmp/g5.ttl"
sed 's/^ctx:contingency        a ctx:Scope ; ctx:approval ctx:allOwners ;/ctx:contingency        a ctx:Scope ;/' $C > "$tmp/c6.ttl"
verify "A   contingency disburse, its witness, intent" accept $G $C $P $W
verify "C1  three of the four owners sign"             refuse "$tmp/g1.ttl" $C $P "$tmp/w1.ttl"
verify "C2  signer intends 200,000 ADA"                refuse $G $C "$tmp/p2.ttl" $W
verify "C3  signer intends core_development as payee"  refuse $G $C "$tmp/p3.ttl" $W
verify "C4  intent names network_compliance as scope"  refuse $G $C "$tmp/p4.ttl" $W
verify "C5  remainder short by 1,000 ADA"              refuse "$tmp/g5.ttl" $C $P $W
verify "C6  context has no approval rule for the scope" refuse $G "$tmp/c6.ttl" $P $W
exit $failed
