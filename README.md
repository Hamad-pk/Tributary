# Tributary

Tributary is a testnet crowdfunding application where campaign funds are released in stages according to a risk tier. The contract calculates a deterministic baseline tier from on-chain facts. An EIP-712-signed auditor report may raise that tier, but can never lower it. Backers can exit and receive their pro-rata share of funds that remain locked. The auditor cannot transfer or release funds.

## 1. Problem

Traditional crowdfunding can give a creator access to raised funds without staged releases or a practical way for backers to react when concerns emerge. Tributary explores a different model: staged, risk-tiered releases, a creator bond, and an exit right during the relevant challenge periods.

Tributary does not prove that a creator's claims are true, guarantee delivery, or eliminate fraud. It provides transparent funding rules and bounded on-chain consequences rather than a guarantee of project success.

## 2. Product and architecture

### Main components

- **Tributary contract:** stores campaign state, calculates the baseline tier, verifies auditor signatures, accounts for contributions, and enforces exits, tranches and bond settlement.
- **Web application:** React, TypeScript, Vite and viem. Connects a wallet to Aevum Testnet, reads contract state and submits user-authorized transactions.
- **Auditor API:** Node.js, Express, viem and Zod. Checks campaign state and content hash, runs deterministic checks and (when enabled) an optional live model assessment, applies the baseline floor, and signs an EIP-712 report.
- **Aevum Testnet / tUSD8:** the EVM network and six-decimal test token used by the deployed demo.

### System flow

~~~mermaid
flowchart LR
  B[Backer / Creator] --> W[Tributary Web App]
  W -->|Read state and send wallet transactions| C[Tributary Contract]
  W -->|Campaign text + campaign ID| A[Auditor API]
  A -->|Read campaign, baseline and chain| C
  A -->|Deterministic checks; optional live model| R[Risk assessment]
  R -->|EIP-712 report + signature| W
  W -->|submitReport transaction| C
  C -->|Events and campaign state| W
  T[tUSD8 token] <--> C
  X[Aevum Testnet RPC] <--> C
  A <--> X
~~~

The browser submits the report transaction; the API does not submit transactions or custody campaign funds. If no valid report is submitted before the on-chain report deadline, anyone can call the no-report fallback and the campaign opens at High risk.

### Auditor report flow

~~~mermaid
flowchart TD
  I[Campaign ID and campaign content] --> S[Sanitize and canonicalize content]
  S --> H[Compute Keccak-256 content hash]
  H --> M{Matches hash stored on-chain?}
  M -->|No| E[Reject request]
  M -->|Yes| V[Check chain, campaign state, deadline and signer]
  V --> P[Recompute deterministic baseline]
  P --> D[Deterministic risk checks]
  D --> L{AUDITOR_MODE is live?}
  L -->|No| Q[Use deterministic mock assessment]
  L -->|Yes| AI[Optional model assessment]
  AI --> Z[Validate model output; combine deterministic flags]
  Q --> Z
  Z --> F[Apply max(baseline, assessment)]
  F --> SIG[Sign EIP-712 report]
  SIG --> OUT[Return report and signature to browser]
  OUT --> TX[Wallet submits submitReport]
  TX --> CHAIN[Contract verifies signer, hash, expiry and policy]
~~~

### Risk tiers and authority

- Tier values are Low (0), Medium (1) and High (2).
- The contract stores a deterministic baseline when the campaign is created.
- The report rule is **final tier = max(baseline tier, report tier)**.
- The auditor can only preserve or escalate risk. It cannot lower the baseline, change campaign accounting, or move tokens.
- The contract, not the model, enforces the release schedule and exit rules.

## 3. Core workflows

