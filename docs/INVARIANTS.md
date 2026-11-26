# Invariants

Properties checked by Foundry invariant tests with a state-aware handler. The handler mixes valid
actions, invalid calls, boundary time jumps and direct token donations, and counts how often each
action actually ran so a suite cannot pass by doing nothing (a test fails if any action's hit count is zero).

Handler actions: `create`, `submitReport`, `openWithoutReport`, `contribute`, `contributeAuth`,
`finalize`, `requestRelease`, `claimTranche`, `exit`, `markAbandoned`, `reclaimBond`, `withdraw`,
`donate` (direct token transfer), `warp` (including exact boundaries), `invalidCall`.

| Property | IDs | Plain-language statement | Handler actions that can break it |
|---|---|---|---|
| Solvency | ACC-1, ACC-5, ACC-7 | The token balance is always at least what is owed, locked or held as bonds; donations never count | donate, withdraw, exit, claimTranche, reclaimBond |
| Share conservation | ACC-2, ACC-3, ACC-4 | Locked funds match live shares and the release fraction within one unit per exit; nobody is paid more than was put in; nobody exits twice | contribute, exit, claimTranche, markAbandoned |
| Release bound | SAFE-3, TIER-5 | Total paid to a creator never exceeds the schedule's cumulative fraction of live shares; the first release is at most 40% | requestRelease, claimTranche, exit, warp |
| Tier is monotonic | SAFE-2, TIER-2 | Final tier is never lower than the baseline and never changes after Open | submitReport, openWithoutReport |
| Bond exclusivity | SAFE-4 | A bond is returned or distributed, never both | markAbandoned, reclaimBond, exit |
| Lifecycle | SAFE-1, SAFE-7, SAFE-6 | States only move along the lifecycle; one report per campaign | every action, warp |
| Authorization | AUTH-1, AUTH-2, AUTH-3, AUTH-4, AUTH-6 | Only the right caller succeeds; no role can move tokens except through its own owed balance | every action with random callers |
| Exit liveness | SAFE-5 | Any backer with shares in Failed, Active or Abandoned can exit | every action, invalidCall |
