# Testing

Passing tests are not proof of security. This file says what is run, and what each run can and cannot show.

## Run
```bash
forge build --sizes
forge test                                    # default profile: 256 fuzz runs, 32 invariant runs of depth 64
FOUNDRY_PROFILE=ci forge test                 # 2000 fuzz runs, 128 invariant runs of depth 128; what CI uses (slow)
python3 scripts/check_traceability.py
python3 scripts/mutation_check.py --no-baseline --only C3   # includes the two new withdrawal/auth reentrancy cases
python3 scripts/mutation_check.py --no-baseline             # full suite; run locally in WSL
python3 scripts/mutation_check.py --only C6 --slice 0:7      # a slice, to stay within time limits
```
The mutation script keeps a backup of `src/Tributary.sol` in `.mutation_backup/` and restores it on the next start if
a run was killed, so a broken contract cannot be left behind. **Check `git diff src/` after any interrupted run.**
It runs the fast unit and fuzz tests first and the slow invariant suite only for mutations those miss.
`--no-baseline` skips the full test run it normally does first; use it when you have just run the tests.

## Real tUSD8 fork tests

`test/RealTUSD8Fork.t.sol` runs against a local Foundry fork of Aevum Testnet. It exercises
real tUSD8 `transferFrom`, exact withdrawal receipt, EIP-3009 payee-only submission and
authorization replay protection. These tests do not broadcast transactions to Aevum.

Set `RPC_URL=https://rpc-test.qday.info` and `FORK_FUNDER_ADDRESS=<public-wallet-address>`
in your local, gitignored `.env`. The funder must hold at least 3 tUSD8. Foundry impersonates
that address only inside the local fork to fund generated test accounts; no funder private key
is needed or read.

Run:

```bash
forge test --match-contract RealTUSD8ForkTest -vvv
```

Local run on 10 December 2026: **2 passed, 0 failed, 0 skipped**. The tests confirmed real-token
transferFrom, exit and exact withdrawal receipt, plus EIP-3009 payee-only submission and nonce
replay rejection. The funder address was impersonated only on the local fork; no live transaction
was sent.

A passing local fork test is evidence for the tested token behavior at the forked block; it is
not evidence that the token issuer cannot upgrade or freeze tUSD8 later.

## Aevum testnet deployment

See [DEPLOYMENT.md](DEPLOYMENT.md) for the guarded deployment script, dry-run command, broadcast
command and post-deployment verification checks. The script is not proof of a completed deployment;
the live transaction and contract address must be recorded separately.

## Naming
Test names embed requirement IDs as tokens, for example `test_TIER2_reportBelowBaselineIsAcceptedButIgnored`
proves TIER-2. The traceability script compares those names with the IDs defined in `docs/`.

## Status (updated per increment)
| Increment | Tests | Notes |
|---|---|---|
| C1 create, bond, baseline | 55 | time-parameter ceilings and checked uint64 timestamp arithmetic (SAFE-11) |
| C2 auditor report, fallback opening | 34 | checked against an independent Python EIP-712 implementation |
| C3 contributions, finalize, ledger, withdraw | 42 unit and fuzz | exact outgoing recipient receipt (ACC-8); EIP-3009 callback reentrancy (THR-10) |
| C4 exits and refunds | 17 unit and fuzz | |
| C5 tranche release, history credit | 21 unit and fuzz | |
| C6 abandonment, bond return and distribution | 22 unit and fuzz | |
| Invariant suite (C3 to C6) | 15 invariant properties, 1 reachability test | Foundry reports these through two invariant-suite entries; random sequences of 15 actions |
| C7 | not written | |

The current CI output reports **193 Foundry test entries**: 191 unit/fuzz tests across C1-C6 and two
invariant-suite entries. The 15 invariant properties are checks executed by the invariant runner,
not 15 additional independent test entries; the separate reachability test is the second entry.

Mutation catalog: 105 deliberate bugs (12 for C1, 17 for C2, 23 for C3, 13 for C4, 21 for C5, 19 for C6).
Local WSL validation on 10 December 2026 caught all 105 mutations (12 for C1, 17 for C2,
23 for C3, 13 for C4, 21 for C5 and 19 for C6). This includes both new C3 cases: the EIP-3009
contribution reentrancy guard and exact recipient receipt on withdrawal. The C3-only run and the
full 105-mutation run both completed with zero missed mutations. A mutation is caught by the fast
unit/fuzz stage or, if those pass, by the invariant suite.

## The invariant suite
A handler mixes valid actions, calls that should fail, boundary time jumps, direct token donations, attempts to
overfund a campaign, attempts by a creator to fund their own, repeated or unauthorised exits, tranche requests and
claims, requests or claims by people who are not the creator, abandonments, and bond reclaims at the wrong time or by
the wrong person. It prepares the preconditions each action needs, so random sequences reach deep states: finalized,
partly released, completed, failed and abandoned campaigns, with exits in between. It keeps its own tally of money,
independent of the contract: for every campaign, what is still held plus everything credited out must equal what was
put in (stakes plus bond), exactly.
- **Reverts are fatal** (`fail_on_revert = true`): a valid handler action that reverts is a handler bug, so it must be
  loud. Hostile calls are wrapped in try/catch on purpose.
- **No vacuous passes:** the handler counts how often each action was selected and how often it really worked, and a
  run fails if an action was selected but never succeeded. A separate test shows every action runs from a cold start.
- **It catches bugs on its own,** but not all of them at the default size. Alone against deliberately broken C6 code it
  caught 5 of 6 tried: abandonment with no idle time, bond share not deducted, abandonment not recorded, bond reclaimable
  with backers still in, bond reclaimable in any state. It missed stranded bond dust, which a unit test catches.
- Limit: the handler's own notion of what is legal was written by the same engineer as the contract.

## Gaps these tests found in themselves
- The dust-sweep mutation for the last tranche was first caught only by the random-sequence suite, because the unit
  tests used goals that divide evenly. A test with an awkward goal now catches it too.
- A history-credit mutation went unnoticed by the random-sequence suite until the handler built campaigns with three
  backers, which showed a state it could not reach.
- Reverts that were silently discarded exposed a seed-overflow bug in the handler; reverts are now fatal.

## Traceability
Progress mode until the contract freeze: it prints how many planned IDs have a test and lists the rest, and
fails only on definition errors, unknown IDs in tests, or (once the file `docs/CONTRACT-FREEZE` exists) any
planned ID without a test. "Covered" means at least one test names the ID, not that coverage of that ID is complete.

## Limits
- The real-token fork tests cover the payment and EIP-3009 behaviors listed above; issuer freeze/upgrade behavior is not prevented by Tributary.
- Auditor rotation (C7) is not written.
- The mutation list is chosen by the engineer. It shows the tests catch those bugs, not all bugs.
- The Python vector was generated once by an independent library. It is a strong cross-check of the encoding, not a proof.
- No independent review has happened.
