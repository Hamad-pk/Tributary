# Testing

Passing tests are not proof of security. This file says what is run, and what each run can and cannot show.

## Run
```bash
forge build --sizes
forge test                                    # default profile: 256 fuzz runs, 64 invariant runs of depth 64
FOUNDRY_PROFILE=ci forge test                 # 2000 fuzz runs, 256 invariant runs of depth 128; what CI uses (slow)
python3 scripts/check_traceability.py
python3 scripts/mutation_check.py             # all deliberate bugs; every one must be caught (long: run in slices)
python3 scripts/mutation_check.py --only C5   # names starting with C5
python3 scripts/mutation_check.py --only C5 --slice 0:7
```
The mutation script keeps a backup of `src/Tributary.sol` in `.mutation_backup/` and restores it on the next start if
a run was killed, so a broken contract cannot be left behind. Check `git diff src/` after any interrupted run.

## Naming
Test names embed requirement IDs as tokens, for example `test_TIER2_reportBelowBaselineIsAcceptedButIgnored`
proves TIER-2. The traceability script compares those names with the IDs defined in `docs/`.

## Status (updated per increment)
| Increment | Tests | Notes |
|---|---|---|
| C1 create, bond, baseline | 50 | |
| C2 auditor report, fallback opening | 34 | checked against an independent Python EIP-712 implementation |
| C3 contributions, finalize, ledger, withdraw | 40 unit and fuzz | |
| C4 exits and refunds | 17 unit and fuzz | |
| C5 tranche release, history credit | 21 unit and fuzz | |
| Invariant suite (C3 to C5) | 12 invariants, 1 reachability test | random sequences of 13 actions |
| C6, C7 | not written | |

Mutation check: 84 deliberate bugs (12 for C1, 17 for C2, 21 for C3, 13 for C4, 21 for C5), all caught. Each is
reported as caught by the fast unit and fuzz stage or, if those pass, by the invariant suite.

## The invariant suite
A handler mixes valid actions, calls that should fail, boundary time jumps, direct token donations, attempts to
overfund a campaign, attempts by a creator to fund their own, repeated or unauthorised exits, tranche requests and
claims, and requests or claims by people who are not the creator. It prepares the preconditions each action needs,
so random sequences reach deep states: finalized, partly released and completed campaigns, with exits in between.
It keeps its own tally of money, independent of the contract, and checks that every token in the contract is
explained.
- **Reverts are fatal** (`fail_on_revert = true`): a valid handler action that reverts is a handler bug, so it must be
  loud. Hostile calls are wrapped in try/catch on purpose.
- **No vacuous passes:** the handler counts how often each action was selected and how often it really worked, and a
  run fails if an action was selected but never succeeded. A separate test shows every action runs from a cold start.
- **It does catch bugs on its own.** Run alone against deliberately broken release and history code, it caught 5 of
  the 5 tried, after the handler was taught to build three-backer campaigns (before that it missed one, which showed
  that a state was unreachable).
- Limit: the handler's own notion of what is legal was written by the same engineer as the contract.

## Gaps these tests found in themselves
- The dust-sweep mutation was first caught only by the random-sequence suite, because the unit tests used goals that
  divide evenly. A test with an awkward goal and a "completed campaigns hold nothing" assertion now catches it too.

## Traceability
Progress mode until the contract freeze: it prints how many planned IDs have a test and lists the rest, and
fails only on definition errors, unknown IDs in tests, or (once the file `docs/CONTRACT-FREEZE` exists) any
planned ID without a test. "Covered" means at least one test names the ID, not that coverage of that ID is complete.

## Limits
- No fork test against the real tUSD8 yet; the token behaviours here (EIP-3009, blacklist, pause) are a mock.
- Abandonment (C6) and auditor rotation (C7) are not written.
- The mutation list is chosen by the engineer. It shows the tests catch those bugs, not all bugs.
- The Python vector was generated once by an independent library. It is a strong cross-check of the encoding, not a proof.
- No independent review has happened.
