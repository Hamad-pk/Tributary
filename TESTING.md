# Testing

Passing tests are not proof of security. This file says what is run, and what each run can and cannot show.

## Run
```bash
forge build --sizes
forge test                          # default profile: 256 fuzz runs, 64 invariant runs of depth 64
FOUNDRY_PROFILE=ci forge test       # 2000 fuzz runs, 256 invariant runs of depth 128; what CI uses (several minutes)
python3 scripts/check_traceability.py
python3 scripts/mutation_check.py            # all deliberate bugs; every one must be caught
python3 scripts/mutation_check.py --only C4  # only the mutations whose name starts with C4
```

## Naming
Test names embed requirement IDs as tokens, for example `test_TIER2_reportBelowBaselineIsAcceptedButIgnored`
proves TIER-2. The traceability script compares those names with the IDs defined in `docs/`.

## Status (updated per increment)
| Increment | Tests | Notes |
|---|---|---|
| C1 create, bond, baseline | 50 | |
| C2 auditor report, fallback opening | 34 | checked against an independent Python EIP-712 implementation |
| C3 contributions, finalize, ledger, withdraw | 40 unit and fuzz | |
| C4 exits and refunds | 17 unit and fuzz | exit maths tested against a model of the C5 claim |
| Invariant suite (C3 and C4) | 8 invariants, 1 reachability test | random sequences of 11 actions |
| C5 to C7 | not written | |

Mutation check: 63 deliberate bugs (12 for C1, 17 for C2, 21 for C3, 13 for C4), all caught.

## The invariant suite
A handler mixes valid actions, calls that should fail, boundary time jumps, direct token donations, attempts to
overfund a campaign, attempts by a creator to fund their own, and repeated or unauthorised exits. It prepares the
preconditions each action needs, so random sequences reach deep states. It keeps its own tally of money,
independent of the contract, and checks that every token in the contract is explained.
- **Reverts are fatal** (`fail_on_revert = true`): a valid handler action that reverts is a handler bug, so it must be
  loud. Hostile calls are wrapped in try/catch on purpose. (This setting caught a seed-overflow bug in the handler.)
- **No vacuous passes:** the handler counts how often each action was selected and how often it really worked, and a
  run fails if an action was selected but never succeeded. A separate test shows every action runs from a cold start.
- On its own the suite catches accounting bugs the unit tests also catch (8 of 8 tried), including attempts to
  overfund and creator self-funding after the handler was taught to try them.
- Limit: the handler's own notion of what is legal was written by the same engineer as the contract.

## Traceability
Progress mode until the contract freeze: it prints how many planned IDs have a test and lists the rest, and
fails only on definition errors, unknown IDs in tests, or (once the file `docs/CONTRACT-FREEZE` exists) any
planned ID without a test. "Covered" means at least one test names the ID, not that coverage of that ID is complete.

## Limits
- No fork test against the real tUSD8 yet; the token behaviours here (EIP-3009, blacklist, pause) are a mock.
- Tranche release (C5) is only modelled in tests so far, so the exit maths with released funds is not yet exercised
  by random sequences.
- The mutation list is chosen by the engineer. It shows the tests catch those bugs, not all bugs.
- The Python vector was generated once by an independent library. It is a strong cross-check of the encoding, not a proof.
- No independent review has happened.
