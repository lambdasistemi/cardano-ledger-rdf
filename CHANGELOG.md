# Changelog

## Unreleased

## [0.7.3.0](https://github.com/lambdasistemi/cardano-ledger-rdf/compare/v0.7.2.0...v0.7.3.0) (2026-12-23)

### Packages

* cardano-ledger-rdf 0.7.3.0
* tx-rdf-core 0.6.2.1
* tx-rdf-rules 0.5.1.1

### Features

* cq-rdf verify judges a transaction against an approved intent ([0bbd296](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/0bbd296772f9664d342cee4b7e5e97a2a8df9f6b))

### Bug Fixes

* **tx-rdf-rules:** refuse a linked package root spelled with a trailing slash ([4652756](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/46527561667fc1d92d4da104d7f09c555565a6d5))
* **tx-rdf-rules:** read package names as UTF-8 bytes in every locale ([021e3d9](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/021e3d9f5792ffc5f8ae7386b4d62d90bb9e5872))
* **tx-rdf-core:** refuse a blueprint that a package loader cannot read whole ([66e6d03](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/66e6d0310dac305086fb42e77f9221409bcea6f7))
* **tx-rdf-core:** judge an overlay's names by what they resolve to ([9d8c2ea](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/9d8c2ea4c74f85d712445b88ffbbbe308269d40c))

## [0.7.2.0](https://github.com/lambdasistemi/cardano-ledger-rdf/compare/v0.7.1.0...v0.7.2.0) (2026-12-22)

### Packages

* cardano-ledger-rdf 0.7.2.0
* tx-rdf-core 0.6.2.0
* tx-rdf-rules 0.5.1.0

### Features

* **tx-rdf-core:** a reference input carries its resolved output ([ca3fcab](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/ca3fcab241ae1f5416a28a1141404dd22e4c7710))
* **tx-rdf-core:** a reference input carries its resolved output ([4d54c79](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/4d54c792bf29b4fdb6447e2c53e874f4d011320e))

### Bug Fixes

* **tx-rdf-core:** a reference input whose output is paid to a Byron address stays unresolved ([8f0b742](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/8f0b7425af8907d005c157daa5851ff40b1746b7))

## [0.7.1.0](https://github.com/lambdasistemi/cardano-ledger-rdf/compare/v0.7.0.0...v0.7.1.0) (2026-12-21)

### Packages

* cardano-ledger-rdf 0.7.1.0
* tx-rdf-core 0.6.1.0
* tx-rdf-rules 0.5.1.0

### Features

* **tx-rdf-core:** the address node writes the hex of the whole ledger address ([3380b46](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/3380b465890a0ac54929e7ef71b27addef790bdb))
* **tx-rdf-core:** an address node carries the hex of the whole ledger address ([37b7d37](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/37b7d375fbd9965a948b497ea26db641f9bfe035))

## [0.7.0.0](https://github.com/lambdasistemi/cardano-ledger-rdf/compare/v0.6.6.0...v0.7.0.0) (2026-12-21)

### Packages

* cardano-ledger-rdf 0.7.0.0
* tx-rdf-core 0.6.0.0
* tx-rdf-rules 0.5.1.0

### Breaking Changes

* name the breaking changes to projectBody and PackageExample ([90f6c4f](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/90f6c4fddd0828a1db2bcc61ffa0b4db1145dda3))

### Features

* **tx-rdf-core:** resolved outputs carry their datum ([b7411f4](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/b7411f48a03358071bb6b33557f00d56ac99a40b))
* **tx-rdf-core:** the output of a resolved input carries its datum ([b3e6876](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/b3e68763e807026f79a0f431fc228915ce37253b))

## [0.6.6.0](https://github.com/lambdasistemi/cardano-ledger-rdf/compare/v0.6.5.0...v0.6.6.0) (2026-12-21)

### Packages

* cardano-ledger-rdf 0.6.6.0
* tx-rdf-core 0.5.7.0
* tx-rdf-rules 0.5.1.0

### Features

* **tx-rdf-core:** the asset-flow view shows deposit and refund rows ([2d508d7](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/2d508d7e4573e2b0948d8e373a3053959bf8c1b3))
* **tx-rdf-core:** the asset-flow view shows deposits paid and refunded ([1f66109](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/1f66109a4fe1bb4e0921a7a006b2fd80473dba7e))