1. **Create a campaign.** A creator connects a wallet, enters the goal, duration, bond and campaign content. The content is normalized and hashed; the contract stores the hash and deterministic baseline tier.
2. **Assess and open.** The browser requests an off-chain signed report from the auditor API. The API checks the submitted content against the on-chain hash and returns an EIP-712 report. The wallet submits submitReport. If the report window expires first, anyone can call openWithoutReport; the campaign opens at High risk.
3. **Contribute.** Backers approve tUSD8 and call contribute. The contract checks exact incoming token balance delta and records contribution shares. The contract also exposes an EIP-3009 authorization contribution path.
4. **Finalize.** Anyone can call finalize when the goal is reached or the funding deadline has elapsed. The campaign becomes Active or Failed.
5. **Release by tranche.** The creator calls requestRelease. Backers can exit during the tier-dependent challenge window. After it ends, the creator calls claimTranche; the amount is based on shares still live.
6. **Exit or abandon.** Eligible backers call exit to receive their pro-rata share of funds still locked. Anyone may call markAbandoned after the idle limit; the bond is then settled under the contract's abandonment rules.
7. **Withdraw.** Claims and exits credit a pull-payment ledger. The account calls withdraw(to) to transfer its own owed balance to the chosen recipient.

See [SPEC](docs/SPEC.md), [LIFECYCLE](docs/LIFECYCLE.md), [TIER-POLICY](docs/TIER-POLICY.md), and the [function cards](docs/function-cards/) for detailed rules.

## 4. Deployed testnet addresses

