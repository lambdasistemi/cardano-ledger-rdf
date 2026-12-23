# Transaction definitions: decision record

Status: brainstorm outcome, 2026-12-20. Not a spec; input to one.

## Thesis

A signer receives a checkable statement, not a score:

> Under context C, transaction T is a **correct member** of kind K, as
> witnessed by W.

K is a rule set package (pinned by identity), C is the context (the overlay
and anything else the rules read beyond the body), and W is a witness supplied
by whoever proposes T. The signer accepts only if every role constraint in K
holds and every effect of T is claimed exactly once by W.

## Decisions

| # | Decision |
|---|---|
| 1 | The standard covers **intent**, not **validity**. Validity stays with the ledger; K never needs the UTxO set, protocol parameters or the slot. |
| 2 | The verdict is "T is a correct member of K under C", for a pinned C. |
| 3 | **Closed accounting**: every effect of T is explained by K, or T is not a member. There is no open mode. |
| 4 | **Extension is composition**: an extended kind K′ is a new published package that refines K. |
| 5 | Explanation is **explicit**: role triples assign each effect a role defined by K. |
| 6 | The role triples are a **witness W supplied by the proposer**. K only checks W; it never derives roles, so the rule engine stays validation-only. |
| 7 | The **effect list** has a base fixed by the vocabulary. Packages may **add** effects, never remove them. |
| 8 | A kind **takes parameters** (beneficiaries, amounts, destination scope): the verdict is "T is a correct K(p) under C", e.g. "a correct disburse of Y to X". Per-transaction values are parameters; stable facts (owners, scripts, treasury addresses) are context. |
| 9 | **The signer's own parameters come first.** The base verdict is "T realises the intent p that I hold"; a signer builds from p and checks T against p. Parameters supplied by someone else are governed by decision 10. |
| 10 | **The builder is untrusted.** In multisig, the parameters p carry their own approvals (signatures by the owners named in C) before T exists; anyone may build T; every signer checks T against the approved p. The signed intent is a first-class artifact of the format. |
| 11 | **An approved intent names one anchor input** that every realisation must spend, so the ledger allows at most one. The anchor is chosen by kind: a treasury input for disburse and reorganize, the wallet input for withdraw, the order being cancelled for swap-cancel and swap-rerate. A lost anchor needs fresh approval. |
| 12 | **An owner approves an intent with a CIP-8 signed message** over the intent's hash, made with the owner key named in the scopes datum. Approval is off chain. A verification step outside the rule engine checks the signatures and supplies "owner N approved p" as a fact; the proposer can never supply that fact. |

## Consequences that are now load-bearing

- **Emitter completeness.** Every body field of T becomes an effect in the
  graph, or T is refused. A field the walker drops is a place to hide a
  payload. Today this is assumed, not proven.
- **One coverage check, owned by the format.** "Every effect claimed exactly
  once" is a fixed check run on every (T, W) before any package rule. Package
  authors write role constraints only, never their own coverage check.
- **Tight roles.** Coverage proves an effect is claimed, not that its
  constraints are strict. A loose role (`change` = "goes to some address")
  lets W label anything as change. Each role carries its own violating
  example, not only each rule.
- **Monotone composition.** Because packages add effects and never remove
  them, K′'s effect list contains K's, and refining can only make the check
  stricter.
- **Added effects are produced, not derived by rules.** A semantic effect
  (a datum field changing, a treasury balance changing) is put in the graph
  by the emitter, the blueprint decoder or the overlay loader, never by the
  package's own rules.

## Base effect list: to settle

Candidates from the Conway body. Each one excluded is a deliberate blind
spot and must be written down as one.

| Field | Effect? |
|---|---|
| outputs | yes |
| spent inputs | yes |
| mints and burns | yes |
| certificates | yes |
| withdrawals | yes |
| votes, proposals | yes |
| treasury donation | yes |
| required signers | open |
| validity interval | open (effect or constraint) |
| collateral, collateral return | open |
| reference inputs | open (read, not effect?) |
| fee | open |
| auxiliary data / metadata | open; self-reference if W travels there |
| network id (`networkId`, optional in the body) | open |

## Open, with the constraint each one carries