## [0.6.5.0](https://github.com/lambdasistemi/cardano-ledger-rdf/compare/v0.6.4.0...v0.6.5.0) (2026-12-21)

### Packages

* cardano-ledger-rdf 0.6.5.0
* tx-rdf-core 0.5.6.0
* tx-rdf-rules 0.5.1.0

### Features

* **tx-rdf-core:** an address with a pointer stake reference has a pointer edge ([463a541](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/463a541bb4427386257d95c5ee0294567a245e06))
* **tx-rdf-core:** a pointer stake reference is distinguishable from no stake reference ([fdf4c0d](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/fdf4c0d951f29dbf69a1a821b164c296228ee8db))

### Bug Fixes

* **tx-rdf-core:** the rule names the script by the kind of its credential and its bytes ([1b8d325](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/1b8d3251ce0ad15460c09f9dd3509c4d345280e2))
* **tx-rdf-core:** the overlay loader keeps the literal properties of a Turtle entity ([b7af7e1](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/b7af7e1cecec48fb049b7288f748ca15ec5a0d38))
* **tx-rdf-core:** Turtle prefixes resolve where they are written and identifier fields of any literal form are checked ([8acedce](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/8acedce1b615a9475df029c76ec8b3114d9d9529))
* **tx-rdf-core:** the loader reads Turtle fields by their IRI and keeps the end of a statement ([3a40dea](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/3a40dea3b632956375113097f1e1b121ec2acb0a))
* **tx-rdf-core:** the overlay loader keeps the literal properties of a Turtle entity ([ca8537a](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/ca8537a4a6c3e176c96bc8e6c9645e5c4c7dfbf1))

## [0.6.4.0](https://github.com/lambdasistemi/cardano-ledger-rdf/compare/v0.6.3.0...v0.6.4.0) (2026-12-21)

### Packages

* cardano-ledger-rdf 0.6.4.0
* tx-rdf-core 0.5.5.0
* tx-rdf-rules 0.5.1.0

### Features

* **tx-rdf-core:** asset class nodes carry their policy and asset name ([7bdb856](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/7bdb856cbeffde3b435e82d70d9310abb0d2c9df))
* **tx-rdf-core:** an output's assets as one triple per asset ([a67b331](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/a67b33140aac381dbea3ad36d692dcad1a59abf5))
* **tx-rdf-core:** an output's assets as one triple per asset ([6419e18](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/6419e188656edc063a158980a05441fb6d21572d))

## [0.6.3.0](https://github.com/lambdasistemi/cardano-ledger-rdf/compare/v0.6.2.0...v0.6.3.0) (2026-12-20)

### Packages

* cardano-ledger-rdf 0.6.3.0
* tx-rdf-core 0.5.4.0
* tx-rdf-rules 0.5.0.0

### Features

* **tx-rdf-core:** a redeemer leads to what it drives and its data carries its plutus data ([0bfe832](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/0bfe8320e5e96811627f5bcfe65bed8eabe68ff7))
* **tx-rdf-core:** redeemers are linked to what they drive and typed by the package's blueprints ([5970d77](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/5970d778d8c9866fe646f2d0d6e3b1d4ae788dc5))

## [0.6.2.0](https://github.com/lambdasistemi/cardano-ledger-rdf/compare/v0.6.1.1...v0.6.2.0) (2026-12-20)

### Packages

* cardano-ledger-rdf 0.6.2.0
* tx-rdf-core 0.5.3.0
* tx-rdf-rules 0.5.0.0

### Features

* **tx-rdf-core:** decode every datum into its plutus data structure ([26be476](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/26be4762b277d2439f6c58b7967b9651384187e7))
* **tx-rdf-core:** every datum is decoded into its plutus data structure ([824f830](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/824f830a11c61d4d6973975b5f425af15f45472d))

### Bug Fixes

* **tx-rdf-core:** keep the plutus data structure apart from the typed decoding ([efabed3](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/efabed33c61f5cd106e1d532b6cfbbf6ee1f53b1))

## [0.6.1.1](https://github.com/lambdasistemi/cardano-ledger-rdf/compare/v0.6.1.0...v0.6.1.1) (2026-12-20)

### Packages

* cardano-ledger-rdf 0.6.1.1
* tx-rdf-core 0.5.2.1
* tx-rdf-rules 0.5.0.0

### Bug Fixes

