#!/usr/bin/env bash
# Run the release scripts over a scratch git history, offline: a bare
# repository stands in for the remote and a stub for gh. The planner is
# run dry, then for real up to the annotated tag. The scratch directory
# is left in the temporary directory.
#
#   test/release/plan-check.sh [directory holding the release scripts]
set -euo pipefail

scripts_dir="$(cd "${1:-scripts/release}" && pwd)"

unset GITHUB_ACTIONS GITHUB_REF_TYPE GITHUB_REF_NAME GITHUB_HEAD_REF \
  GITHUB_REPOSITORY RELEASE_BRANCH BASE_BRANCH RELEASE_PLAN_DRY_RUN

work="$(mktemp -d)"
export HOME="$work/home" GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=check GIT_AUTHOR_EMAIL=check@example.test
export GIT_COMMITTER_NAME=check GIT_COMMITTER_EMAIL=check@example.test
mkdir -p "$HOME" "$work/bin"

cat >"$work/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$GH_LOG"
STUB
chmod +x "$work/bin/gh"
sed -i "1s|.*|#!$(command -v bash)|" "$work/bin/gh"
export PATH="$work/bin:$PATH" GH_LOG="$work/gh.log"

fail() {
  echo "release-plan check: $*" >&2
  exit 1
}

expect_line() {
  grep -qxF -- "$2" <<<"$1" || fail "missing line '$2' in:
$1"
}

expect_version() {
  local actual
  actual="$(scripts/release/get-cabal-version "$1")"
  [[ "$actual" == "$2" ]] || fail "$1 is $actual, expected $2"
}

# Package descriptions with the dependency bounds the planner maintains.
# cardano-ledger-rdf depends on both libraries; rules starts at 0.9 so a
# major bump changes the width of its bound.
write_packages() {
  mkdir -p tx-rdf-core tx-rdf-rules
  cat >cardano-ledger-rdf.cabal <<'CABAL'
cabal-version: 3.4
name:          cardano-ledger-rdf
version:       0.4.0.0

library
  build-depends:
    , base          >=4.18 && <5
    , tx-rdf-core   >=0.4  && <0.5
    , tx-rdf-rules  >=0.9  && <0.10
CABAL
  cat >tx-rdf-core/tx-rdf-core.cabal <<'CABAL'
cabal-version: 3.4
name:          tx-rdf-core
version:       0.4.0.0
CABAL
  cat >tx-rdf-rules/tx-rdf-rules.cabal <<'CABAL'
cabal-version: 3.4
name:          tx-rdf-rules
version:       0.9.0.0
CABAL
}

commit() {
  local subject="$1" file="$2"
  mkdir -p "$(dirname "$file")"
  echo "$subject" >>"$file"
  git add -A
  git commit -q -m "$subject"
}

