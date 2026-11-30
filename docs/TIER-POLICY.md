# Tier policy (`policyVersion = 1`)

Implements SPEC sections 4 and 5. Any change to a rule or a number requires a new
`policyVersion` and a written decision; reports signed for another version are rejected (TIER-4).

## Tier order
`Low (0) < Medium (1) < High (2)`. "Improve" means one step towards Low; "worsen" one step towards High; both clamp.

## Baseline algorithm (pure function, TIER-1)
```
if abandoned >= 1:                     tier = High
else:
    tier = History(completed)          # 0 -> High, 1 -> Medium, >=2 -> Low
    if bondBps >= 2000:                tier = improve(tier)
    if completed >= 1 and goal > 3 * largestCompletedGoal:  tier = worsen(tier)
```
`bondBps = bond * 10000 / goal`.

## History credit (TIER-6)
A campaign counts as completed for history only when it reaches `Completed` with
at least `historyMinBackers` distinct backers still in (not exited) whose stakes together are at least `historyMinRaised`. Backers who left before the end do not count, so opening a campaign and letting friends contribute and exit earns nothing.
Production defaults: 5 tUSD8 and 3 backers. Demo deployments may lower them down to the floors
in SPEC section 4. `largestCompletedGoal` is the largest goal among credited campaigns.

## Final tier and schedule
`finalTier = max(baseline, reportTier)`; no report in time gives High (TIER-2, TIER-3).

| Tier | Cumulative release (bps) | First release | Production challenge window |
|---|---|---|---|
| Low | 4000, 7000, 10000 | 40% | 2 days |
| Medium | 2500, 5000, 7500, 10000 | 25% | 4 days |
| High | 2000, 4000, 6000, 8000, 10000 | 20% | 7 days |

Schedules are compile-time constants, so they cannot be misconfigured at deployment. A test asserts that every first value is at most 4000, each schedule ends at 10000 and is strictly increasing (TIER-5).

## Worked examples (each becomes a unit test)

| Case | completed | abandoned | bond | goal vs largest completed | Baseline |
|---|---|---|---|---|---|
| E1 | 0 | 0 | 5% | n/a | High |
| E2 | 0 | 0 | 20% | n/a | Medium |
| E3 | 1 | 0 | 5% | at most 3x | Medium |
| E4 | 1 | 0 | 20% | at most 3x | Low |
| E5 | 2 | 0 | 5% | at most 3x | Low |
| E6 | 2 | 0 | 5% | 4x | Medium |
| E7 | 1 | 0 | 20% | 4x | Medium |
| E8 | 3 | 1 | 20% | at most 3x | High |
| E9 | 0 | 0 | 20% | any | Medium (growth limit needs history) |