| Item | Value |
|---|---|
| Network | QDay Aevum Testnet |
| Chain ID | **44005** |
| RPC | [rpc-test.qday.info](https://rpc-test.qday.info) |
| Explorer | [explorer-test.qday.info](https://explorer-test.qday.info) |
| Tributary contract | **0x2f9e413020307df5f5d50982b4157eceebb0219f** |
| Deployment transaction | 0x12a419b91742641d01cb46109394bc5f89c3f3afb16f472f6932772b3026e9a1 |
| Deployment block | **5341566** |
| Immutable auditor | 0xE1d402E447557C7ac19a59d892A9506eF3471fcA |
| Payment token (tUSD8) | 0x456569838f1d43009A91ebA4263147Afd7233483 |
| tUSD8 decimals | **6** |
| Native gas token | tQDAY |

Hosted application:
- Frontend: [https://tributary-src.vercel.app/](https://tributary-src.vercel.app/)
- Auditor API: [https://tributary-auditor.vercel.app/](https://tributary-auditor.vercel.app/)

The contract's auditor address is immutable. For this deployment, the auditor and creator/deployer addresses are the same. The hosted auditor signing key therefore also has creator permissions on this test deployment. Do not use this deployment for meaningful funds. A value-bearing deployment needs a dedicated auditor address, separate from the creator/deployer, and independent operational controls.

## 5. Environment variables

Copy the relevant example file and set values for your own local environment. Do not commit .env files or paste signing keys or provider keys into issues, chat, logs or screenshots.

### Frontend — apps/web/.env.example

| Variable | Required | Purpose / example |
|---|---:|---|
| VITE_CHAIN_ID | No | Present in the example file, but the current client chain definition is hard-coded to 44005; changing this variable alone does not change the network. |
| VITE_RPC_URL | No | JSON-RPC URL; default is https://rpc-test.qday.info. |
| VITE_TRIBUTARY_ADDRESS | Yes for app use | Address of the deployed Tributary contract. |
| VITE_AUDITOR_API_URL | No | Auditor API base URL; local default is http://localhost:8787. |
| VITE_EXPLORER_URL | No | Explorer base URL; default is https://explorer-test.qday.info. |
| VITE_DEPLOYMENT_BLOCK | Recommended | Deployment block used to bound event indexing; current deployment is 5341566. |

Vite exposes variables prefixed with VITE_ to browser code. The current chain ID is defined in the frontend source as 44005 rather than read from VITE_CHAIN_ID. Never put private keys or API secrets in frontend variables.

### Auditor service — services/auditor/.env.example

| Variable | Required | Purpose / example |
|---|---:|---|
| PORT | No | HTTP port; default 8787. |
| RPC_URL | Yes for chain access | Aevum Testnet RPC URL. |
| TRIBUTARY_ADDRESS | Yes | Contract address the service reads and signs for. |
| AUDITOR_SIGNING_KEY | Yes for signing | Secret key whose address must equal the contract's immutable auditor(). Store only as a hosting secret or local secret. |
| AUDITOR_MODE | No | mock (default) or live. |
| DAILY_LIVE_BUDGET | No | Daily live-model request budget; default 20. |
| LLM_API_KEY | Only in live mode | Google AI Studio provider key. |
| LLM_MODEL | No | Google model name; default gemini-3.5-flash-lite. |
| WEB_ORIGIN | No | Allowed browser origin(s); default http://localhost:5173. Multiple comma-separated origins are supported. |
| OPENROUTER_API_KEY | Optional fallback | OpenRouter key used if the Google request fails. |
| OPENROUTER_MODEL | No | OpenRouter fallback model; default google/gemma-4-31b-it:free. |
| PER_CREATOR_HOURLY_LIMIT | No | Per-creator request limit; default 5. |
| DATA_DIR | No | Local signed-report cache directory; default .data. |

The service defaults to deterministic mock mode and does not need an LLM key in that mode. Live mode requires a provider key. The deterministic checks are still applied in live mode; flagged prompt-injection and prohibited-content patterns force High risk. The final tier is always floored at the on-chain baseline.

### Deployment-only variables

The Foundry deployment script reads these from a local, gitignored shell environment:

| Variable | Purpose |
|---|---|
| RPC_URL | Aevum Testnet RPC URL. |
| TUSD8_ADDRESS | tUSD8 token contract address. |
| DEPLOYER_ADDRESS | Public address selected to deploy and act as the immutable auditor in the supplied deployment script. |
| DEPLOYER_KEYSTORE | Name of the locally imported Foundry keystore account; the script does not read a raw private key from .env. |

The deployment script uses demo-compressed time parameters. Review [DEPLOYMENT.md](DEPLOYMENT.md) before deploying a new immutable contract. A new deployment also requires updating both hosted applications.

## 6. Step-by-step reproduction

### Prerequisites

- Git
- Node.js and npm
- Foundry (forge and cast)
- A browser wallet with a testnet-only account
- Aevum Testnet tQDAY for gas and tUSD8 for campaign actions

### A. Clone and test the contracts

~~~bash
git clone https://github.com/Hamad-pk/Tributary.git
cd Tributary
forge install
forge build
forge test
~~~

The contract compiler is Solidity 0.8.28 with the Shanghai EVM target. The repository's CI also runs the frontend and auditor-service checks. See [TESTING.md](TESTING.md) for the precise suite scope and what has and has not been verified.

### B. Run the auditor API

~~~bash
cd services/auditor
cp .env.example .env
# Set TRIBUTARY_ADDRESS and RPC_URL in .env.
npm install
npm run dev
~~~

For local deterministic testing, leave AUDITOR_MODE=mock. Set AUDITOR_SIGNING_KEY only in the local secret environment, and only to the key corresponding to the contract's immutable auditor address. Never commit it.

Check service readiness:

~~~bash
curl http://localhost:8787/health
~~~

A healthy response includes "ok":true, "chainId":44005 and "signerMatches":true.

### C. Run the web application

In a second terminal:

~~~bash
cd apps/web
cp .env.example .env
# Set VITE_TRIBUTARY_ADDRESS and VITE_DEPLOYMENT_BLOCK.
npm install
npm run dev
~~~

Open the Vite URL shown in the terminal (normally http://localhost:5173). Connect a testnet wallet and switch it to Aevum Testnet (chain ID 44005). Confirm that the contract address and token balances shown by the app are the intended testnet values.

### D. Reproduce a report request

Use a campaign that is still PendingReport and whose report deadline has not elapsed. The campaign text sent to the API must be identical, after the documented sanitization/canonicalization, to the text whose hash was stored on-chain at campaign creation.

Example request:

~~~bash
curl -X POST http://localhost:8787/api/reports \
  -H 'content-type: application/json' \
  -d '{
    "campaignId": "1",
    "content": {
      "title": "Community garden tools",
      "description": "Funding for shared tools and accessible raised beds.",
      "deliverables": ["Purchase and inventory shared garden tools"],
      "evidenceLinks": ["https://example.org/project-plan"]
    }
  }'
~~~

The example campaign ID and content are illustrative; the content will only pass if its canonical hash matches that campaign's on-chain contentHash. A successful response contains report, signature, rationale, provider, model, mode, promptVersion and the normalized content. Treat the signature as untrusted until the contract verifies it.

The API does not submit the report on-chain. The connected wallet must call submitReport(id, report, signature) before the on-chain report deadline. If the deadline has elapsed, the contract rejects report submission; the permissionless fallback is openWithoutReport(id), which opens at High risk.

### E. Contract integration examples

The web application uses viem and the contract ABI in [apps/web/src/contract.ts](apps/web/src/contract.ts). The following signatures are the principal integration surface:

~~~solidity
function createCampaign(
    uint256 goal,
    uint64 duration,
    uint256 bond,
    bytes32 contentHash
) returns (uint256 id);

function submitReport(
    uint256 id,
    Report report,
    bytes signature
);

struct Authorization {
    address from;
    uint256 validAfter;
    uint256 validBefore;
    bytes32 salt;
    uint8 v;
    bytes32 r;
    bytes32 s;
}

function openWithoutReport(uint256 id);
function contribute(uint256 id, uint256 amount);
function contributeWithAuthorization(uint256 id, uint256 amount, Authorization a);
function finalize(uint256 id);
function exit(uint256 id);
function requestRelease(uint256 id);
function claimTranche(uint256 id);
function withdraw(address to);
~~~

A viem integration submits the API response using the wallet client and the same ABI:

~~~ts
await walletClient.writeContract({
  address: tributaryAddress,
  abi,
  functionName: "submitReport",
  args: [BigInt(result.report.campaignId), {
    campaignId: BigInt(result.report.campaignId),
    contentHash: result.report.contentHash,
    tier: result.report.tier,
    flags: BigInt(result.report.flags),
    policyVersion: BigInt(result.report.policyVersion),
    issuedAt: BigInt(result.report.issuedAt),
    expiry: BigInt(result.report.expiry),
  }, result.signature],
  account,
  chain,
});
~~~

The actual Report tuple is EIP-712 typed data with fields campaignId, contentHash, tier, flags, policyVersion, issuedAt and expiry. The contract verifies the signature, chain/domain, campaign, content hash, policy version and validity window. Always use the ABI shipped with the matching contract version.

### Auditor API reference

| Method and path | Purpose | Success response |
|---|---|---|
| GET /health | Checks required configuration, RPC chain ID and signer match. | ok, service, mode, chainId, signerMatches. |
| GET /api/campaigns/:id | Returns locally cached content/report and selected on-chain campaign facts. | content, report, onchain. |
| POST /api/reports | Validates campaign content and eligibility, assesses risk, and returns a signed report. | report, signature, rationale, provider/model metadata and normalized content. |

The POST body is {"campaignId":"<decimal campaign id>","content":{"title":"...","description":"...","deliverables":["..."],"evidenceLinks":["..."]}}. The API accepts JSON up to 12 KB at the HTTP layer; normalized campaign content is limited to 8 KB, with title, description, deliverable and evidence-link field limits enforced by the service. Errors return an error string and an HTTP error status.

## 7. Known constraints and security notes

- **Demo timings:** the deployed report window is 30 seconds. It is immutable for this contract instance; a different value requires a new deployment. Campaign funding duration and report window are separate.
- **Key separation:** this deployment uses the same address for auditor and creator/deployer. Do not use it for meaningful funds.
- **Report verification:** a live signed-report submission has not yet been verified end-to-end against the deployed contract. The API health check verifies configuration and signer matching, not a complete campaign report flow.
- **Lifecycle verification:** tranche release and claim, abandonment distribution, and the full lifecycle still require further end-to-end verification on the deployed instance.
- **Serverless persistence:** on Vercel, signed-report cache is in warm function memory and is not durable or shared across instances. The browser also keeps campaign content locally on the creating device. A shared database/KV store is needed for production persistence and cross-device report viewing.
- **Rate limiting:** current API rate limits are process-memory based and best-effort on serverless instances. A shared rate-limit store is needed for production.
- **Token trust:** tUSD8 is an upgradeable token controlled outside Tributary. Its issuer/proxy administrator may be able to pause, block or change token behaviour. Tributary cannot remove that external trust assumption.
- **Chain integration:** Aevum Testnet log queries are limited to 1,000 blocks per request; the frontend chunks event reads and should be configured with the deployment block.
- **Explorer verification:** the recorded probe source-verification attempt produced a partial match. Full source verification of the deployed Tributary contract has not been established.
- **Audit status:** no independent security audit has been completed. Tests, static checks and testnet operation do not prove the system secure. Do not use with production funds.

## 8. Testing

CI covers contract, frontend and auditor-service checks. The invariant harness contains 15 invariant properties and a reachability test. The mutation suite contains 105 deliberate bugs; a local WSL run on 10 December 2026 caught all 105. The separate real-tUSD8 fork suite passed 2/2 locally. These are recorded test results, not guarantees of correctness. See [TESTING.md](TESTING.md), [docs/THREAT-TEST-MATRIX.md](docs/THREAT-TEST-MATRIX.md), and [docs/INVARIANTS.md](docs/INVARIANTS.md).

## 9. Roadmap

The implemented contract scope is C1–C6: campaign creation and baseline (C1), signed auditor report and no-report fallback (C2), contribution/finalization/withdrawal accounting (C3), failed-campaign exits (C4), tranche release (C5), and active/abandoned exits and bond settlement (C6).

Outstanding work includes:
- Verify the complete signed-report flow against the deployed instance.
- Exercise tranche release, challenge, claim, abandonment and bond settlement end-to-end on testnet.
- Add durable shared storage and distributed rate limiting before production hosting.
- Separate creator/deployer and auditor keys in a new deployment.
- Complete full source verification and obtain an independent security review before any production use.

See [docs/ROADMAP.md](docs/ROADMAP.md) for the dependency-ordered project plan and [DEPLOYMENT.md](DEPLOYMENT.md) for a new testnet deployment procedure.

## 10. Demo video and submission

**Demo video:** not yet published. Add a public, viewable 3–5 minute recording URL here before submitting the hackathon entry.

Suggested recording order:
1. Introduce the crowdfunding problem and show the campaign list and risk-tier model.
2. Create a campaign and show the on-chain baseline plus the auditor report flow.
3. Show a contribution and the campaign funding state.
4. Show the tranche challenge window and backer exit path, or clearly label any part that is a test-only walkthrough rather than a verified deployed flow.
5. Show the no-report High-risk fallback and close with the architecture and current limitations.

For the submission form, provide the public GitHub repository URL, the public demo video URL, and the deployed frontend URL. Confirm the official hackathon rules and required submission fields before submitting.

## 11. Project lineage

Tributary is a new product and a fresh codebase built for the Aevum Builder Challenge. No code, contracts or documents are imported from TrustLayer or an earlier repository. The development method uses specification-first planning, requirement IDs, a threat-test matrix and documented limitations. See [NOTICE](NOTICE).

## 12. Authorship

Project author and maintainer: **Hamad-pk**. The project source, product decisions and documentation are maintained in this repository. Third-party components and their license terms are recorded in [NOTICE](NOTICE).

## License

MIT. See [LICENSE](LICENSE).
