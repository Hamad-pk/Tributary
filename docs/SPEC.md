# SPEC v0

Status: **APPROVED v0 by owner delegation** (see DESIGN-DECISIONS, Decision authority). Every number
marked **[P-n]** is an engineer's decision with a reason; it changes only by a written decision. Facts about Aevum and tUSD8 come only from
[CHAIN-FACTS](CHAIN-FACTS.md). Decisions and alternatives are in
[DESIGN-DECISIONS](DESIGN-DECISIONS.md); trust analysis is in [ACTORS-AND-TRUST](ACTORS-AND-TRUST.md).

## 1. What Tributary is

Crowdfunding in tUSD8. A creator opens a campaign with a goal, a deadline and a bond. A
deterministic on-chain rule computes a baseline risk tier from verifiable facts. An auditor key
may sign a risk report that can only **raise** that tier. The final tier selects a fixed tranche
schedule. Money reaches the creator tranche by tranche, each only after a challenge window in
which any backer can exit with their pro-rata share of the funds still locked. The AI never
touches funds.

Non-goals (stated so nobody assumes them): no milestone verification, no identity checks, no
upgradeability or pause switch in Tributary, no multi-token support, no secondary market, no
fiat. Whether a creator's promises are true is **not** verified on-chain.

## 2. Roles

Backer, Creator, Auditor (signing key), Governor (rotates the auditor, optional, see C7),
Observer (anyone who calls permissionless functions). Details and worst cases are in
ACTORS-AND-TRUST.

## 3. Lifecycle

```
createCampaign
     |
 PendingReport --(submitReport by anyone, valid auditor signature)--> Open (tier = max(baseline, report))
     |
     +--(reportWindow elapsed: openWithoutReport by anyone)--------> Open (tier = High)

 Open --(finalize, raised == goal or deadline reached)-->  Active   (goal met)
                                                      -->  Failed   (goal not met)

 Active --(requestRelease, challenge window, claimTranche) x N-->  Completed
 Active --(idle past limit: markAbandoned by anyone)------------>  Abandoned

 Failed / Active / Abandoned: backers call exit at any time (Open: no exit)
 Completed or Failed or (Active with no live backers): creator may reclaimBond
 Abandoned: bond is split among the backers still holding shares
```

Boundary rules (each gets an exact-boundary test): `contribute` allowed while
`now < deadline`; `finalize` allowed when `now >= deadline` or `raised == goal`;
`claimTranche` allowed when `now >= claimableAt`; `markAbandoned` allowed when
`now > lastProgressAt + idleLimit`.

## 4. Parameters (all proposals)

