# Chain facts register

Every claim about Aevum, tUSD8 or the hackathon carries evidence or is marked as unverified.
Raw evidence for the "Verified" table: [docs/evidence/spike-run-1.md](evidence/spike-run-1.md)
(full commands and outputs; the throwaway key is redacted).

## Verified by our own spike (run 1, against https://rpc-test.qday.info)

| Fact | Evidence (check) |
|---|---|
| Chain ID is 44005 | C01 |
| Node is `cdk-erigon/2.0-qday-v2.61.19-validium-...`; block time 1.01 s over 100 blocks; `baseFeePerGas` present (value 7 at the sampled block) | C01 |
| WebSocket does not return a block number; use HTTP polling | C01b |
| tUSD8 at `0x456569838f1d43009A91ebA4263147Afd7233483`: name `tUSD8`, version `2`, 6 decimals | C02 |
| tUSD8 is an upgradeable proxy of the ZeppelinOS slot layout: implementation `0xD6bE708F41b07b2F4A7B48889b8e16626e317597`, admin `0x6032E6e660d5C05846B7F305F8A186fA59C6fb88`; EIP-1967 slots are all zero; the proxy bytecode contains a DELEGATECALL | C03 |
| The proxy admin has no contract code (`cast code` returned `0x`): it is a plain key-controlled account | follow-up command, owner-run |
| `eth_getLogs` works when `to - from` is at most 1000 and fails at 1001 or more with "block range too large"; five consecutive 1000-block reads all succeeded (37 logs total) | C04 |
| Legacy (type 0) and EIP-1559 deployments are both accepted | C06 |
| PUSH0 executes (contract compiled for shanghai deployed and `ping()` returned 42) | C06 |
| TSTORE and MCOPY fail at execution with `invalid opcode`; Cancun code can deploy but then reverts | C07 |
| `transferFrom` of 1000 units delivered exactly 1000 units to the receiver (no fee on transfer) | C08 |
| tUSD8 EIP-712 domain separator recomputes exactly from (name, version, chainId, token address) | C09a |
| `permit(owner, spender, value, deadline, v, r, s)` works with that domain; replaying the same signature reverts | C09, C09b |
| `receiveWithAuthorization` works and consumes the authorization nonce | C10 |
| `forge verify-contract` against Blockscout `https://explorer-test.qday.info/api/` succeeded; the explorer shows the probe `0x6449d2fEc7B7bE78C0663173E2630c8EEd410aa9` as "Contract Source Code Verified (Partial Match)", Solidity 0.8.28, EVM Shanghai, optimizer 200 runs | C11 plus owner screenshot of the explorer Contract tab |

## Resolved conflicts

| Question | Answer |
|---|---|
| RPC hostname: roadmap v1 said `rpctest.qday.info` | That host does not resolve. The working host is `https://rpc-test.qday.info` (starter kit and our spike). |
| Log range: roadmap v1 said a 5,000-block query worked; the starter kit said the limit is 1,000 | The starter kit is right. The earlier "success" was a misread of an error response. |
| Explorer verification: the starter kit said it was not working yet | Our run reported success (C11). Needs one UI confirmation. |

## Reported by the official starter kit, not tested by us

Source: https://github.com/qday-io/aevum-starter-kit (README, MIT, PQA Labs). The kit says the
official DoraHacks rules win over anything in the kit.

| Fact | Source section |
|---|---|
| Gas token tQDAY, 18 decimals, gas price about 1 gwei | Network details |
| Multicall3 at `0xcA11bde05977b3631167028862bE2a173976CA11` | Network details |
| Faucet: Discord `/faucet <address>` gives 1 tQDAY + 5 tUSD8, once per Discord account and once per address; web faucet https://faucet.qday.info | Get test tokens |
| Judging counts activity on Aevum testnet only | Rules |
| Boilerplate is allowed if its license permits; keep notices and credit sources in README/NOTICE | Licenses and credit |
| No supported account-abstraction bundler or paymaster | FAQ |
| Kit ships `tools/check-shanghai.mjs` and a fork workflow `anvil --fork-url ... --hardfork shanghai` | Tooling |

## LLM providers (three runs; raw output of runs 2 and 3 in `docs/evidence/`)

Run 1 was only seen in the owner's terminal. Run 2 is [evidence/llm-signup-run-2.md](evidence/llm-signup-run-2.md).
Run 3 is [evidence/llm-signup-run-3.md](evidence/llm-signup-run-3.md).

| Fact | Status |
|---|---|
| Google AI Studio key works from the owner's network in Pakistan | Verified (runs 2 and 3) |
| A model in Google's list may not be usable: `gemini-2.5-flash-lite` returned HTTP 404 "no longer available to new users" and named `gemini-3.5-flash-lite` as the replacement | Verified (run 2) |
| `gemini-3.5-flash-lite` generate call: HTTP 200, answer `pong`, `modelVersion` `gemini-3.5-flash-lite`. The response also carries an opaque `thoughtSignature` field that an adapter must ignore | Verified (run 3) |
| OpenRouter public model list reachable (HTTP 200) | Verified (runs 2 and 3) |
| OpenRouter free `google/gemma-4-31b-it:free` generate: HTTP 429 in run 1, HTTP 200 `pong` in run 2, HTTP 429 in run 3 (upstream shared-pool rate limit) | Verified; unreliable, so fallback only |

## Still open

| Item | How it gets settled |
|---|---|
| Daily request limit of the pinned Google model (owner reads it in AI Studio); until known the live budget defaults to 20 calls per day | owner |
| Explorer "Full Match" instead of "Partial Match" (hypothesis: `bytecode_hash = "none"` removes the metadata hash the explorer compares) | test at the first real deployment |
| EIP-3009 on the real tUSD8: only the payee can submit a receive authorization, and a used nonce cannot be reused (the spike exercised only the success case; our tests use a mock of these rules) | fork test in the testing phase |
| ERC-8004 registry on Aevum (optional) | later |
| Other DoraHacks entries in the crowdfunding track | re-check when visible |
| Who holds the proxy admin key (the account is a plain key, owner unknown) | cannot be settled on-chain; stated as an assumption in ACTORS-AND-TRUST |
