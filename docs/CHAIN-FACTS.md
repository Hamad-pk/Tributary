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

## Reported by the official Aevum starter kit (not yet verified by our spike)

Source: https://github.com/qday-io/aevum-starter-kit (README, MIT, PQA Labs). The kit says the
official DoraHacks rules win over anything in the kit.

| Fact | Status | Source |
|---|---|---|
| RPC `https://rpc-test.qday.info`, HTTPS only, no WebSocket | Reported | starter-kit README, Network details |
| Explorer `https://explorer-test.qday.info` | Reported | same |
| **Hostname conflict:** roadmap v1 wrote `https://rpctest.qday.info` (no hyphen) | Unresolved | run `cast chain-id` against both |
| Gas token tQDAY (18 decimals), gas price about 1 gwei | Reported | same |
| EVM version Shanghai; Cancun opcodes (MCOPY, TSTORE/TLOAD) do not exist; Cancun code deploys, then reverts with invalid opcode | Reported | same, "Things that differ" |
| tUSD8 address `0x456569838f1d43009A91ebA4263147Afd7233483`, 6 decimals, USDC-style, EIP-2612 permit, EIP-3009, EIP-712 domain name `tUSD8` version `2` | Reported | same |
| Multicall3 `0xcA11bde05977b3631167028862bE2a173976CA11` | Reported | same |
| `eth_getLogs` fails over more than 1,000 blocks (roadmap v1 saw a 5,000-block query succeed once) | Conflict | spike C04 settles it; chunk at 1,000 regardless |
| Explorer contract verification is "not working yet"; kit says put addresses and the exact commit in the README instead | Reported | same, "Deploy" |
| Legacy (type 0) transactions used by the kit's scripts, relayer and the QDay faucet | Reported | same |
| Faucet: Discord `/faucet <address>` (after reacting in `#verify`) gives 1 tQDAY + 5 tUSD8, once per Discord account and once per address; web faucet at https://faucet.qday.info | Reported | same, "Get test tokens" |
| Judging counts activity on Aevum testnet only; settling on another chain does not count | Reported | same |
| Boilerplate and templates are allowed if the license permits; keep copyright and license notices, credit sources in README/NOTICE | Reported | same, "Licenses and credit" |
| Account abstraction is not required; no supported bundler or paymaster | Reported | same, FAQ |
| Kit ships `tools/check-shanghai.mjs` (opcode checker) and a fork workflow: `anvil --fork-url ... --hardfork shanghai` | Reported | same |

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