| ID | Parameter | Proposed value | Reason |
|---|---|---|---|
| P-1 | Tiers | Low < Medium < High | Three is the smallest set that shows the idea; ordering drives the max rule |
| P-2 | Cumulative release schedule (basis points of each backer's contribution) | Low `[4000,7000,10000]`, Medium `[2500,5000,7500,10000]`, High `[2000,4000,6000,8000,10000]` | Riskier means smaller, more numerous releases; every first release is at most 4000 (the 40% cap) |
| P-3 | Challenge window before a tranche can be claimed | Low 2 days, Medium 4 days, High 7 days | Riskier means longer time for backers to react |
| P-4 | Creator bond | at least 5% of goal (500 bps) | Real skin in the game without making small creators impossible |
| P-5 | Goal bounds | 1 to 100,000 tUSD8 | Testnet faucet gives 5 tUSD8 per address, so demos need small goals |
| P-6 | Minimum contribution | 0.01 tUSD8 (10,000 units, 6 decimals) | Blocks dust spam |
| P-7 | Funding duration bounds | 1 to 60 days | Normal crowdfunding range |
| P-8 | Report window | 24 hours | Auditor service has a day; after that fail-safe to High |
| P-9 | Idle limit before abandonment | 30 days after the last finalize, request or claim | Generous; abandonment is a serious outcome. The constructor requires it to exceed the longest challenge window, so a creator who requests promptly can always claim before anyone can abandon them |
| P-10 | Baseline rules | see section 5 | Only on-chain facts, so anyone can recompute |
| P-11 | History credit | a campaign counts as completed only if, at completion, at least 3 distinct backers are still in with stakes totalling at least 5 tUSD8 | Friction against trivial reputation farming; not a sybil defence |
| P-12 | Report validity | signed `expiry` at most 24 hours after `issuedAt` | Limits stale or replayed reports |

**Enforced time-parameter ceilings:** `reportWindow` is at most 1 day; `minDuration` and
`maxDuration` are each at most 60 days; `idleLimit` is at most 30 days; and each challenge
window is at most 7 days. The constructor rejects values above these ceilings. Existing lower
floors and parameter relationships remain in force. Production values in this table sit within
these limits; compressed demo values remain valid.

The contract stores timestamps and deadlines as `uint64`. Every conversion from
`block.timestamp` and every addition that produces a stored deadline is checked; out-of-range
values revert instead of truncating or wrapping.

**Demo deployments** pass compressed windows to the constructor, but the contract enforces floors
(D-6): every window at least 30 seconds, funding duration at least 60 seconds, idle limit at
least 120 seconds. The frontend reads the parameters on-chain and shows a demo-mode banner.

**Demo funding.** The owner can obtain only 5 tUSD8 and 1 tQDAY from the faucet, so the demo reuses
the same tokens: payouts and bonds are withdrawn and passed on to the next actor. Goal, contribution
and history thresholds are constructor parameters with floors: minimum goal at least 0.1 tUSD8,
history minimum raised at least 0.1 tUSD8, history minimum backers at least 2. Demo values: minimum
goal 0.5, minimum contribution 0.01, history minimum raised 0.5, history minimum backers 2.
Production defaults stay as in the table above.

## 5. Baseline tier rules [P-10]

Inputs, all from chain state: creator's completed count `c`, abandoned count `a`, largest
completed goal `m`, this campaign's goal `g` and bond `b` in bps of goal.

1. If `a >= 1` then High.
2. Otherwise start from history: `c >= 2` gives Low, `c == 1` gives Medium, `c == 0` gives High.
3. If `b >= 2000` (20% bond), improve one tier (High to Medium, Medium to Low).
4. If `c >= 1` and `g > 3 * m`, worsen one tier (growth limit).
5. Result is the baseline, stored at creation and never recomputed for that campaign.

## 6. Accounting rules (exact)

Let `contribution[i]` be backer i's contribution, `liveShares` the sum over backers who have not
exited, `cum[k]` the cumulative schedule in bps, and `k` the number of tranches already claimed.

- **Exit payout** = `contribution[i] * (10000 - cum[k]) / 10000` (integer floor). In Failed,
  `k = 0` so the refund is 100%. In Abandoned, the backer also receives
  `contribution[i] * bondPool / liveSharesAtAbandon`.
- **Tranche amount** = `liveShares * (cum[k+1] - cum[k]) / 10000`. Backers who exited during the
  challenge window therefore shrink the tranche automatically.
- **Dust**: the last tranche sweeps whatever is still locked; if an exit makes `liveShares`
  zero, that last exiter takes everything still locked.
- **Pull ledger**: exits, claims and bond returns only credit `owed[account]`.
  `withdraw(to)` zeroes `owed` first, then transfers.
- **Token calls**: tUSD8 is called only in `createCampaign`, `contribute*` and `withdraw`.
- **Strict incoming receipt**: every incoming transfer checks the contract balance delta and
  reverts unless it equals the requested amount.
- **Strict outgoing receipt**: every withdrawal checks both the contract's exact debit and the
  recipient's exact balance increase. A token that withholds a recipient-side fee causes the
  withdrawal to revert, preserving the caller's owed balance.
- **Donations**: tokens sent directly to the contract are never credited to anyone.

## 7. Functions (cards are written per increment)

| Increment | Function | Caller | Summary |
|---|---|---|---|
| C1 | `createCampaign(goal, duration, bond, contentHash)` | creator | pulls bond, stores baseline tier, state PendingReport |
| C1 | `baselineTier(creator, goal, bond)` view | anyone | deterministic baseline |
| C2 | `submitReport(id, report, signature)` | anyone | EIP-712 check, tier = max(baseline, report), state Open |
| C2 | `openWithoutReport(id)` | anyone after report window | tier High, state Open |
| C3 | `contribute(id, amount)` | backer, not the creator | approve plus transferFrom |
| C3 | `contributeWithAuthorization(id, amount, validAfter, validBefore, salt, v, r, s)` | backer or relayer | EIP-3009 receive, nonce bound to campaign (D-5) |
| C3 | `finalize(id)` | anyone | Active or Failed |
| C3 | `withdraw(to)` | any account with `owed` | pull payout |
| C4/C6 | `exit(id)` | backer | credits `owed`, once per backer |
| C5 | `requestRelease(id)`, `claimTranche(id)` | creator | sets `claimableAt`, then credits `owed` |
| C6 | `markAbandoned(id)` | anyone after idle limit | state Abandoned, bond pool fixed |
| C6 | `reclaimBond(id)` | creator | credits `owed` if bond is not distributed |
| C7 | `proposeAuditor`, `executeAuditor`, `cancelAuditor` | governor | timelocked, cannot touch funds |

The constructor takes `(token, auditor, params)`; the auditor address must be non-zero.

## 8. Auditor report (frozen later in AUDITOR-SPEC)

EIP-712 typed data: `campaignId`, `contentHash` (must equal the hash stored at creation), `tier`,
`flags` (bitmap from a fixed enum, informational only), `policyVersion` (must equal the
contract's), `issuedAt`, `expiry`. One report per campaign. A report below the baseline is
accepted but ignored by the max rule.

## 9. Constraints that come from the chain (all verified, see CHAIN-FACTS)

- CF-1: Shanghai only. TSTORE and MCOPY fail, so no transient storage and no library that uses it.
- CF-2: tUSD8 is an upgradeable proxy whose admin is a plain key. Tributary can limit accounting
  damage but cannot prevent a freeze or an upgrade. This is a stated limitation.
- CF-3: `eth_getLogs` ranges of at most 1000 blocks; HTTP polling only; about 1 second blocks.
- CF-4: Both legacy and EIP-1559 transactions are accepted.

## 10. Requirement IDs (first draft, expanded in later documents)

| ID | Rule |
|---|---|
| TIER-1 | Baseline is a pure function of on-chain state per section 5 |
| TIER-2 | Final tier = max(baseline, report); never lower than baseline |
| TIER-3 | No report within the report window means High |
| TIER-4 | Report `policyVersion`, `campaignId` and `contentHash` must match |
| TIER-5 | Every schedule's first cumulative value is at most 4000 |
| ACC-1 | Token balance is at least owed plus locked plus held bonds |
| ACC-2 | `locked` is at least `liveShares * (10000 - cum[k]) / 10000`, off by at most one unit per exit |
| ACC-3 | Total ever paid out never exceeds total contributions plus bonds |
| ACC-4 | A backer exits at most once per campaign |
| SAFE-1 | State changes only along the lifecycle in section 3 |
| SAFE-2 | Tier is fixed once a campaign is Open |
| SAFE-3 | Creator cannot receive more than `liveShares * cum[k+1] / 10000` in total |
| SAFE-4 | A bond is never both returned to the creator and distributed |
| SAFE-5 | While a backer holds shares in Failed, Active or Abandoned, no role can block their exit |
| AUTH-1 | Only the auditor key can produce an accepted report |
| AUTH-2 | Only the creator can request, claim or reclaim |
| AUTH-3 | No role can move tokens except by crediting and then withdrawing from its own `owed` |
| AUTH-4 | The governor can only rotate the auditor, after the timelock |
| AUTH-5 | A creator cannot contribute to their own campaign (limitation: other addresses can) |
| TIER-6 | A campaign earns history credit only if, when it completes, at least `historyMinBackers` distinct backers have not exited and their stakes together are at least `historyMinRaised` |
| ACC-5 | Tokens sent directly to the contract are never credited to anyone |
| ACC-6 | Every incoming transfer is checked by balance delta and the call reverts unless it equals the requested amount |
| ACC-7 | `owed` is zeroed before any token transfer in `withdraw` |
| ACC-8 | Every withdrawal debits the contract and credits the chosen recipient by exactly the owed amount; a mismatch reverts without consuming the owed balance |
| SAFE-6 | Time boundaries are exactly as in LIFECYCLE and each has a boundary test |
| SAFE-7 | At most one report is accepted per campaign, and only while PendingReport |
| SAFE-8 | The constructor enforces the demo floors; no window or threshold can be set below them |
| AUTH-6 | `withdraw` only ever pays the caller's own `owed` |
| AUTH-7 | A contribution authorization is bound to its campaign and can only be used through the payee path |
| SAFE-9 | `createCampaign` enforces goal bounds, duration bounds, a non-zero content hash, and a bond of at least 5% and at most 100% of the goal, with no rounding in the creator's favour |
| SAFE-10 | Contributions are accepted only while a campaign is Open and before its deadline, for at least the minimum amount, and never so that the total raised exceeds the goal |
| SAFE-11 | Constructor time parameters cannot exceed the documented ceilings; timestamp conversions and stored-deadline additions are checked before narrowing to uint64 |

## 11. Owner decisions

The owner delegated every design decision to the engineer, so P-1 to P-12 and D-1 to D-10 are
approved as written (see DESIGN-DECISIONS, Decision authority). Answers received:

1. Demo funds: 5 tUSD8 and 1 tQDAY. Handled by reuse and lower demo thresholds (section 4).
2. Governor: the deployer key, documented as a centralisation point.
3. C7 (auditor rotation) stays until time actually slips.

License holder: Hamad-pk (LICENSE and NOTICE). Still open: any other team members for the README author list and the hackathon registration.
