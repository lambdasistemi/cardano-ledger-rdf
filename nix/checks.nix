{ pkgs
, src
, components
, libraryDoc
, coreLibraryDoc
, rulesComponents
, lintPkgs ? pkgs
, pythonEnv
, eye
, cqRdf
, txGraphCompat
, consumer
}:
let
  lib = pkgs.lib;

  mkCheck = name: script:
    pkgs.runCommand "${name}-check" {
      nativeBuildInputs =
        lib.optionals pkgs.stdenv.hostPlatform.isLinux
          [ pkgs.glibcLocales ];
      LANG = "C.UTF-8";
      LC_ALL = "C.UTF-8";
    } ''
      set -euo pipefail
      cd ${src}
      ${lib.getExe script}
      touch "$out"
    '';

  mkScript = { name, runtimeInputs ? [ ], text }:
    pkgs.writeShellApplication {
      inherit name runtimeInputs text;
    };

  mkGate = spec:
    let
      script = mkScript spec;
    in {
      check = mkCheck spec.name script;
      inherit script;
    };

  storePaths = roots:
    "${pkgs.closureInfo { rootPaths = roots; }}/store-paths";

  lintInputs = [
    pkgs.diffutils
    lintPkgs.haskellPackages.cabal-fmt
    lintPkgs.haskellPackages.fourmolu
    lintPkgs.haskellPackages.hlint
    pkgs.bash
    pkgs.findutils
    pkgs.gawk
    pkgs.gnugrep
  ];

  gateSpecs = {
    build = {
      name = "build";
      text = ''
        test -e ${components.library}
        test -e ${cqRdf}
        test -e ${txGraphCompat}
        test -e ${components.exes.tx-view}
        test -e ${components.tests."unit-tests"}
        test -e ${rulesComponents.library}
        test -e ${rulesComponents.tests.rules-tests}
        echo "build outputs realized"
      '';
    };

    unit = {
      name = "unit";
      runtimeInputs = [
        components.tests.unit-tests
      ];
      # Exe specs spawn cq-rdf and the deprecated tx-graph symlink
      # as subprocesses. The nix-check sandbox has no cabal on PATH,
      # so we set both env vars to haskell.nix store paths.
      text = ''
        export CQ_RDF_EXE=${cqRdf}/bin/cq-rdf
        export TX_GRAPH_EXE=${txGraphCompat}/bin/tx-graph
        unit-tests
      '';
    };

    # The installed packages bring no Java: neither a JRE nor Jena.
    cq-rdf-closure = {
      name = "cq-rdf-closure";
      runtimeInputs = [ pkgs.gnugrep ];
      text = ''
        java='^/nix/store/[a-z0-9]{32}-(apache-jena|openjdk|jre|jdk|zulu|temurin|graalvm|corretto|semeru)'

        # The pattern must find Jena and a JRE where they are known to be,
        # or finding nothing below would prove nothing.
        control="$(grep -E "$java" ${storePaths [ pkgs.apache-jena pkgs.jre_headless ]})"
        case "$control" in
          *-apache-jena-*) ;;
          *) echo "the pattern no longer finds Jena" >&2; exit 1 ;;
        esac
        case "$control" in
          *-openjdk-*) ;;
          *) echo "the pattern no longer finds the JRE" >&2; exit 1 ;;
        esac

        closure=${storePaths [ cqRdf txGraphCompat ]}
        grep -qxF ${cqRdf} "$closure"
        grep -qxF ${txGraphCompat} "$closure"

        if grep -E "$java" "$closure"; then
          echo "Java in the runtime closure of cq-rdf or tx-graph" >&2
          exit 1
        fi
        echo "no JRE and no Jena in the runtime closure"
      '';
    };

    # A project outside this repository's package set, on the wallet's
    # pins: it links the two libraries and runs them end to end.
    consumer = {
      name = "consumer";
      runtimeInputs =
        [ consumer.exe pkgs.coreutils pkgs.diffutils pkgs.findutils ];
      text = ''
        # It was built from a source tree holding these packages only.
        packages="$(cd ${consumer.tree} && find . -name '*.cabal' | sort)"
        expected=./consumer/tx-rdf-consumer.cabal
        expected+=$'\n'./tx-rdf-core/tx-rdf-core.cabal
        expected+=$'\n'./tx-rdf-rules/tx-rdf-rules.cabal
        if [ "$packages" != "$expected" ]; then
          echo "unexpected packages in the consumer source: $packages" >&2
          exit 1
        fi

        conway=${consumer.conwayVersion}
        plutus=${consumer.plutusVersion}
        if [ "$conway" != 1.21.0.0 ]; then
          echo "solved cardano-ledger-conway $conway, not 1.21.0.0" >&2
          exit 1
        fi
        case "$plutus" in
          1.60.*) ;;
          *) echo "solved plutus-core $plutus, not 1.60.x" >&2; exit 1 ;;
        esac

        cd ${consumer.tree}/consumer
        transcript="$(mktemp)"
        tx-rdf-consumer fixtures/tx.cbor.hex shapes \
          a8de7b592e1ae77b92e1a2e21e41439c0721986f10f68a5126979aae4643d711 \
          >"$transcript"
        diff -u expected/transcript.txt "$transcript"
        echo "consumer ran on conway $conway, plutus-core $plutus"
      '';
    };

    # The suite reads the corpus beside it, the case-study shapes under
    # docs/ and the emitter's golden graphs, so it runs in the source.
    rules-unit = {
      name = "rules-unit";
      runtimeInputs = [ rulesComponents.tests.rules-tests ];
      text = ''
        cd ${src}/tx-rdf-rules
        rules-tests
      '';
    };

    # Jena is the oracle: it must report what tx-rdf-rules reports for
    # every shape file of the corpus over every graph of the corpus.
    shacl-differential = {
      name = "shacl-differential";
      runtimeInputs = [
        pythonEnv
        pkgs.apache-jena
        pkgs.jre_headless
        pkgs.which
      ];
      text = ''
        cd ${src}
        python3 tx-rdf-rules/differential/compare.py \
          --rows ${rulesComponents.exes.shacl-differential-rows}/bin/shacl-differential-rows
      '';
    };

    # The case study's rule set package, through the built executable: its
    # identity, and every example of its rules behaving as the manifest says.
    case-study-rules = {
      name = "case-study-rules";
      runtimeInputs = [ cqRdf ];
      text = ''
        cd ${src}
        cq-rdf rules check docs/case-studies/2026-05-amaru-treasury/rule-set
      '';
    };

    # The release scripts over a scratch git history: per-package
    # versions and bounds, the release branch, the tag and its pin.
    release-plan = {
      name = "release-plan";
      runtimeInputs = [ lintPkgs.haskellPackages.cabal-fmt pkgs.nix ]
        ++ (with pkgs; [
          bash
          coreutils
          diffutils
          gawk
          git
          gnugrep
          gnused
          gnutar
        ]);
      text = ''
        cd ${src}
        bash test/release/plan-check.sh
      '';
    };

    lint = {
      name = "lint";
      runtimeInputs = lintInputs;
      text = ''
        cd ${src}
        # cabal-fmt -c can exit 0 on a drifted file; diff cannot.
        while IFS= read -r cabal_file; do
          diff -u "$cabal_file" <(cabal-fmt "$cabal_file")
        done < <(find . -type f -name '*.cabal' -not -path '*/dist-newstyle/*')
        find . -type f -name '*.hs' \
          -not -path '*/dist-newstyle/*' \
          -exec fourmolu -m check {} +
        find . -type f -name '*.hs' \
          -not -path '*/dist-newstyle/*' \
          -exec hlint {} +
      '';
    };

    vocab-validate = {
      name = "vocab-validate";
      runtimeInputs = [ pythonEnv ];
      text = ''
        cd ${src}
        python3 scripts/validate-ttl.py
      '';
    };

    vocab-owl-smoke = {
      name = "vocab-owl-smoke";
      runtimeInputs = [ pythonEnv eye ];
      text = ''
        cd ${src}
        python3 scripts/owl-smoke.py
      '';
    };

    vocab-accessibility = {
      name = "vocab-accessibility";
      runtimeInputs = [ pythonEnv ];
      text = ''
        cd ${src}
        python3 scripts/vocab-accessibility.py
      '';
    };

    haddock-coverage = {
      name = "haddock-coverage";
      runtimeInputs =
        [ pkgs.gnugrep pkgs.findutils pkgs.coreutils pythonEnv ];
      # The library.doc derivation only realises when haskell.nix's
      # haddock build for `cardano-ledger-rdf` succeeds — which in turn
      # only happens when every locally-defined export has a parseable
      # Haddock attachment. The check below verifies (a) the HTML tree
      # is present, (b) every locally-defined module has a rendered
      # page, and (c) a small set of high-value doc strings written by
      # issue #76 has survived in the rendered output.
      #
      # The transaction-builder modules (Cardano.Tx.Build and friends)
      # no longer live here — issue #86 deleted the local copy in favour
      # of cardano-tx-tools:tx-build — so they are absent from both the
      # expected-page list and the doc-string guards below.
      text = ''
        set -euo pipefail

        FAT_DOC_HTML="${libraryDoc}/share/doc/cardano-ledger-rdf/html"
        CORE_DOC_HTML="${coreLibraryDoc}/share/doc/tx-rdf-core/html"
        RULES_DOC_HTML="${rulesComponents.library.doc}/share/doc/tx-rdf-rules/html"
        for doc_html in "$FAT_DOC_HTML" "$CORE_DOC_HTML" "$RULES_DOC_HTML"; do
          if [ ! -d "$doc_html" ]; then
            echo "✗ haddock html tree missing at $doc_html" >&2
            exit 1
          fi
        done

        check_page() {
          doc_html="$1"
          module_page="$2"
          if [ ! -f "$doc_html/$module_page.html" ]; then
            echo "✗ haddock page missing: $module_page.html in $doc_html" >&2
            exit 1
          fi
        }

        check_guard() {
          doc_html="$1"
          guard="$2"
          file="''${guard%%:*}"
          needle="''${guard#*:}"
          if ! grep -F -q "$needle" "$doc_html/$file"; then
            echo "✗ regression: '$needle' not found in $doc_html/$file" >&2
            exit 1
          fi
        }

        core_expected_modules=(
          Cardano-Tx-Blueprint
          Cardano-Tx-Decode
          Cardano-Tx-Graph-Emit
          Cardano-Tx-Graph-Emit-Blueprint
          Cardano-Tx-Graph-Emit-Project
          Cardano-Tx-Graph-Rules-Load-Imports
          Cardano-Tx-View
        )
        for m in "''${core_expected_modules[@]}"; do
          check_page "$CORE_DOC_HTML" "$m"
        done

        fat_expected_modules=(
          Cardano-Tx-Graph-Provider
          Cardano-Tx-Graph-Resolve
          Cardano-Tx-Graph-Resolve-Web2
          Cardano-Tx-Graph-Rules-Load
        )
        for m in "''${fat_expected_modules[@]}"; do
          check_page "$FAT_DOC_HTML" "$m"
        done

        rules_expected_modules=(
          Cardano-Tx-Package-Tree
          Cardano-Tx-Shacl
          Cardano-Tx-Shacl-Bounds
          Cardano-Tx-Shacl-Rdf
          Cardano-Tx-Shacl-Report
          Cardano-Tx-Shacl-Shapes
          Cardano-Tx-Shacl-Sparql
          Cardano-Tx-Shacl-Turtle
        )
        for m in "''${rules_expected_modules[@]}"; do
          check_page "$RULES_DOC_HTML" "$m"
        done

        # Every export of every tx-rdf-rules page carries documentation.
        python3 ${src}/tx-rdf-rules/checks/haddock-documented.py "$RULES_DOC_HTML"

        # Doc-string regression guard: the strings below were written
        # by issue #76's slices 1-4 and ANCHOR the documentation
        # surface a Hackage reader sees. A silent deletion of any of
        # them fails this gate.
        declare -a core_guards=(
          "Cardano-Tx-Blueprint.html:A CIP-0057 Plutus blueprint as parsed from JSON"
          "Cardano-Tx-Blueprint.html:Open, schema-driven projection of a"
          "Cardano-Tx-Decode.html:Decode a bech32-encoded Cardano address"
          "Cardano-Tx-Decode.html:02-alice-bob-ada"
          "Cardano-Tx-Graph-Emit.html:body emitter introduced by"
          "Cardano-Tx-Graph-Emit-Project.html:Render a"
          "Cardano-Tx-View.html:in-repo view runner. Loads"
        )
        for guard in "''${core_guards[@]}"; do
          check_guard "$CORE_DOC_HTML" "$guard"
        done

        declare -a fat_guards=(
          "Cardano-Tx-Graph-Rules-Load.html:operator-authored rule files"
        )
        for guard in "''${fat_guards[@]}"; do
          check_guard "$FAT_DOC_HTML" "$guard"
        done

        expected_count=$((
          ''${#core_expected_modules[@]} + ''${#fat_expected_modules[@]}
          + ''${#rules_expected_modules[@]}
        ))
        guard_count=$((
          ''${#core_guards[@]} + ''${#fat_guards[@]}
        ))

        echo "✓ haddock-coverage gate passed ($expected_count modules, $guard_count regression guards)"
      '';
    };
  };

  gates = lib.mapAttrs (_: mkGate) gateSpecs;
in {
  checks = lib.mapAttrs (_: gate: gate.check) gates;
  scripts = lib.mapAttrs (_: gate: gate.script) gates;
}
