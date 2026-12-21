#!/usr/bin/env bash
# Runs the witnessed internal-movement experiment. Each case prints the
# cq-rdf shacl exit status: 0 accepted, 1 refused.
# Usage: run.sh [CQ_RDF]   (default: nix run .#cq-rdf --)
set -u
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
cq=${1:-}
graphs=$repo/tx-rdf-rules/test/corpus/graphs
G=$graphs/internal-movement.ttl
T=a9b369244d7cd1e2807db56e680d70fc508f0ecc81aec2a057b2600c3e5bdaf5
failed=0
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
check() { if [ -n "$cq" ]; then "$cq" shacl --shapes "$1"; else (cd "$repo" && nix run -L .#cq-rdf -- shacl --shapes "$1"); fi; }
claim() { echo "[] wit:of <urn:cardano:tx:$T> ; wit:effect cardano:$1 ; wit:key $2 ; wit:role im:$3 ."; }
run() { # name expected shapes files...
  local name=$1 want=$2 shapes=$3; shift 3
  cat "$@" | check "$shapes" > "$tmp/out" 2>&1; local rc=$?
  local verdict=ok; [ "$rc" = "$want" ] || { verdict=UNEXPECTED; failed=1; }
  printf '%-48s exit=%s expected=%s %s\n' "$name" "$rc" "$want" "$verdict"
}
cd "$here"
{ cat witness.ttl; claim hasOutput "<urn:cardano:utxo:$T:3>" payerChange; } > "$tmp/w-b2.ttl"
{ cat witness.ttl; claim hasOutput "<urn:cardano:utxo:$T:2>" payerChange; } > "$tmp/w-c.ttl"
grep -v validatorTrigger witness.ttl > "$tmp/w-d.ttl"
grep -v 'im:note' witness.ttl > "$tmp/w-d2.ttl"
sed '0,/treasurySpend/s//feeFunding/' witness.ttl > "$tmp/w-f.ttl"
sed 's/wit:key 1447789 ; wit:role im:fee/wit:key 1447789 ; wit:role im:payerChange/' witness.ttl > "$tmp/w-g.ttl"
cat witness.ttl forged-context.ttl > "$tmp/w-h.ttl"
B="base-effects.ttl roles.ttl"
run "A  satisfying T with its witness"            0 shapes $G $B witness.ttl
run "0  control: no witness"                      1 shapes $G $B
run "B  extra output, witness unchanged"          1 shapes $G extra-output.ttl $B witness.ttl
run "B2 extra output claimed as payerChange"      1 shapes $G extra-output.ttl $B "$tmp/w-b2.ttl"
run "C  output claimed twice"                     1 shapes $G $B "$tmp/w-c.ttl"
run "D  withdrawal unclaimed"                     1 shapes $G $B "$tmp/w-d.ttl"
run "D2 auxiliary data unclaimed"                 1 shapes $G $B "$tmp/w-d2.ttl"
run "E  witness of T on another transaction"      1 shapes $graphs/vendor-payment.ttl $B witness.ttl
run "F  treasury input claimed as feeFunding"     1 shapes $G $B "$tmp/w-f.ttl"
run "G  fee claimed with an output role"          1 shapes $G $B "$tmp/w-g.ttl"
run "L  loose payerChange role on B2 (silent)"    0 loose  $G extra-output.ttl $B "$tmp/w-b2.ttl"
# Known hole (finding 12): the witness is merged into the trusted graph, so it
# can forge context. Expected to be accepted until W is parsed and closed apart.
run "H  HOLE: witness forges a treasury entity"   0 shapes $G extra-output.ttl $B "$tmp/w-h.ttl"
exit $failed