git init -q --bare -b main "$work/origin.git"
git init -q -b main "$work/repo"
cd "$work/repo"
git remote add origin "$work/origin.git"
mkdir -p scripts/release
cp "$scripts_dir"/* scripts/release/
sed -i "1s|^#!/usr/bin/env bash$|#!$(command -v bash)|" scripts/release/*
write_packages
printf '# Changelog\n\n## Unreleased\n\n## 0.4.0.0\n\n* first\n' >CHANGELOG.md
git add -A
git commit -q -m "chore: start"
git tag v0.4.0.0

# Nothing releasable: nothing planned.
commit "chore: tidy" tx-rdf-core/notes
output="$(RELEASE_PLAN_DRY_RUN=1 scripts/release/plan)"
grep -q '^no releasable commits' <<<"$output" || fail "planned: $output"

# A conventional merge classifies by what it changes against its first
# parent, its own conflict resolution included. A throwaway branch keeps
# main as it was.
git switch -q -c side
commit "chore: on the side" side-notes
git switch -q -c merge-case main
commit "chore: meanwhile" other-notes
git merge -q --no-ff --no-commit side >/dev/null
echo resolved >tx-rdf-core/resolution
git add -A
git commit -q -m "feat!: a breaking merge"
output="$(RELEASE_PLAN_DRY_RUN=1 scripts/release/plan)"
expect_line "$output" "* cardano-ledger-rdf 0.5.0.0"
expect_line "$output" "* tx-rdf-core 0.5.0.0"
expect_line "$output" "* tx-rdf-rules 0.9.0.0"
git switch -q main

# A feature outside the libraries releases the main package only.
commit "feat: a feature of the application" src/feature
output="$(RELEASE_PLAN_DRY_RUN=1 scripts/release/plan)"
expect_line "$output" "* cardano-ledger-rdf 0.4.1.0"
expect_line "$output" "* tx-rdf-core 0.4.0.0"
expect_line "$output" "* tx-rdf-rules 0.9.0.0"

# A fix in one library and a breaking change in the other.
commit "fix(tx-rdf-core): a fix" tx-rdf-core/fix
commit "feat!: a breaking change" tx-rdf-rules/break
output="$(RELEASE_PLAN_DRY_RUN=1 scripts/release/plan)"
expect_line "$output" "* cardano-ledger-rdf 0.5.0.0"
expect_line "$output" "* tx-rdf-core 0.4.0.1"
expect_line "$output" "* tx-rdf-rules 0.10.0.0"
[[ -z "$(git status --porcelain)" ]] || fail "the dry run changed files"
expect_version cardano-ledger-rdf 0.4.0.0

# The real run proposes the release on its branch.
git push -q origin main
scripts/release/plan >"$work/propose.log" 2>&1 \
  || fail "planner: $(cat "$work/propose.log")"
grep -q '^pr create ' "$GH_LOG" || fail "no release pull request"
git switch -q release/cabal-release
expect_version cardano-ledger-rdf 0.5.0.0
expect_version tx-rdf-core 0.4.0.1
expect_version tx-rdf-rules 0.10.0.0
bounds="$(grep 'tx-rdf-' cardano-ledger-rdf.cabal)"
expect_line "$bounds" "    , tx-rdf-core   >=0.4  && <0.5"
expect_line "$bounds" "    , tx-rdf-rules  >=0.10 && <0.11"
diff -u cardano-ledger-rdf.cabal <(cabal-fmt cardano-ledger-rdf.cabal) \
  || fail "the rewritten bounds are not cabal-fmt formatted"
scripts/release/check-version-consistency v0.5.0.0 >/dev/null

# The contract refuses a release section that misstates a package.
sed -i 's/^\* tx-rdf-core 0\.4\.0\.1$/* tx-rdf-core 0.4.0.0/' CHANGELOG.md
if scripts/release/check-version-consistency v0.5.0.0 >/dev/null 2>&1; then
  fail "accepted a wrong package version in the release section"
fi
git checkout -q CHANGELOG.md
if scripts/release/check-version-consistency v0.4.9.9 >/dev/null 2>&1; then
  fail "accepted a tag that is not the main package version"
fi
if scripts/release/get-cabal-version no-such-package >/dev/null 2>&1; then
  fail "accepted an unknown package name"
fi

# Merging the proposal makes the next run create the annotated tag.
git switch -q main
git merge -q --ff-only release/cabal-release
git push -q origin main
scripts/release/plan >"$work/tag.log" 2>&1 \
  || fail "planner: $(cat "$work/tag.log")"
head="$(git rev-parse HEAD)"
message="$(git cat-file tag v0.5.0.0)"
notes="$(scripts/release/extract-notes v0.5.0.0)"

# What a consumer's fetch of that commit hashes to, computed apart.
git clone -q "$work/origin.git" "$work/fetched"
git -C "$work/fetched" checkout -q "$head"
mv "$work/fetched/.git" "$work/fetched.git"
sha256="$(nix-hash --type sha256 --base32 "$work/fetched")"

for text in "$message" "$notes"; do
  for package in "cardano-ledger-rdf 0.5.0.0" "tx-rdf-core 0.4.0.1" \
    "tx-rdf-rules 0.10.0.0"; do
    grep -qxF -e "$package" -e "* $package" <<<"$text" \
      || fail "'$package' not listed in: $text"
  done
  expect_line "$text" "source-repository-package"
  expect_line "$text" \
    "  location: https://github.com/lambdasistemi/cardano-ledger-rdf"
  expect_line "$text" "  tag: $head"
  expect_line "$text" "  --sha256: $sha256"
  expect_line "$text" "  subdir: tx-rdf-core tx-rdf-rules"
done

echo "release-plan check ok: per-package versions, tag and pin of $head"
