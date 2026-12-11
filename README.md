# Tributary

Tributary is a crowdfunding application on the Aevum testnet. Campaign funds are released on a **risk-tiered schedule**. A deterministic on-chain baseline sets each campaign's risk tier from verifiable facts. An auditor can submit an EIP-712-signed risk assessment that may only **escalate** that tier, never lower it. Backers can exit and receive their pro-rata share of funds that remain locked. The auditor does not control or transfer funds.

> **Project status:** The C1–C6 contract functionality is implemented and a Tributary instance is deployed on Aevum Testnet (chain ID 44005). The frontend and auditor API are hosted on Vercel. The auditor service health endpoint reports live mode. A live signed-report submission has not yet been verified end-to-end against the deployed contract. Tranche release and claim, abandonment distribution, and the full lifecycle also require further end-to-end verification. The deployed instance uses demo-compressed time parameters, including a 30-second report window. Independent security review has not been completed. Passing tests are not proof of security.

## Core functionality

- **Campaign creation:** creators set a goal, funding duration, campaign content and a bond. The contract records a deterministic baseline risk tier.
- **Auditor report:** a valid EIP-712 report may raise the baseline tier. It cannot lower the baseline or move funds.
- **No-report fallback:** if no valid report is submitted before the report deadline, anyone may open the campaign at High risk.
- **Contributions and accounting:** backers contribute through approve-and-contribute or the one-transaction EIP-3009 authorization path. Payouts use a pull ledger and `withdraw(to)`.
- **Backer exits:** eligible backers can exit and receive their pro-rata share of funds that remain locked. Rounding dust is handled by the last backer out.
- **Tranche releases:** creators request releases; backers have a tier-dependent challenge window to exit before the tranche can be claimed.
- **Abandonment and bond:** anyone may mark an inactive campaign abandoned after the configured idle period. The bond is distributed to backers who remain in the campaign, or returned to the creator in the states permitted by the contract.

The repository's CI includes Foundry, frontend and auditor-service checks. The invariant harness contains 15 invariant properties and a reachability test. The mutation suite contains 105 deliberate bugs; a local WSL run on 10 December 2026 caught all 105. The separate real-tUSD8 fork suite passed 2/2 locally. See [TESTING.md](TESTING.md) for scope and limitations.

## Deployed testnet instance

| Item | Value |
|---|---|
| Network | Aevum Testnet |
| Chain ID | `44005` |
| Tributary contract | `0x2f9e413020307df5f5d50982b4157eceebb0219f` |
| Deployment transaction | `0x12a419b91742641d01cb46109394bc5f89c3f3afb16f472f6932772b3026e9a1` |
| Deployment block | `5,341,566` |
| Immutable auditor | `0xE1d402E447557C7ac19a59d892A9506eF3471fcA` |
| Payment token | tUSD8 (`0x456569838f1d43009A91ebA4263147Afd7233483`, 6 decimals) |

The contract's auditor address is immutable. In this deployment, the auditor and creator/deployer addresses are the same. The hosted auditor service therefore uses a signing key that also has creator permissions on this test deployment. This is a material key-separation limitation; do not use this deployment for meaningful funds. A deployment intended to hold meaningful value should use a dedicated auditor address distinct from the creator/deployer.

## Run the applications locally

Frontend:

```bash
cd apps/web
cp .env.example .env
npm install
npm run dev
```

Auditor service:

```bash
cd services/auditor
cp .env.example .env
npm install
npm run dev
```

Configure the same deployed contract address in both environments. The auditor signing key must correspond to the contract's immutable `auditor()` address. Keep signing and provider keys in the service's secret environment; never commit them.

The auditor service supports deterministic mock mode and live provider mode. A report is signed only when the configured signing key matches the contract's auditor address. If a report is unavailable or the report window expires, the contract's `openWithoutReport` path opens the campaign at High risk.

## Hosting and operational limitations

- Frontend: [tributary-src.vercel.app](https://tributary-src.vercel.app/)
- Auditor API: [tributary-auditor.vercel.app](https://tributary-auditor.vercel.app/)
- On Vercel, signed-report content is cached only in a warm function instance. That cache is not durable or shared across serverless instances. The browser also retains campaign content locally on the creating device. Add a shared database/KV adapter before relying on cross-device report viewing or production persistence.
- API rate limits use process memory and are best-effort on serverless hosting. They reset across cold starts and instances; use a shared rate-limit store before production use.
- Set `VITE_DEPLOYMENT_BLOCK` to the deployment block so campaign event indexing stays within Aevum's 1,000-block log-query limit.
- The deployed report window is 30 seconds. It is immutable for this contract instance; changing it requires deploying a new instance and updating the application configuration.
- The contract has not undergone an independent security audit. Test results and testnet operation do not establish production security.

## Project lineage

Tributary is a new product and a fresh codebase. It does not import code from TrustLayer or an earlier repository. The repository uses a specification-first workflow, requirement IDs, a threat-test matrix and documented limitations. See [NOTICE](NOTICE).

## Authors

Hamad-pk

## License

MIT. See [LICENSE](LICENSE).
