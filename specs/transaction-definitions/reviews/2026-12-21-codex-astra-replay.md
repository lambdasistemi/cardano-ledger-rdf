## A. Single use

**Require the approved intent to name at least one mandatory spending input.** Every acceptable realisation must consume that same `TxOutRef`. The ledger then guarantees at most one successful realisation, even if different signing quorums approve competing bodies. K checks input membership without consulting chain history, preserving decision 1.

| Approach | Assessment |
|---|---|
| Exact treasury inputs | Sufficient, but unnecessarily freezes selection. One mandatory input suffices. |
| Unique ID in metadata | Useful for audit. Two candidates can collect signatures before either ID appears on chain. Even complete history cannot prevent that race. |
| Validity window | Useful expiry bound. Both candidates can settle within it. |

There is no existing intent-consumption mechanism in the pinned validators. SundaeSwap ignores the spending datum and reads the script-hash registry from **reference inputs**. Disbursement checks retained value, expiration and permissions. Neither consumes an approval record (`treasury-contracts@8a3183c`, `validators/treasury.ak:29–55`, `lib/logic/treasury/disburse.ak:21–50`). A dedicated one-use approval UTxO would work but requires provisioning it.

**Strongest objection — approval becomes stale through unrelated activity.** Reorganize is the first operational failure. It sorts by descending lovelace and `pickBatch` shrinks the selection against measured execution limits (`Build/Reorganize.hs:165–195,267–281`). This is real churn. May batch 04 consumed batch 03’s remainder and planned its own remainder for batch 05 (`transactions/2026/network_compliance/65bfd939…/summary.md:6–9,32–47`). An independently approved disbursement can lose its anchor meanwhile.

**Withdraw breaks the treasury-input rule outright.** The validator expressly forbids treasury and vendor spending inputs (`lib/logic/treasury/withdraw.ak:28–43`). Bind its wallet input instead (`Build/Withdraw.hs:102–118`). For swap-cancel and swap-rerate, bind the original order references (`Build/SwapCancel.hs:90–108`, `Build/SwapRerate.hs:112–143`). Require fresh approval when replacing an anchor.

## B. C is insufficient

The actual metadata already contains more than finding 9 suggests, including `scope_owners` and deployment references (`journal/2026/metadata.json:2–19`, `Metadata.hs:45–74`). It still lacks the authenticated policy semantics.

The permissions validator is **PRAGMA’s**, while the treasury validator is SundaeSwap’s (`assets/plutus/README.md:8–13`). PRAGMA reads an NFT-authenticated inline datum containing four dynamic `MultisigScript` values. Reorganize requires the scope owner, contingency any owner. Disburse requires the owner plus another, contingency all four (`amaru-treasury@99600d8`, `validators/permissions.ak:32–67`, `lib/scope.ak:31–38,75–120,128–201`).

Extend C with the authenticated scopes datum, NFT identity, and verified binding between parameterised validators and action-specific approval rules. Evaluate approvals against that policy and recheck T against the same pinned state. Refuse unsupported multisig forms. Swap uses Disburse; cancellation uses the order datum’s separate policy (`Tx/SwapWizard.hs:536`, `Tx/SwapCancel/Datum.hs:126–162`).

## C. Decision 10 fits the pipeline, with changes

The wizard already emits `intent.json` before `tx-build` constructs T (`README.md:10–21,105–122`). But it selects treasury and wallet inputs first, and ordinary disbursement automatically requires only the owner plus whatever extras were supplied (`Tx/DisburseWizard.hs:841–851,1163–1198`).

Split economic approval from build instructions. Have the wizard propose canonical p including network, K/C identities, economic terms and mandatory anchor. Collect and verify detached policy approvals before building. Let the builder choose remaining inputs and balancing details. Require every transaction signer to verify those approvals, anchor and complete `(T,W)` agreement before issuing the existing ledger witness. Intent signatures cannot replace transaction witnesses.
