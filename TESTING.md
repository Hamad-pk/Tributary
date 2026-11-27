# Testing

Passing tests are not proof of security. This file says what is run, and what each run can and cannot show.

## Run
```bash
forge build --sizes
forge test                          # default profile: 256 fuzz runs
FOUNDRY_PROFILE=ci forge test       # 2000 fuzz runs, what CI uses
python3 scripts/check_traceability.py
python3 scripts/mutation_check.py   # deliberate bugs; every one must be caught (takes a few minutes)
```

## Naming
Test names embed requirement IDs as tokens, for example `test_TIER2_reportBelowBaselineIsAcceptedButIgnored`
proves TIER-2. The traceability script compares those names with the IDs defined in `docs/`.

## Status (updated per increment)
| Increment | Tests | Notes |
|---|---|---|
| C1 create, bond, baseline | 50 | |
| C2 auditor report, fallback opening | 34 | includes a check against an independent Python EIP-712 implementation |
| C3 to C7 | not written | |

Mutation check: 29 deliberate bugs (12 for C1, 17 for C2), all caught.

Traceability runs in progress mode until the contract freeze: it prints how many planned IDs have a test and
lists the rest, and fails only on definition errors, unknown IDs in tests, or (once the file
`docs/CONTRACT-FREEZE` exists) any planned ID without a test. "Covered" means at least one test names the ID,
not that coverage of that ID is complete.

## Limits
- No invariant suite yet (starts with C3, once there is enough state to check).
- No fork test against the real tUSD8 yet.
- The mutation list is chosen by the engineer. It shows the tests catch those bugs, not all bugs.
- The Python vector was generated once by an independent library. It is a strong cross-check of the encoding, not a proof.
- No independent review has happened.
