# Testing

Passing tests are not proof of security. This file says what is run, what each run can and cannot show.

## Run
```bash
forge build --sizes
forge test                       # default profile: 256 fuzz runs
FOUNDRY_PROFILE=ci forge test    # 2000 fuzz runs, what CI uses
python3 scripts/check_traceability.py
python3 scripts/mutation_check.py   # deliberate bugs; every one must be caught
```

## Naming
Test names embed requirement IDs as tokens, for example `test_TIER1_E1_newCreatorMinimumBondIsHigh`
proves TIER-1. The traceability script compares those names with the IDs defined in `docs/`.

## Status (updated per increment)
| Increment | Tests | Mutation check |
|---|---|---|
| C1 create, bond, baseline | 50 | 12 deliberate bugs, all caught |
| C2 to C7 | not written | not run |

Traceability runs in progress mode until the contract freeze: it prints how many planned IDs have a
test and lists the rest, and it fails only on definition errors, unknown IDs in tests, or (after the
freeze file `docs/CONTRACT-FREEZE` exists) any planned ID without a test.
"Covered" means at least one test names the ID, not that coverage of that ID is complete.

## Limits
- No invariant suite yet (starts with C3 once there is state worth checking).
- No fork test against the real tUSD8 yet.
- The mutation list is chosen by the engineer. It shows the tests catch those bugs, not all bugs.
- No independent review has happened.
