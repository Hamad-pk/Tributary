# Chain facts register

Every claim about Aevum, tUSD8 or the hackathon carries evidence or is marked **unverified**.

Status legend: **Verified** = command output recorded below. **Reported** = stated in the
planning roadmap but not yet re-run into this repo. **Unverified** = not tested.

## Reported by the planning roadmap (to be re-run by the spike)

| Fact | Status | Evidence |
|---|---|---|
| Chain ID 44005, RPC `https://rpctest.qday.info` | Reported | `cast chain-id` (re-run in spike C01) |
| tUSD8: name `tUSD8`, version `2`, 6 decimals, EIP-712 domain separator present | Reported | `cast call` (spike C02) |
| `nonces()` and `authorizationState()` exist (permit and EIP-3009 likely) | Reported, permit flow not exercised | spike C02, C09, C10 |
| `paused()`, `isBlacklisted()`, `owner()` exist: issuer can freeze or block | Reported | spike C02 |
| Node is cdk-erigon validium, base fee present, no blob or beacon fields | Reported | spike C01 |
| Block time about 1 second | Reported | spike C01 |
| WebSocket endpoint does not upgrade, use HTTP polling | Reported | spike C01 |
| 5,000-block log query returned logs (reported 1,000 cap not reproduced) | Reported | spike C04 |

## Unverified (to be settled by the spike)

| Fact | Status | Spike check |
|---|---|---|
| tUSD8 is an upgradeable proxy or not (EIP-1967 slots returned zero, inconclusive) | Unverified | C03 |
| `receiveWithAuthorization` works | Unverified | C10 |
| Shanghai opcode behaviour (PUSH0 ok? Cancun opcodes rejected?) | Unverified | C06, C07 |
| Explorer verification works | Unverified | C11 |
| Legacy and EIP-1559 transactions both accepted | Unverified | C06 |
| `transferFrom` has no fee-on-transfer (balance delta equals amount) | Unverified | C08 |
| Permit works against the real domain, and a replayed permit reverts | Unverified | C09 |
| ERC-8004 registry on Aevum | Unverified, optional | later |
| Free LLM signups (Google AI Studio, OpenRouter) work from Pakistan | Unverified | `llm-signup-test.sh` |

## Spike results

*(filled in from `spike-results/chain-facts-draft.md` once the spike has been run)*