* **tx-rdf-core:** the view reader reads the escapes of a string literal ([8c2aea9](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/8c2aea9d446cc4a6ff26ffe71cf44e15c22d916c))
* **tx-rdf-core:** the view reader refuses an escape it does not know ([27a981f](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/27a981f913c80943ff158d92143dad8db50a0732))
* **tx-rdf-core:** the view reader reads escaped string literals ([92c1404](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/92c140443c97498084b5c876de5269e2f32deda1))

## [0.6.1.0](https://github.com/lambdasistemi/cardano-ledger-rdf/compare/v0.6.0.0...v0.6.1.0) (2026-12-20)

### Packages

* cardano-ledger-rdf 0.6.1.0
* tx-rdf-core 0.5.2.0
* tx-rdf-rules 0.5.0.0

### Features

* **tx-rdf-core:** asset-flow renders the treasury donation row after the fee ([d6f38de](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/d6f38def24cf1b0be66cbfb148ced6718718a765))
* **tx-rdf-core:** the asset-flow view shows the treasury donation ([b0945bc](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/b0945bc3ce91ede635a71cb41b3d12c229fcc228))

## [0.6.0.0](https://github.com/lambdasistemi/cardano-ledger-rdf/compare/v0.5.2.0...v0.6.0.0) (2026-12-20)

### Packages

* cardano-ledger-rdf 0.6.0.0
* tx-rdf-core 0.5.1.1
* tx-rdf-rules 0.5.0.0

### Breaking Changes

* name the new Filter constructor as breaking ([cc185ff](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/cc185ff019542938c2bbdc1206fbc1e1c7037115))

### Features

* **rules:** sh:targetClass selects the instances of a class ([3682588](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/36825887183569e667dc402fe8e3e310d7e978a6))
* **rules:** || in FILTER ([c730d6a](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/c730d6a1d33748b68d00842baedb353fbac36bc4))
* rule subset reads sh:targetClass and || in FILTER ([08f1afd](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/08f1afdd9d62762aeca843cff31dddabf9581089))

### Bug Fixes

* **rules:** charge every operand of a nested || ([9d59539](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/9d595398eff833b9b0766126ef2d450d656ae592))

## [0.5.2.0](https://github.com/lambdasistemi/cardano-ledger-rdf/compare/v0.5.1.0...v0.5.2.0) (2026-12-20)

### Packages

* cardano-ledger-rdf 0.5.2.0
* tx-rdf-core 0.5.1.1
* tx-rdf-rules 0.4.3.0

### Features

* **rules:** accept SELECT DISTINCT in rule queries ([169f8ae](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/169f8aec51a9703369b675a0678656ba1a315a23))
* **rules:** integer arithmetic in FILTER, through the SPARQL expression grammar ([fb5bc0a](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/fb5bc0a942d868baf11a7af8e27a1f56da5c6e0f))
* **rules:** subqueries and SUM with GROUP BY in rule queries ([9c1945a](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/9c1945a05f52aff09464b33b2a065d9eb94a0c5f))

### Bug Fixes

* overlay loader accepts cardano:hasIdentifier IRIs ([7e5f90b](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/7e5f90b7ee66f9d4f88ab9f0fde39dde08988694))
* **rules:** name IRI function calls and report refusals where they start ([61a8771](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/61a8771b10d47083668af14a5414d58e33d2ea44))
* **rules:** scope of totals, bounds per SELECT, call names, bare subqueries ([30f2e38](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/30f2e388ccc120817862a1453392ebe876e730cf))
* **rules:** refuse the subqueries SPARQL would answer differently ([df3d1e3](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/df3d1e37368a5adaf708a571edaa0b871e645664))

## [0.5.1.0](https://github.com/lambdasistemi/cardano-ledger-rdf/compare/v0.5.0.0...v0.5.1.0) (2026-12-18)

### Packages

* cardano-ledger-rdf 0.5.1.0
* tx-rdf-core 0.5.1.0
* tx-rdf-rules 0.4.2.0

### Features

* rule set package version 1, its specification and loader ([c7ab2c6](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/c7ab2c6944b37d3f6682cc22738f8f20dc333747))
* cq-rdf reads rule set packages (shacl --rules, rules check, rules id) ([e3c3c0c](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/e3c3c0c7ffe8b8b42c97198748daa65c723660fc))

