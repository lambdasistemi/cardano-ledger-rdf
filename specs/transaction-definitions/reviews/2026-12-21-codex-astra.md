## A. The signer supplies p (option 2)

The useful signing verdict is **“this transaction implements the intent I approved.”** Proposer-supplied parameters establish consistency between two things the proposer controls. A perfectly correct disbursement to the wrong beneficiary still passes.

Amaru already has a suitable starting point. `amaru-treasury-tx/transactions/2026/network_compliance/2026-08-21-disburse-cyber-castellum-august-2026/intent.json` specifies the beneficiary address, amount, unit, policy, token and network. The signer must independently approve or obtain that intent. Receiving it alongside T establishes no independent authority.

**Strongest objection.** Option 2 excludes useful spontaneous proposals where the signer first learns the intended payment during review. It also introduces an intent distribution and approval workflow outside the RDF standard. Option 1 supports those workflows and makes the verdict independently reproducible from the proposal alone.

| Option | Format cost |
|---|---|
| Proposer | K declares a typed parameter schema. W carries values. The verdict must faithfully display every material parameter for human approval. |
| Signer | Same schema, plus a separate trusted input, deterministic parameter encoding, refusal on missing or ambiguous values, and parameter identity in the verdict. Examples must supply p separately. |

Version 1 supports neither parameter schemas nor parameterised examples (`docs/rule-set-package.md:47–61,75–84`). Keep the Amaru JSON adapter outside the generic format. Permit proposer-supplied values for inspection, with an explicit distinction between membership and agreement with approved intent.

## B. The weakest assumption is separation of authority

The experiment combines T, the effect registry, K’s role declarations and W into **one undifferentiated RDF graph** (`experiment-internal-movement/run.sh:17,28–32`). The coverage and role shapes obtain their authoritative declarations from that same graph (`shapes/coverage.shacl.ttl:99–105`, `shapes/roles.shacl.ttl:90–99`).

Consequently, the experiment establishes its result only under an unstated assumption that W contains exclusively well-formed claims. Pinning the package directory alone does not establish that property.

Make W a closed, separately parsed input. Validate its permitted predicates, cardinalities and references before joining it with trusted data. The verifier should own the transaction root and role registry.

Two further design issues:

- **Composition is not automatically monotone.** Adding effects preserves effect-set inclusion. It does not establish that every accepted K′ transaction satisfies K (`decision-record.md:42–44`). Require preservation of inherited obligations and define how a K′ witness projects to K.
- **Accounting requires quantitative constraints.** The current `payerChange` checks credential correspondence and absence of native assets, with no lovelace accounting (`shapes/roles.shacl.ttl:52–78`). Treasury conservation deserves an explicit, independently tested invariant.

## C. Factual corrections

- **Mints already have a semantic key.** `decision-record.md:158–161,193` overstates the emitter gap. `tx-rdf-core/src/Cardano/Tx/Graph/Emit/Project.hs:2365–2412` connects each mint through `mintsAsset` and `hasIdentifier` to an asset class identified by policy and asset-name bytes. The experimental registry lacks a two-hop key mechanism. A new emitter identity is unnecessary for that case.
- **The base-list omissions are incomplete.** The emitter exposes the optional body `networkId` (`Project.hs:1326–1338`), absent from both `base-effects.ttl` and the decision record’s candidate table.
- **The harness does not verify the reported reasons.** `run.sh:15–20` compares exit statuses, prints discrepancies and does not propagate them as a failing suite. The eleven reported outcomes are observational evidence. I reviewed them statically and did not rerun them.
