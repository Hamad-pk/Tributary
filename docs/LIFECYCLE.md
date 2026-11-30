# Lifecycle

States: `PendingReport`, `Open`, `Failed`, `Active`, `Completed`, `Abandoned`.
Times use `block.timestamp`. Exact boundaries are listed per transition and each has a boundary test.

| Transition | From to | Caller | Guard | Effect |
|---|---|---|---|---|
| T1 `createCampaign` | none to PendingReport | creator | goal and duration in bounds; bond at least 5% and at most 100% of goal; contentHash non-zero; token receipt equals bond | stores baseline tier, `reportDeadline = now + reportWindow` |
| T2 `submitReport` | PendingReport to Open | anyone | `now <= reportDeadline`; signature by current auditor; campaignId, contentHash, policyVersion match; `now <= expiry`; tier at most High; `expiry - issuedAt` at most 24 hours; campaign still PendingReport (one report only) | `tier = max(baseline, report)`, `deadline = now + duration` |
| T3 `openWithoutReport` | PendingReport to Open | anyone | `now > reportDeadline` | `tier = High`, `deadline = now + duration` |
| T4 `contribute*` | Open to Open | backer (not creator) | `now < deadline`; amount at least minimum; `raised + amount <= goal`; receipt equals amount | adds shares, `raised += amount`, `locked += amount`; tokens arrive by `transferFrom` or by EIP-3009 `receiveWithAuthorization` with nonce `keccak256(id, salt)` |
| T5 `finalize` | Open to Active | anyone | `raised == goal` (contributions can never push `raised` above `goal`, so this holds at or before the deadline) | `liveShares = raised`, `lastProgressAt = now` (`locked` already equals `raised`: it grows with every contribution) |
| T6 `finalize` | Open to Failed | anyone | `now >= deadline` and `raised < goal` | `liveShares = raised` so backers can be refunded via `exit` (C4) |
| T7 `requestRelease` | Active to Active | creator | no release pending; tranches left; at least one backer still in | `claimableAt = now + challengeWindow(tier)`, `lastProgressAt = now` |
| T8 `claimTranche` | Active to Active or Completed | creator | release pending and `now >= claimableAt` | credits `owed` with `liveShares * (next - previous cumulative) / 10000`, computed now from the backers still in; `k += 1`; the last tranche sweeps everything still locked, the state becomes Completed and history may be credited (TIER-6) |
| T9 `markAbandoned` | Active to Abandoned | anyone | `now > lastProgressAt + idleLimit`; tranches left; `liveShares > 0` | fixes bond pool and `liveSharesAtAbandon`, increments creator's abandoned count |
| T10 `exit` | Failed, Active or Abandoned (state unchanged) | backer with shares | contribution not yet exited | credits `owed` per SPEC section 6; shares removed |
| T11 `reclaimBond` | Completed, Failed, or Active with no live shares | creator | bond not yet settled | credits `owed` with the bond, marks settled |
| T12 `withdraw(to)` | any | holder of `owed` | `owed > 0` | zeroes `owed`, then transfers |

Rules that apply everywhere:
- A report cannot be accepted after the campaign leaves PendingReport (SAFE-7, SAFE-2).
- Once Open, the tier never changes (SAFE-2).
- `exit` is never available in PendingReport or Open (design D-4), and never blockable by any role (SAFE-5).
- `Completed` and `Abandoned` are final; `Failed` can still be exited and reclaimed.
- Events are emitted for every transition so the frontend can reconstruct state with 1000-block reads.
