#!/usr/bin/env bash
# Experiment 4: intents approved by their owners with CIP-8 signatures
# (decisions 10 and 12). Same transactions, package and context as experiments
# 2 and 3, plus this directory's rules. The four owners' key hashes are
# replaced everywhere by test keys, whose signatures this script can make.
#
# Verification: (1) witness closure; (2) intent closure; (3) signatures, by
# verify-approvals.py, which yields the approval facts; (4) the rules.
# Exit 1 of cq-rdf and exit 3 of verify-approvals.py are refusals; any other
# non-zero exit is an ERROR.
# Usage: run.sh [CQ_RDF]   (default: nix run .#cq-rdf --)
#        PYTHON=...        a Python with pycardano, rdflib, pynacl and cbor2
set -u
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
usdm=$here/../experiment-disburse
ada=$here/../experiment-contingency
cq=${1:-}
nixpkgs=github:NixOS/nixpkgs/5ab036a8d97cb9476fbe81b09076e6e91d15e1b6
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export PYTHONDONTWRITEBYTECODE=1
if [ -z "${PYTHON:-}" ]; then
  env=$(nix build --no-link --print-out-paths --impure --expr "(builtins.getFlake \"$nixpkgs\").legacyPackages.\${builtins.currentSystem}.python3.withPackages (p: [ p.pycardano p.rdflib p.pynacl p.cbor2 ])") || exit 2
  PYTHON=$env/bin/python3