## [0.5.0.0](https://github.com/lambdasistemi/cardano-ledger-rdf/compare/v0.4.0.0...v0.5.0.0) (2026-12-18)

### Packages

* cardano-ledger-rdf 0.5.0.0
* tx-rdf-core 0.5.0.0
* tx-rdf-rules 0.4.1.0

### Breaking Changes

* asset-flow renders one named transaction with input rows ([9cd0481](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/9cd0481914cf491be3a90e05a2774e9ede581f99))
* decide blank-node scoping by name family, not spelling ([5e4b12d](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/5e4b12df3bc7f695b9485905744969b66f2a8f31))

### Features

* split tx-rdf-core package ([c283f1f](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/c283f1f3dee583330558cfbdc34d458f5956eaa9))
* emit flat txoutref join keys ([1ef103a](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/1ef103a923dc64fae7ef94cafd6e18665fefbb91))
* emit per-entity network literals ([1c2e893](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/1c2e893d114fe335548b9cd9ec3e8538254c3573))
* type voting-procedure voter identifiers ([6a8d60d](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/6a8d60d41ce3af69f3ce2f4aa8a69ce7032fda73))
* check SHACL SPARQL rules in Haskell with a Jena differential ([943af19](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/943af19ac9c6cb0c0b3d15c035e2dce60f23c69d))
* run cq-rdf shacl on the Haskell checker and drop Java ([2c08cfb](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/2c08cfbf916af8879fba2dc8141c2b73788b7558))
* add a library consumer of tx-rdf-core and tx-rdf-rules as a flake check ([20ffe9f](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/20ffe9fdda9b62b538e740ae82ce77778d25532e))
* **release:** version each package and record how to pin a release ([ee9ed26](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/ee9ed26f7fd7d3ccea83e6d78aadbd5077a4ed9c))

### Bug Fixes

* **tx-rdf-core:** scope positional blank nodes by the full transaction id ([789ff98](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/789ff98ca5489fc8e0851af1594b4cc8e233b19d))
* **tx-rdf-core:** name address nodes from the full serialised address ([e329b5a](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/e329b5a5c35b123acb63d0b13151fc5d77d441f8))
* **release:** classify a merge commit by what it changes ([ed63bad](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/ed63bada141134845364ad1b2b3e01652c38a0e7))

## [0.4.0.0](https://github.com/lambdasistemi/cardano-ledger-rdf/compare/v0.3.0.0...v0.4.0.0) (2026-06-10)