| Open item | Constraint whatever the answer |
|---|---|
| Where W travels (metadata or sidecar file) | W is one graph format regardless of how it travels; the check never looks at how it arrived. W is bound to T by content (effect IRIs derived from T's transaction id), so a W for another transaction is refused by coverage. |
| Which wallets and hardware devices can make the CIP-8 signature with an owner key | To check before the format is fixed. |
| How C is pinned | For an approved intent, by p itself (experiment 4). The verdict names the identity of C: (K identity, C identity, T, W) → accept or refuse. |
| How K′ names K (format v2) | K′'s manifest names K's identity, and K′'s identity covers it. |
| Diamonds (two extensions of one K composed) | To decide: forbid and require a new package, or define a merge. |
| Spec 113 (value conservation) | Rename if it is an intent property (balance change of the treasury); drop if it duplicates the ledger. |

## Falsifying experiment

On the `internal-movement` package and one satisfying transaction:

1. Write W by hand: a role for every effect in the base list.
2. Write the coverage check in the current SPARQL subset.
3. The check must refuse each of these:
   - T with one extra output
   - a W that claims one effect twice
   - a W that leaves one effect unclaimed
   - a W written for another transaction
4. A deliberately loose role must be caught by a violating example per role.

If step 2 cannot be written in the subset, the format needs its own coverage
engine.

## Campaign

Apply the thesis to the transaction kinds our repositories already build,
to measure how far closed, witnessed definitions reach before extending.

Per kind, record:

| Question | Answer shape |
|---|---|
| Effects present | subset of the base list |
| Roles needed | names, with the constraint of each |
| Semantic effects needed beyond the body | datum fields, balances, … and who would produce them |
| Context C needed | overlay entries, resolved inputs, blueprints |
| Can W be written by hand today? | yes / no, and what blocks it |
| Coverage check outcome on the four refusals | pass / fail per refusal |
| Verdict | definable now / definable with named additions / out of reach |

Candidate repositories (transaction builders):

- `amaru-treasury-tx`: disburse, reorganize, withdraw (calibration point; the
  `internal-movement` package and the Amaru treasury case study exist)
- `cardano-mpfs-offchain`: Merkle Patricia Forestry fact operations
- `singular`: registry identities and application state
- `cardano-keri`, `simple-cardano-keri-wallet`: identifier anchoring, wallet spends
- `tipping-board`: tip postings
- `cardano-secret-ballot`: ballot submission and close
- `cardano-wallet-tools`: consolidation, balancing

## Experiment 1: witnessed internal movement (2026-12-20)

Files: `experiment-internal-movement/` (`run.sh` runs every case). Subject:
the satisfying example of the `internal-movement` package, transaction
`a9b369244d7cd1e2807db56e680d70fc508f0ecc81aec2a057b2600c3e5bdaf5`
(10 treasury inputs, 1 fee input, 4 reference inputs, 3 outputs, a zero
withdrawal, 2 required signers, collateral, metadata label 1694).

| Case | Expected | Result | Fired by |
|---|---|---|---|
| A: T with its witness (27 claims) | accept | accept | none |
| 0: control, no witness | refuse | refuse | every effect unclaimed |
| B: one extra output, witness unchanged | refuse | refuse | coverage: unclaimed output |
| B2: extra output claimed as `payerChange` | refuse | refuse | role: does not pay a fee-funding credential |
| C: one output claimed twice | refuse | refuse | coverage: claimed more than once |
| D: withdrawal unclaimed | refuse | refuse | coverage: unclaimed withdrawal |
| D2: auxiliary data unclaimed | refuse | refuse | coverage: unclaimed singleton |
| E: T's witness checked on another transaction | refuse | refuse | claims about a transaction not under check, plus every effect of the other transaction unclaimed |
| F: treasury input claimed as `feeFunding` | refuse | refuse | role constraint |
| G: fee claimed with an output role | refuse | refuse | role not allowed on that effect |
| L: B2 with a loose `payerChange` ("has an address") | accept (control) | accept | none: only a violating example per role catches it |
| H: extra output, and the witness also declares the attacker a treasury entity | refuse | **accept (false accept)** | none: finding 12 |

### Findings

1. **The coverage check fits the current SPARQL subset.** It needs no
   aggregates: `FILTER NOT EXISTS`, `!=` on terms and variable predicates
   are enough. The base list of effects is data (`base-effects.ttl`), so
   adding effects is adding triples. A separate coverage engine is not
   needed.
2. **Effect identity is the first emitter gap.** Inputs, collateral and
   reference inputs are blank nodes; a separately carried witness names
   them by `txOutRef`, withdrawals by account, and validity interval,
   collateral return and auxiliary data as one-per-transaction singletons.
   **Certificates, votes and proposals are blank nodes with no key known
   here**: a witness carried apart from the graph cannot name them. Not
   exercised (this transaction has none). Mints are blank nodes too, but
   reach a stable asset-class IRI in two hops (`mintsAsset` then
   `hasIdentifier`, `tx-rdf-core/src/Cardano/Tx/Graph/Emit/Project.hs`,
   `emitMint`): they need a two-hop key in the effect list, not a new
   emitter identity. (Corrected after the Codex Astra review.)
3. **Context gaps leave roles unconstrained.** `approver` (required
   signers): C has no list of approvers. `scriptReference` (reference
   inputs): reference inputs are not resolved in the graph. `note`
   (metadata): the content is not checked. These roles are claimed but
   loose, which is exactly the hole case L shows.
4. **The kind is misnamed.** The "internal movement" example is a disburse
   to another treasury (metadata event `disburse`, to swap for USDM): its
   definition as K is narrower than the name says.
5. **Not in the base list: redeemers, script data hash, auxiliary data
   hash.** Redeemers choose the validator action, so they carry intent;
   they are covered by the script data hash in the body. Whether they are
   effects is open.
6. **Limit of the evidence:** attacks were graph edits, not re-emitted
   transactions. The coverage check's subject is the graph, so this tests
   the check, not the emitter.

## Campaign wave 1: amaru-treasury-tx (2026-12-20)

Source: survey of `/code/amaru-treasury-tx` at `ccfd2432` (read-only, no
builds). The tool builds 12 kinds, not 3. Verdicts use the decisions above
and the findings of experiment 1.

| Kind | Effects beyond the shared ones | What blocks a tight definition | Verdict |
|---|---|---|---|
| Reorganize | ≥2 treasury inputs at one address; 1–2 continuing outputs at that address | reference-input and withdraw-zero roles need C entries the book lacks | **definable now**, with C extended; its core rule is conservation of treasury value |
| Disburse, ADA (and contingency) | beneficiary outputs; remainder carries every asset | beneficiary and amount are per-transaction parameters; the `Disburse` redeemer amount must equal Σ beneficiaries, and redeemers are not effects | definable **with parameters and redeemers** |
| Disburse, USDM | one beneficiary with USDM; redeemer carries the USDM quantity | as ADA disburse | definable with parameters and redeemers |
| Withdraw | reward withdrawal at full balance; out[0] to the treasury | no required signers; after building, `addWithdrawalToChange` adds the rewards to change, unexplained (a lead, not investigated) | definable now; the change role would test the lead |
| Swap | order outputs with inline datums (pool, cancel policy 2-of-4 owners, destination = treasury) | roles need typed datum fields (CIP-57 blueprint of the Sundae order) | definable **with typed datums** |
| Swap-cancel | spends one Sundae order with `Cancel` | signers come from the order datum; needs the typed datum of a *resolved* input | definable with typed datums |
| Swap-rerate | cancels M orders, re-offers M; no treasury output | pairing each cancelled order with its replacement | definable with typed datums plus a pairing rule; hardest |
| 7 devnet init kinds | mints, certificates, a treasury-withdrawal proposal | certificates and proposals are blank nodes with no key; mints need a two-hop key (experiment finding 2) | **out of reach** until certificates and proposals are keyed; low priority (devnet only) |

### Findings

7. **Kinds take parameters.** "Disburse" alone cannot make the beneficiary
   role tight: any address satisfies "a beneficiary". The useful claim is
   "T is a correct disburse of Y to X", so the definition is parameterised
   and the parameters (beneficiaries, amounts, destination scope) are part
   of what is witnessed. Label 1694 metadata already carries some of them
   (event, destination label), on chain and signed.
8. **Redeemers are effects.** The `Disburse` redeemer amount must equal the
   beneficiaries' total, and `Cancel`/`Reorganize` choose the validator
   action. Leaving redeemers out of the base list hides the intent the
   validator enforces. Resolves open item "redeemers" toward yes, keyed by
   purpose and index.
9. **The book is an incomplete C.** It names owners, treasury addresses and
   script hashes. Missing: deployed-at reference UTxOs, reward accounts,
   the registry policy, USDM and Sundae identifiers. With owners present,
   the `approver` role becomes tight (signer ∈ owners of the source scope).
10. **Spec 113 is an intent property.** Reorganize is correct exactly when
    treasury value is conserved across the treasury inputs and continuing
    outputs. Keep it, renamed to treasury value conservation.
11. **Typed datums move from optional to required** for the swap family:
    every role of an order output is a constraint on datum fields.

## Review: Codex Astra (2026-12-21)

Full text: `reviews/2026-12-21-codex-astra.md`. Read-only, given the record
and the experiment without the author's leaning on the pending question.

12. **The witness can forge context (confirmed, case H).** The experiment
    joins T, the effect list, K's role list and W into one graph, and the
    checks read their trusted declarations from that graph. A W that adds
    `[] a cardano:Entity ; cardano:hasIdentifier <attacker>` makes an extra
    output to the attacker pass as a treasury destination: exit 0. Any
    predicate is open to W: entities, `wit:Role`, `im:on`, `eff:keyedBy`,
    even facts about T. **Requirement: W is parsed apart and closed**: only
    claim triples (`wit:of`, `wit:effect`, `wit:key`, `wit:role`) with fixed
    cardinalities, rejected before it is joined with T, C and K. The
    verifier, not W, owns the transaction root and the role list.
13. **Composition is not monotone by effect inclusion alone.** K′ adding
    effects does not make every K′-accepted transaction K-acceptable; K′
    must keep K's role constraints, and a K′ witness must project to a K
    witness. Decision 4 needs this as a checked property.
14. **Roles need quantities.** `payerChange` checks the credential and the
    absence of assets but not the amount (`shapes/roles.shacl.ttl`); the
    original package rule did. Value conservation per role is part of
    tight roles.
15. **`run.sh` now fails on any unexpected result** (it only printed
    them before); negative control: flipping case A's expectation makes
    the suite exit 1.

On the pending question (who supplies p), Astra's position: **the signer**,
because proposer-supplied p only proves consistency between two things the
proposer controls; a correct disburse to the wrong beneficiary passes. Its
strongest objection: that excludes spontaneous proposals and puts an intent
approval workflow outside the format. Its suggestion: the format declares a
typed parameter schema either way; proposer-supplied values allowed for
inspection, with the verdict distinguishing "member of K(p)" from "agrees
with an approved intent". Package format v1 supports neither parameter
schemas nor parameterised examples.

## Parameters in multisig (2026-12-21, settled by decisions 10 and 12)

The travelling intent was chosen: owners sign p, and every signer checks T
against the approved p. The analysis that led there:

Decision 9 settles the case where the signer holds p. On a treasury, most
signers did not build the transaction: a disburse needs the scope owner and
co-signers, a contingency disburse all four owners. For every signer but
the builder, T arrives from someone else, so the co-signers' parameters
must be related to the builder's p.

Shapes examined:

| Shape | Each co-signer checks T against | Composition |
|---|---|---|
| Independent intents | p each holds from a shared approval (e.g. a committee decision pinned by identity) | none: verdicts are independent, all must accept |
| Travelling intent | the builder's p, which arrives with T | p becomes an artifact co-signers sign; multisig moves from T to p |
| Partial intents | the part each signer is responsible for (amount, beneficiary, scope) | the parts must agree where they overlap; a conflict refuses |

## Replay of an approved intent (2026-12-21, settled by decision 11)

With an untrusted builder (decision 10), one approved intent p can be
realised by two transactions spending different treasury UTxOs; every
signer checks each against the same p and both pass. The ledger prevents
spending a UTxO twice, not an intent twice.

| Approach | Single use enforced by | Cost |
|---|---|---|
| p names the exact treasury inputs it spends | the ledger: once spent, p cannot be realised again | inputs fixed at approval; a UTxO that moves in between invalidates p |
| p carries a unique id that T writes into its metadata (label 1694) | the signer, refusing an id already realised on chain | C needs the chain history of realised ids |
| p carries a validity window containing T's validity interval | nothing: narrows the window only | replay inside the window |

Related: the approval policy for p (who must approve, what threshold) must
agree with the on-chain permissions script that already decides who signs T.

### Review: Codex Astra on replay (2026-12-21)

Full text: `reviews/2026-12-21-codex-astra-replay.md`. Claims below are
Astra's, with its citations; not yet verified in this session.

- **One mandatory anchor input suffices.** p names one `TxOutRef` every
  realisation must spend; the ledger then allows at most one. Naming all
  inputs freezes selection for nothing. Metadata ids cannot close the race
  (two candidates collect signatures before either lands); windows only
  bound expiry. No intent-consumption mechanism exists in the pinned
  validators (`treasury-contracts@8a3183c`).
- **The anchor is kind-specific.** Withdraw: the validator forbids treasury
  inputs (`lib/logic/treasury/withdraw.ak:28-43`), so anchor the wallet
  input. Swap-cancel and swap-rerate: the order references.
- **Staleness breaks first in reorganize**: `pickBatch` churns treasury
  UTxOs (batch 04 consumed batch 03's remainder), so an approved disburse
  can lose its anchor; replacing an anchor needs fresh approval.
- **C lacks the approval policy.** The permissions validator (PRAGMA)
  reads an NFT-authenticated inline datum of four `MultisigScript`s:
  reorganize needs the scope owner, contingency any owner; disburse needs
  the owner plus another, contingency all four
  (`amaru-treasury@99600d8`, `validators/permissions.ak:32-67`,
  `lib/scope.ak`). C must include that authenticated datum. Correction to
  finding 9: `journal/2026/metadata.json` already has `scope_owners` and
  deployment references; the book is the incomplete part.
- **Decision 10 fits the pipeline** with one split: the wizard already
  emits `intent.json` before `tx-build`, but bundles economic terms with
  input selection. Split approval (network, K and C identities, economic
  terms, anchor) from build instructions. Intent approvals do not replace
  transaction witnesses.

## Experiment 2: parameterised, witnessed disburse (2026-12-21)

Files: `experiment-disburse/` (`run.sh` runs every case and exits 1 on any
unexpected result; negative control: flipping case A's expectation exits 1).
Subject: mainnet transaction
`4f64f292d2b8d74f9bade3bdcafb92302b79b6589208147c995e55057b7696b4`, the
Cyber Castellum August 2026 disburse of 18,750 USDM from
`network_compliance`, from the amaru-treasury-tx archive with its producers.
p is written from its `intent.json`; C from `journal/2026/metadata.json`.

Verification is two steps: the witness **alone** must pass a closure check
(only claim triples, one of each predicate per claim), then T + C + p + K + W
must pass coverage and the disburse shapes.

| Case | Expected | Result | Refused by |
|---|---|---|---|
| A: T, its witness, the signer's intent | accept | accept | none |
| 0: no witness | refuse | refuse | coverage; intent payment unrealised |
| N: no intent / N2: two intents | refuse | refuse | intent presence check |
| H: witness declares the attacker a treasury (experiment 1's hole) | refuse | refuse | closure |
| H2: witness declares a new role | refuse | refuse | closure |
| H3: one claim with two roles | refuse | refuse | closure |
| P1: signer intends another beneficiary | refuse | refuse | beneficiary role; intent payment unrealised |
| P2: signer intends another amount | refuse | refuse | beneficiary role; USDM conservation |
| P3: intent anchored on a UTxO T does not spend | refuse | refuse | anchor |
| P4: only the scope owner signs | refuse | refuse | approval policy (owner plus another) |
| P5: the beneficiary paid twice | refuse | refuse | payment realised twice; lovelace conservation |
| P6: remainder short of USDM | refuse | refuse | USDM conservation |
| P7: validity later than the intent allows | refuse | refuse | window role |
| P8: reference input not a deployment of the scope | refuse | refuse | scriptReference role |
| P9: treasury input claimed as fee funding | refuse | refuse | feeFunding role; lovelace conservation |

### Findings

16. **Closure fixes the forged-context hole in the current subset.**
    Checking W alone before joining refuses every forged triple (H, H2,
    H3); no new engine is needed.
17. **Parameters make the roles tight.** Beneficiary address, asset and
    quantity, the anchor, the validity bound, the scope's deployments and
    its permissions account are all checked against p or C. In experiment 1
    the reference input, approver and withdrawal roles were loose; here they
    are not.
18. **Conservation is the intent property that carries a disburse.**
    Treasury USDM and lovelace are conserved across treasury inputs,
    beneficiary and remainder (`SUM` subqueries, spec 113's subset). This
    settles the rename: treasury value conservation.
19. **Still loose or unmodelled:**
    - The approval policy is hand-coded ("scope owner plus another owner",
      from the review's reading of `permissions.ak`), not read from the
      authenticated permissions datum.
    - The redeemer (its `Disburse` amount) is not checked: redeemers are
      not yet effects.
    - The metadata content is not compared with the intent's rationale.
    - Intent approvals (decision 10) are not exercised: p is trusted as
      the signer's own file, which is decision 9's base case only.
20. **Tooling gap.** `cq-rdf body` emits the body only. The graph with
    resolved inputs needed a throwaway rule set package and
    `emit-package-example.hs` in `cabal repl`. A verifier needs one command
    for T + producers + overlay.
21. **Limit of the evidence.** P4, P5, P6 are graph edits. P1–P3, P7 and P8
    vary p or C against the real graph.

## Closing experiment 2's gaps (2026-12-21)

Same subject and runner (`experiment-disburse/run.sh`, now 28 cases). The
runner now reports a crash (any exit other than 0 or 1) as ERROR, never as
a refusal; before, a broken shape would have passed every refusal case.
Controls: a wrong expectation exits 1; a broken shape gives 22 ERROR cases
and exits 1.

| Case | Expected | Result | Refused by |
|---|---|---|---|
| R1: withdrawal redeemer unclaimed | refuse | refuse | coverage: unclaimed redeemer |
| R2: one redeemer releases more USDM than the intent | refuse | refuse | disburseAction: asset amount |
| R3: one redeemer releases other lovelace | refuse | refuse | disburseAction: lovelace ≠ beneficiaries' total |
| R4: one redeemer is `Reorganize`, not `Disburse` | refuse | refuse | disburseAction: constructor 3 |
| R5: withdrawal redeemer claimed as disburse | refuse | refuse | disburseAction: not a treasury input |
| Q1: T does not reference the scopes UTxO | refuse | refuse | approval: scopes UTxO not referenced |
| Q2: scopes UTxO without the scopes NFT | refuse | refuse | approval: NFT |
| Q3: datum names another owner for the scope | refuse | refuse | approver role; scope owner did not sign |
| Q4: datum owner is not a single-key signature | refuse | refuse | approval: unsupported multisig form |
| M1: intent says `withdraw`, metadata `disburse` | refuse | refuse | note: body.event |
| M2: intent names another destination | refuse | refuse | note: body.destination.label |
| M3: an extra metadata label (674) | refuse | refuse | note: label not 1694 |

### Findings

22. **Redeemers are effects, keyed by what they are for**: a spend
    redeemer by its input's `TxOutRef`, a withdrawal redeemer by the
    account. A redeemer for anything else cannot be claimed and refuses.
    The disburse redeemer is checked against p: action `Disburse`
    (constructor 3), lovelace equal to the beneficiaries' total, asset
    entries equal to the intent, no other asset. Settles finding 8.
23. **The approval policy is read from the chain.** Owners come from the
    datum of the scopes UTxO, which T must reference and which must carry
    the `amaru 2026 scopes` NFT; non-signature multisig forms are refused
    as unsupported. The datum is cut from the producer transaction, whose
    output IRI carries the txid the emitter computes from the body, so the
    file authenticates itself against the out-ref. The per-action rule
    ("scope owner plus another") still lives in K, transcribed from the
    validator as the review cited it (`permissions.ak`); finding 33 checks it
    against the contract.
24. **Metadata: short fields compared, long fields not.** `event`, `label`
    and `destination.label` must equal the intent's; any label other than
    1694 refuses. Description, justification and reference URIs are split
    into chunks of at most 64 bytes, and the subset has no string
    concatenation: either the intent carries the same chunks or the subset
    grows `CONCAT`.
25. **Emitter gap: reference inputs are not resolved.** The scopes UTxO had
    to be cut from its producer's graph and linked by out-ref in C
    (`ctx:scopes ctx:utxo`). The emitter should resolve reference inputs
    like spent inputs.

### Still open after this

- Intent approvals by several owners (decision 10): the signature is a
  CIP-8 message (decision 12), exercised in experiment 4.
- Per-asset totals across several beneficiaries (this transaction has one;
  the redeemer check compares one intent payment).
- The other kinds of wave 1. (The contingency policy is experiment 3.)

## Experiment 3: the contingency disburse under the same package (2026-12-21)

Subject: mainnet transaction
`18d57a4f104df4cc776104ce626958e2110122392e4c4c7671edc8861b48452e`, the
contingency scope disbursing 205,000 ADA to the network_compliance treasury,
signed by all four owners. Runner: `experiment-contingency/run.sh`. It uses
**the same package K, context C and scopes datum as experiment 2**; only the
graph, the intent and the witness are its own.

Changes to K and C so one package serves both scopes:

- C names each scope's approval rule (`ctx:approval`): `ownerPlusOne` for the
  four operating scopes, `allOwners` for contingency. K checks the rule C
  names, and refuses a scope with no rule it knows.
- K checks a beneficiary's lovelace against the intent when the intent pays
  ADA (`int:lovelace`).
- K keeps every treasury asset the intent does not pay whole in the
  remainder.

Experiment 2 still passes all 28 cases after these changes.

| Case | Expected | Result | Refused by |
|---|---|---|---|
| A: the transaction, its witness, its intent | accept | accept | — |
| C1: three of the four owners sign | refuse | refuse | approval: every owner |
| C2: the signer intends 200,000 ADA | refuse | refuse | beneficiary: lovelace |
| C3: the signer intends another payee | refuse | refuse | beneficiary; payment not realised |
| C4: the intent names network_compliance as the scope | refuse | refuse | permissions account; deployments |
| C5: the remainder is 1,000 ADA short | refuse | refuse | lovelace conservation |
| C6: C has no approval rule for the scope | refuse | refuse | approval: no known rule |

Control: a wrong expectation for case A exits 1.

### Findings

26. **One package covers both scopes; the difference lives in C.** The
    approval rule is a property of the scope, so C states it. K holds the
    finite set of rules it can check, and refuses any other (fail closed).
    The rules were transcribed from the review's reading of the validator;
    finding 33 checks them against it.
27. **The intent may pay ADA or an asset; K checks whichever it names.**
    This transaction has no USDM. The USDM conservation check holds
    vacuously, and the check that unpaid assets stay whole is what guards
    the treasury's other holdings.
28. **The witness for a second instance was mechanical.** The 21 claims
    were written by a script from the graph. The role vocabulary of
    experiment 2 needed no change.

## A false accept in experiment 2, closed (2026-12-22)

The USDM intent stated no lovelace, and K compared lovelace only when the
intent did. A builder could move 100 ADA from the treasury remainder to the
beneficiary, adjust the redeemers to agree, and be accepted: conservation
held and the redeemers matched the outputs. K now refuses a payment that
states no lovelace, and experiment 2 has two more cases (30 in all):

| Case | Before | Now | Refused by |
|---|---|---|---|
| L1: 100 ADA more to the payee, redeemers agree | accept | refuse | beneficiary: lovelace |
| L2: the payment states no lovelace | accept | refuse | beneficiary: no lovelace stated |

29. **A term the intent omits must refuse, not pass.** A comparison against
    an absent parameter is vacuous. The intent closure of experiment 4
    requires every term, so the same gap cannot reopen elsewhere in p.

## Experiment 4: intents approved by their owners (2026-12-22)

Implements decisions 10 and 12. Runner: `experiment-approved-intent/run.sh`,
on the transactions of experiments 2 and 3. The owners' key hashes are
replaced by throwaway test keys in the graph, the witness and the scopes
datum; no real owner signed anything.

- **Bytes.** An approved intent is a file of N-Triples without blank nodes,
  lines sorted, no duplicates. Payments have names. It states the network
  and the identities of K and C (the rule-set package identity).
- **Signature.** Owners sign the text
  `cardano-transaction-intent-approval:v1:sha256:<hash of the bytes>` as a
  CIP-8 message, in the form CIP-30 `signData` returns.
- **Verification.** Witness closure; intent closure; signatures, outside the
  rule engine, giving `apr:approvedBy` facts; then the rules. Approval rules
  are added to K by composition and apply the scope's own policy to p.

| Case | Expected | Result | Refused by |
|---|---|---|---|
| A: contingency intent, all four owners | accept | accept | |
| S1, S2, S3: none; three of four; one owner twice | refuse | refuse | rules: every owner |
| S4: a stranger in place of an owner | refuse | refuse | rules: every owner |
| S5: the stranger puts the owner's address in the header | refuse | refuse | signatures: address and key |
| S6: altered signature | refuse | refuse | signatures |
| S7: approvals of another intent | refuse | refuse | signatures: other intent |
| S8: approved for 200,000 ADA, T pays 205,000 | refuse | refuse | rules: beneficiary |
| F1: forged approval in the witness | refuse | refuse | witness closure |
| F2: forged approval in the intent | refuse | refuse | intent closure |
| F2c: F2 without the intent closure (control) | accept | accept | |
| I1: intent bytes not canonical | refuse | refuse | signatures: form |
| I2: intent without expiry | refuse | refuse | intent closure |
| I3, I4: C or K changed after approval | refuse | refuse | signatures: identity |
| B: USDM intent, scope owner and one more | accept | accept | |
| B1, B2: only the scope owner; two others | refuse | refuse | rules: owner plus one |

Controls: a wrong expectation exits 1. A verifier that cannot start gives
ERROR in every case that reaches it, and exits 1.

### Findings

30. **p needs a closure as much as W does.** F2c shows it: without one, an
    intent that states its own approval is accepted with three owners.
31. **Pinning K and C in p works, and is strict.** Any edit to either, even a
    comment, invalidates the approval. It settles how C is pinned for an
    approved intent; which edits should survive is open.
32. **Refusal needs its own exit code.** Python exits 1 when a script cannot
    start, which the runner first counted as a refusal. The signature step
    now refuses with 3.

### Still open after this

- Whether the owners' wallets and hardware devices can make this signature
  with an owner key, and what they show the signer: a hash is not readable.
- Revoking an approval before its expiry, other than by spending the anchor.
- Several beneficiaries, and the other kinds of wave 1.

## The owner rules checked against the contract (2026-12-23)

Until now K's approval rules came from the review's reading of the PRAGMA
permissions validator. They were compared with the source,
`amaru-treasury@99600d8`: `validators/permissions.ak` and `lib/scope.ak`,
both unchanged on that repository's `main` at `2ff6872`.

| | Contract, for `Disburse` | K and C |
|---|---|---|
| Operating scope | its owner and any one other owner | same (`ownerPlusOne`) |
| Contingency | all four owners | same (`allOwners`) |
| Order of the datum's fields | core development, ops and use cases, network compliance, middleware | same (`ownerField` 0 to 3) |
| A single-key owner approves | the key is a required signer | same |
| `Disburse` | constructor 3 of the treasury redeemer | same |

**The source is what is deployed.** Built from that commit with Aiken
1.1.21, with the scopes policy and each scope applied, the five scripts have
the hashes of the reference scripts in outputs 0 to 4 of transaction
`25ba96f5…1095`. Two changes were needed to build: the inline tables of
`aiken.toml` put on one line, and the test-only `aiken-lang/fuzz` pinned to
v2.2.0 instead of `main`.

**The owners are single keys today.** The scopes UTxO `11ace24a…cf54#0` was
unspent on 2026-12-23, as reported by Koios. It carries the scopes NFT, and
its datum holds four `Signature` values, equal to the owners in
`journal/2026/metadata.json`.

33. **The approval rules of K are those of the contract, for `Disburse`.**
    K is stricter in one respect: the contract accepts any `MultisigScript`
    as an owner, and K refuses all but a single key. If an owner moves to
    another form, K refuses valid transactions until it supports that form.

Not covered: K's other rules against the SundaeSwap treasury validator, and
the other actions. For reorganize the contract asks for the scope owner
alone, or any one owner for contingency; it never allows `Fund`.