fi
if [ -z "$cq" ]; then cq=$(cd "$repo" && nix build --no-link --print-out-paths .#cq-rdf)/bin/cq-rdf || exit 2; fi
owner() { "$PYTHON" "$here/test-owner.py" "$@"; }
make_intent() { "$PYTHON" "$here/make-intent.py" "$1" "$tmp/K" "${2:-$tmp/C}" mainnet; }
mkdir "$tmp/res"
cases=0
# verify NAME EXPECT TX WITNESS INTENT APPROVALS [RULES] [CONTEXT] [skip-intent-closure]
verify() { cases=$((cases + 1)); verify_one "$(printf '%s/%03d' "$tmp/res" "$cases")" "$@" &
  while [ "$(jobs -rp | wc -l)" -ge 4 ]; do wait -n; done; }
verify_one() {
  local out=$1 name=$2 want=$3 g=$4 w=$5 p=$6 a=$7 k=${8:-$tmp/K} c=${9:-$tmp/C} skip=${10:-} got=accept why="" rc mark verdict=ok
  mark="<urn:closure> <urn:closure#check> <urn:closure> ."
  step() { # LABEL RC FILE
    [ "$2" = 0 ] && return 0
    if [ "$2" = 1 ]; then got=refuse; else got=ERROR; fi
    why="($1: $( { grep -o 'resultMessage "[^"]*' "$3" | sed 's/resultMessage "//' | sort -u || true; } | head -1 | cut -c1-90))"
    grep -q resultMessage "$3" || why="($1: $(tail -1 "$3" | cut -c1-90))"
    return 1
  }
  { echo "$mark"; cat "$w"; } | "$cq" shacl --shapes "$k/closure" > "$out.1" 2>&1; rc=$?
  if step "witness closure" $rc "$out.1"; then
    rc=0; : > "$out.2"
    [ -n "$skip" ] || { { echo "$mark"; cat "$p"; } | "$cq" shacl --shapes "$k/intent-closure" > "$out.2" 2>&1; rc=$?; }
    if step "intent closure" $rc "$out.2"; then
      "$PYTHON" "$here/verify-approvals.py" "$p" "$a" "$k" "$c" mainnet > "$out.facts" 2> "$out.3"; rc=$?
      case $rc in 1) rc=2 ;; 3) rc=1 ;; esac # this step refuses with 3
      if step signatures $rc "$out.3"; then
        cat "$g" "$k/base-effects.ttl" "$k/roles.ttl" "$c"/*.ttl "$p" "$out.facts" "$w" | "$cq" shacl --shapes "$k/shapes" > "$out.4" 2>&1; rc=$?
        step rules $rc "$out.4"
      fi
    fi
  fi
  [ "$got" = "$want" ] || verdict=UNEXPECTED
  printf '%-52s %-6s expected=%-6s %s %s\n' "$name" "$got" "$want" "$verdict" "$why" > "$out.line"
}

# K: the disburse package plus this directory's rules. C: context and scopes
# datum, with test owners a..d in the datum's field order.
mkdir -p "$tmp/K/shapes" "$tmp/C"
cp "$usdm"/shapes/*.ttl "$here"/shapes/*.ttl "$tmp/K/shapes/"
cp -r "$usdm/closure" "$here/intent-closure" "$usdm/base-effects.ttl" "$usdm/roles.ttl" "$tmp/K/"
mapfile -t test_owner < <(owner hash a b c d); [ "${#test_owner[@]}" = 4 ] || exit 2
real_owner=(7095faf3d48d582fbae8b3f2e726670d7a35e2400c783d992bbdeffb f3ab64b0f97dcf0f91232754603283df5d75a1201337432c04d23e2e
            8bd03209d227956aaf9670751e0aa2057b51c1537a43f155b24fb1c1 97e0f6d6c86dbebf15cc8fdf0981f939b2f2b70928a46511edd49df2)
swap=""; for i in 0 1 2 3; do swap="$swap;s/${real_owner[$i]}/${test_owner[$i]}/g"; done
cp "$usdm/context.ttl" "$tmp/C/"; sed "$swap" "$usdm/scopes-utxo.ttl" > "$tmp/C/scopes-utxo.ttl"
for tx in usdm ada; do
  sed "$swap" "${!tx}/graph.ttl" > "$tmp/$tx-g.ttl"; sed "$swap" "${!tx}/witness.ttl" > "$tmp/$tx-w.ttl"
  make_intent "${!tx}/intent.ttl" > "$tmp/$tx.nt" || exit 2
done
G=$tmp/ada-g.ttl; W=$tmp/ada-w.ttl; P=$tmp/ada.nt

# approvals and intents
owner sign "$P" a b c d       > "$tmp/abcd.json"
owner sign "$P" a b c         > "$tmp/abc.json"
owner sign "$P" a b c c       > "$tmp/abcc.json"
owner sign "$P" a b c stranger > "$tmp/abcs.json"
owner sign "$P" a b c stranger@d > "$tmp/abcf.json"
jq '.[3].signature |= (.[0:-2] + (if .[-2:] == "00" then "01" else "00" end))' "$tmp/abcd.json" > "$tmp/bad-signature.json"
echo '[]' > "$tmp/none.json"
sed 's/205000000000/200000000000/' "$P" > "$tmp/less.nt"
owner sign "$tmp/less.nt" a b c d > "$tmp/less.json"
tac "$P" > "$tmp/reordered.nt"; owner sign "$tmp/reordered.nt" a b c d > "$tmp/reordered.json"
fact="<https://example.test/intent#p> <https://example.test/approval#approvedBy> \"${test_owner[3]}\" ."
{ cat "$P"; echo "$fact"; } | LC_ALL=C sort > "$tmp/forged.nt"; owner sign "$tmp/forged.nt" a b c > "$tmp/forged.json"
{ cat "$W"; echo "$fact"; } > "$tmp/forged-w.ttl"
grep -v 'intent#validUntil' "$P" > "$tmp/no-expiry.nt"; owner sign "$tmp/no-expiry.nt" a b c d > "$tmp/no-expiry.json"
cp -r "$tmp/C" "$tmp/C2"; echo "# edited after approval" >> "$tmp/C2/context.ttl"
cp -r "$tmp/K" "$tmp/K2"; echo "# edited after approval" >> "$tmp/K2/roles.ttl"
owner sign "$tmp/usdm.nt" c b > "$tmp/usdm-cb.json"
owner sign "$tmp/usdm.nt" c   > "$tmp/usdm-c.json"
owner sign "$tmp/usdm.nt" b d > "$tmp/usdm-bd.json"

verify "A   contingency intent approved by all four owners" accept "$G" "$W" "$P" "$tmp/abcd.json"
verify "S1  no approvals"                                  refuse "$G" "$W" "$P" "$tmp/none.json"
verify "S2  three of four owners approve"                  refuse "$G" "$W" "$P" "$tmp/abc.json"
verify "S3  one owner approves twice"                      refuse "$G" "$W" "$P" "$tmp/abcc.json"
verify "S4  a stranger approves in place of an owner"      refuse "$G" "$W" "$P" "$tmp/abcs.json"
verify "S5  the stranger claims the owner's address"       refuse "$G" "$W" "$P" "$tmp/abcf.json"
verify "S6  a signature is altered"                        refuse "$G" "$W" "$P" "$tmp/bad-signature.json"
verify "S7  approvals are for a 200,000 ADA intent"        refuse "$G" "$W" "$P" "$tmp/less.json"
verify "S8  approved for 200,000 ADA, T pays 205,000"      refuse "$G" "$W" "$tmp/less.nt" "$tmp/less.json"
verify "F1  the witness carries a forged approval"         refuse "$G" "$tmp/forged-w.ttl" "$P" "$tmp/abc.json"
verify "F2  the intent carries a forged approval"          refuse "$G" "$W" "$tmp/forged.nt" "$tmp/forged.json"
verify "F2c control: F2 without the intent closure"        accept "$G" "$W" "$tmp/forged.nt" "$tmp/forged.json" "" "" skip
verify "I1  the intent is not in canonical form"           refuse "$G" "$W" "$tmp/reordered.nt" "$tmp/reordered.json"
verify "I2  the intent has no expiry"                      refuse "$G" "$W" "$tmp/no-expiry.nt" "$tmp/no-expiry.json"
verify "I3  the context changed after approval"            refuse "$G" "$W" "$P" "$tmp/abcd.json" "" "$tmp/C2"
verify "I4  the rules changed after approval"              refuse "$G" "$W" "$P" "$tmp/abcd.json" "$tmp/K2"
verify "B   USDM intent: scope owner and one more"         accept "$tmp/usdm-g.ttl" "$tmp/usdm-w.ttl" "$tmp/usdm.nt" "$tmp/usdm-cb.json"
verify "B1  USDM intent: only the scope owner"             refuse "$tmp/usdm-g.ttl" "$tmp/usdm-w.ttl" "$tmp/usdm.nt" "$tmp/usdm-c.json"
verify "B2  USDM intent: two owners, not the scope's"      refuse "$tmp/usdm-g.ttl" "$tmp/usdm-w.ttl" "$tmp/usdm.nt" "$tmp/usdm-bd.json"
wait
cat "$tmp"/res/*.line
[ "$(cat "$tmp"/res/*.line | wc -l)" = "$cases" ] && ! grep -q UNEXPECTED "$tmp"/res/*.line
