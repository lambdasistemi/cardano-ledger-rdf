# The packages this repository releases, shared by the release scripts.
# Source it from the repository root. Kept to bash 3.2 for macOS runners.

# The first is the main package: its version names the repository tag.
release_packages=(cardano-ledger-rdf tx-rdf-core tx-rdf-rules)

# The directory whose changes release a package. The main package's is
# the repository root: every releasable change releases it.
package_directory() {
  case "$1" in
    cardano-ledger-rdf) printf '.\n' ;;
    tx-rdf-core | tx-rdf-rules) printf '%s\n' "$1" ;;
    *)
      echo "not a released package: $1" >&2
      return 1
      ;;
  esac
}

package_cabal_file() {
  local directory
  directory="$(package_directory "$1")" || return 1
  if [[ "$directory" == "." ]]; then
    printf '%s.cabal\n' "$1"
  else
    printf '%s/%s.cabal\n' "$directory" "$1"
  fi
}

# The body of one release section of CHANGELOG.md; fails when there is none.
changelog_section() {
  local version="$1" line found=0 in_section=0

  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" == "## [$version]"* ]] \
      || [[ "$line" == "## $version" ]] \
      || [[ "$line" == "## $version "* ]]; then
      found=1
      in_section=1
      continue
    fi

    if [[ "$in_section" == "1" && "$line" == "## "* ]]; then
      break
    fi

    if [[ "$in_section" == "1" ]]; then
      printf '%s\n' "$line"
    fi
  done <CHANGELOG.md

  [[ "$found" == "1" ]]
}