This release completes the builder-ownership inversion ([#86](https://github.com/lambdasistemi/cardano-ledger-rdf/issues/86)): the transaction-builder DSL now has a single home in `cardano-tx-tools:tx-build`, and this library's public API is purely RDF.

### Breaking Changes

* **Builder modules removed from the public API**: `Cardano.Tx.Build`, `Cardano.Tx.Balance`, `Cardano.Tx.Evaluate`, `Cardano.Tx.Witnesses`, `Cardano.Tx.Deposits`, `Cardano.Tx.Scripts`, `Cardano.Tx.Credentials`, and `Cardano.Tx.Inputs` are deleted ([#88](https://github.com/lambdasistemi/cardano-ledger-rdf/pull/88)). Downstream consumers should depend on the `cardano-tx-tools:tx-build` public sub-library, which exposes the same modules as the canonical copy.
* **`Cardano.Tx.Ledger` removed**: the `ConwayTx` type alias now lives in `Cardano.Tx.Decode`; import it from there.
* **Integration policy**: `cardano-tx-tools` consumes `cq-rdf` output at the CLI boundary (pipes); it never links this library. Recorded in both READMEs to keep the cross-repo dependency graph acyclic.

### Features

* **release:** use shared linux artifacts ([65c74a5](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/65c74a5047396c3ab505b3b614a754d59ae295e9))
* **emit:** decode transaction metadata into generic cardano: RDF ([e115fc7](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/e115fc78a14236aa786f569d93749d26a20bd745))

### Bug Fixes

* **emit:** trace vocab against the owned ontology, drop kmaps-pin allowlist ([27b68fc](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/27b68fc0f8eda2f8b2f66db7728781888e60bbea))
* **checks:** drop deleted builder modules from haddock coverage ([72d2685](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/72d2685ee4ca1dd327ae370d038be86c40e1bb98))

## [0.3.0.0](https://github.com/lambdasistemi/cardano-ledger-rdf/compare/v0.2.5.0...v0.3.0.0) (2026-05-30)

This release lands epic [#66](https://github.com/lambdasistemi/cardano-ledger-rdf/issues/66) — the runtime/app separation. The on-disk shape every operator depends on changes; see Breaking Changes.

### Breaking Changes

* **CLI rename**: `tx-graph` → `cq-rdf` with four subcommands (`overlay` / `body` / `blueprint` / `shacl`). The old `tx-graph` name remains for one release as a compatibility wrapper (a Darwin-friendly unwrapped binary that dispatches to legacy mode via `getProgName`); invoking `tx-graph --rules X` emits a stderr deprecation warning pointing at the new pipe.
* **Vocab split**: `cardano:` namespace retains only ledger primitives. Treasury overlay predicates moved to `treasury:` (`treasury:OffChainEntity`, `treasury:Attestation`, `treasury:paidVia`, `treasury:attests`, `treasury:ipfs`, `treasury:role`). Existing SPARQL queries that used `cardano:paidVia` etc. must rewrite their prefixes.
* **Overlay YAML**: operator-authored YAML files (formerly `rules.yaml`) now require an `imports:` block when they use non-cardano predicates. Without `imports: [treasury]`, keys like `paid-via:` fail the parser with `MissingImportForKey`. Emitted overlay TTL declares `owl:imports` for each resolved ontology.
* **Case-study package layout**: every case study migrated to `overlay.yaml` + `README.md` + optional `blueprints/` + optional `shapes/`. The per-case `pipeline.sh` orchestrator scripts are deleted; reproduce is a documented Unix pipe (no `cq-rdf build` meta-orchestrator and no `recipe.yaml` — both explicitly rejected during design).

### Features

* **vocab:** split treasury overlay predicates out of cardano namespace (#67) ([0e06dc0](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/0e06dc0214555ff1cedadec19f0f9ab738e2a0b2))
* **cli:** split tx-graph into cq-rdf subcommands (#68) ([2a6aff6](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/2a6aff65cdb2288f471fce18b2aa1da311e85ebe))
* **rules:** overlay YAML imports + emitted owl:imports (#72) ([94c1c24](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/94c1c24e4223378333762f5d7f39f92cc97cdf45))
* **shapes:** SHACL invariants first-class — self-swap + attested-disbursement (#71) ([3bd45fa](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/3bd45fa31a7003447b572ea13a1a6296b543e97f))

### Bug Fixes

* **release:** Darwin aarch64 cq-rdf tarball self-contained (no Nix store dangling refs) (#74) ([ceb7a66](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/ceb7a66802321d3abf8b1b630ff08c0e20e5545f))

### Documentation

* **case-studies:** migrate to declarative package layout, delete every `pipeline.sh`; canonical reproduce pipe documented per case-study README (#73) ([1872753](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/1872753))
* **docs:** ontology accessibility + vocab tests; new `vocab/{cardano,treasury}/index.md` landing pages so declared base IRIs dereference instead of 404; new `scripts/vocab-accessibility.py` self-testing gate wired as `nix build .#checks.x86_64-linux.vocab-accessibility`; reproduce pipe smoke against real Blockfrost mainnet for May 2026 case study (#75) ([8d0eeba](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/8d0eeba))

## [0.2.5.0](https://github.com/lambdasistemi/cardano-ledger-rdf/compare/v0.2.4.0...v0.2.5.0) (2026-05-29)

### Features

* **demo:** end-to-end pipeline demo with rules + blueprints + cross-tx SPARQL on real mainnet (#62) ([cd7a9dd](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/cd7a9dd3d86572a3623e69145d3f632ed27e7e1b))

### Documentation

* **demo:** per-scope value-out and per-settlement swap-rate queries; wallet outflow ties to `SUM(cardano:hasFee)` exactly (#64) ([9f15abd](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/9f15abdea76bfa5804e9b718d4b4c2da84088d28))
* **case-studies:** replace fantasies with verified SPARQL — drop fabricated `cardano:hasLatticeRole`, fix Q5 `amaru:` prefix and Q6 truncated bech32, correct fee narrative (`71ff129b` 1.572508 ADA, not the 4-of-4 contingency disburse), label sidecar analyses (#64) ([9f15abd](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/9f15abdea76bfa5804e9b718d4b4c2da84088d28))

## [0.2.4.0](https://github.com/lambdasistemi/cardano-ledger-rdf/compare/v0.2.3.0...v0.2.4.0) (2026-05-29)

### Features

* **rules:** TxId + GovActionId leaf types for keys+bytes shape (#38) ([ab11c43](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/ab11c43131a0c94865d48dcd31463ad33e85a326))
* **vocab:** port TTL + OWL 2 RL validation gate from cardano-knowledge-maps (closes #40) (#43) ([0df38e5](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/0df38e59181ef56fba71c44b8e5220657bf75107))
* **tx:** typed native_script tree walker (multisig + timelocks) (#48) ([02a9f04](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/02a9f04fc166e815c4a860b8f99ff39d378611fb))
* **tx:** emit auxiliary data body + isValid flag (#51) ([6933c45](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/6933c45cd91197f05adaa673b928dfcbe66a8065))
* **tx:** typed certificate tree walker (stake + DRep + pool + committee) (#52) ([8257e48](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/8257e48fa240612db7636d85eede823509e592bc))
* **tx:** emit body fields 21 (current_treasury_value) and 22 (donation) (#53) ([3e264be](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/3e264bed40702e4a4e93c6bcb4f616c2025c5834))
* **tx:** typed governance-action walker (parameter_change + update_committee + new_constitution + hard_fork_initiation) (#54) ([8a2e95c](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/8a2e95c78d19e8a72c8fc3d5d09c2502b18593c1))
* **emit:** promote content-addressed bnodes to IRIs for cross-response composability (#57) ([4ef6b1a](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/4ef6b1a46d721411616c6b2f12c943d995502ad4))
* **tx-graph:** remove batch mode; single-CBOR-in, single-Turtle-out (closes #59) (#60) ([ba271f7](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/ba271f7653bc1d1bc8049141e89759af13766b90))

## [0.2.3.0](https://github.com/lambdasistemi/cardano-ledger-rdf/compare/v0.2.2.0...v0.2.3.0) (2026-05-27)

### Features

* **vocab:** import transactions.ttl + serve at /vocab/cardano (IRI still old) ([bd33594](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/bd335946cda439966bb50cd97267f6e05a648c96))
* **vocab:** re-host vocab IRI to cardano-ledger-rdf ([fcc4121](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/fcc4121cfe1dab2aa8825198cd99e077e34c382c))
* **emitter:** typed gov_action_id sub-block on votes (mirror TxOutRef pattern) ([2bab0dd](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/2bab0dd5f4a41452b0f8119cc8283c476aa39652))
* **emitter:** typed proposal_procedure shell (deposit + return_address + anchor) ([69836d0](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/69836d08d89f64cfe569254c26631dc7e0922dae))
* **emitter:** typed TreasuryWithdrawals body (recipient + lovelace + guard policy) ([67da0a1](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/67da0a1cf43c38b4cd0445d14ac1ba51779f4161))
* **emitter:** tx-graph lattice-mode --in-dir + --out FILE (single merged Turtle) ([e9b7a95](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/e9b7a9525564a3dc5846c96b735e18698940c73b))

### Bug Fixes

* **ci:** release-planner back to ubuntu-latest ([777f494](https://github.com/lambdasistemi/cardano-ledger-rdf/commit/777f49464f18284d7a53e439fac380a5d015d2d9))

## [0.2.2.0](https://github.com/lambdasistemi/cardano-ledger-rdf/releases/tag/v0.2.2.0) (2026-05-26)

### Features

* Initial `cardano-ledger-rdf` repository extraction from the graph/RDF surface of `cardano-tx-tools`.
* Ship the RDF pipeline executables: `tx-fetch`, `tx-graph`, and `tx-view`.
* Keep `tx-graph` as a pure local transformation over operator rules plus transaction CBOR lattices.
* Keep `tx-view` as the packaged projection layer over generated Turtle graphs.
* Port Linux AppImage/DEB/RPM and Darwin/Homebrew release automation for the three RDF executables only.

### Removed

* Do not ship `tx-inspect`, `tx-diff`, `tx-sign`, `tx-validate`, or `cardano-tx-generator` from this repository.
* Drop the node-to-client resolver sublibrary and generator sublibrary from this package.

### Notes

`cardano-tx-tools` remains the downstream home for generic transaction
applications. It may depend on this repository when those applications
consume `tx-graph` output.
