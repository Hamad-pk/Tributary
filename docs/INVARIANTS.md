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
| Authorization | AUTH-1, AUTH-2, AUTH-3, AUTH-5, AUTH-6, AUTH-7 | Only the right caller succeeds; creators cannot fund their own campaigns; contribution authorizations are campaign-bound; withdrawals pay only the caller's own owed balance | every action with random callers |
| Exit liveness | SAFE-5 | Any backer with shares in Failed, Active or Abandoned can exit | every action, invalidCall |

## Implementation status
Implemented with C3 (`test/C3.Invariants.t.sol`, handler in `test/handlers/FundingHandler.sol`): Solvency, ledger sum,
token conservation (every token in the contract is explained; donations never count), contribution rules (raised never
above the goal, contributions add up, backer count), creators never fund their own campaigns, lifecycle legality and
consistent final state. The handler also guards against vacuity: an action that was selected but never succeeded fails
the run, and a separate test proves every action can run from a cold start. Share conservation per exit, release
bound, bond exclusivity and exit liveness arrive with C4 to C6.

C4 adds: exits pay exactly the exited stakes and nobody is paid twice (ACC-3, ACC-4), locked equals raised minus what
exits took, live shares equal raised minus exited stakes (SAFE-1), and every live backer in a Failed or Active campaign
can always exit, probed on a rolled-back snapshot after every step (SAFE-5). The handler cannot release tranches yet,
so exit maths with released funds is covered by fuzz tests against a model of the C5 claim; the handler gains release
actions in C5. The suite runs with `fail_on_revert = true`: a valid handler action that reverts is a handler bug.

C5 adds: the creator is never paid more than the schedule allows plus dust, and the first release never exceeds 40% of
what was raised (SAFE-3, TIER-5); what is locked always covers what the backers still in are owed, with at most one unit
of dust per operation, however exits and releases interleave (ACC-2); only the creator ever requests or claims (AUTH-2);
and a creator's history is exactly the completed campaigns that kept enough backers and stake to the end (TIER-6).
Exit payouts are now exact only before any release and bounded afterwards (ACC-4). The handler requests and claims
releases, tries to do so as non-creators, and builds three-backer campaigns so that both qualifying and non-qualifying
completions are reachable. Bond exclusivity and abandonment arrive with C6.

C6 adds: a bond is returned to the creator or distributed to backers, never both, and every unit of it is accounted for
(SAFE-4); for every campaign, what is still held plus everything credited out equals what was put in, stakes plus bond,
exactly (ACC-3); once everyone has left, no refund dust and no bond stays locked; abandonment and bond reclaims happen
only when their rules allow them, with illegal attempts tried by the handler as ordinary and hostile callers (SAFE-6,
SAFE-4, AUTH-2); a creator's abandoned count equals the number of their abandoned campaigns (TIER-6); and live backers
of abandoned campaigns can always exit (SAFE-5). The suite alone does not always notice stranded bond dust at its
default size; a unit test covers it.
