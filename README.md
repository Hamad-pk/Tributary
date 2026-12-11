# Tributary

Crowdfunding in tUSD8 on the Aevum testnet where money is released on a **risk-tiered
schedule**. A deterministic on-chain baseline sets the risk tier from verifiable facts. An
AI risk assessment, signed by an auditor key, can only **escalate** that tier, never lower
it. Backers can exit at any time with their pro-rata share of what is still locked. The AI
never touches funds.

> **Status: C1–C6 implemented; deployed to Aevum Testnet (chain ID 44005).** The owner has
> verified the deployment transaction, contract bytecode, immutable auditor address and tUSD8
> token metadata on-chain. The live test completed campaign creation, the no-report High fallback,
> a tUSD8 contribution, backer exit/refund, and creator bond reclaim. Tranche release/claim,
> abandonment distribution, and a signed auditor report have not yet been verified end-to-end
> on the deployed contract. The five-view frontend and auditor API are deployed through Vercel;
> the health endpoint reports live mode. The hosted auditor key shares the creator/deployer EOA
> because the contract auditor is immutable. C7 is deferred. Independent security review remains open.
> Passing tests are
> not proof of security.

## Working
Implemented in the deployed contract; GitHub Actions validation is recorded in the workflow runs:
- **C1:** campaign creation with a creator bond, the deterministic baseline risk tier, the release schedules.
- **C2:** the auditor's signed EIP-712 report, which can only raise the tier; the fallback that opens a campaign
  as High when no report arrives; strict signature checking. The contract's digest matches an independent Python
  implementation.
- **C3:** contributions (approve and a one-transaction EIP-3009 path bound to the campaign), finalization, the pull
  ledger of owed balances and `withdraw(to)`, with a reentrancy lock on every state-changing function.
- **C4:** exits and refunds. Any backer can leave a failed or active campaign and take their exact pro-rata share of
  what is still locked, once, with rounding dust going to the last backer out. A token issuer blocking a backer can
  stop that backer's withdrawal but never anyone's exit.
- **C5:** tranche release. The creator requests a release, backers get a challenge window (2, 4 or 7 days by tier) in
  which they can exit, then the creator claims an amount computed from the backers still in. The first release is
  never more than 40%. Completing a campaign credits the creator's history only if enough backers stayed to the end.
- **C6:** abandonment and the bond. After a long silence anyone can mark a campaign abandoned: the creator's record
  shows it, and the creator's bond is split among the backers still in, who collect it when they exit. A bond is
  returned to the creator (completed or failed campaigns, or when nobody is left) or distributed, never both.

193 Foundry test entries in the CI run: 191 unit/fuzz tests and two invariant-suite entries. The invariant harness contains 15 invariant properties plus a reachability test. The mutation suite contains 105 deliberate bugs, all 105 caught in a local WSL run on 10 December 2026. The separate real tUSD8 fork suite also passed 2/2 locally (see [TESTING.md](TESTING.md)).

## Current deployment
- Network: Aevum Testnet (chain ID `44005`)
- Tributary: `0x2f9e413020307df5f5d50982b4157eceebb0219f`
- Deployment transaction: `0x12a419b91742641d01cb46109394bc5f89c3f3afb16f472f6932772b3026e9a1`
- Deployment block: `5,341,566`
- Immutable auditor: `0xE1d402E447557C7ac19a59d892A9506eF3471fcA`
- Payment token: `tUSD8` (`0x456569838f1d43009A91ebA4263147Afd7233483`, 6 decimals)

The owner reports that a full lifecycle was exercised. The frontend reads the configured
address from `VITE_TRIBUTARY_ADDRESS`; the auditor service uses `TRIBUTARY_ADDRESS`. Do not
commit signing keys or RPC credentials.

## Off-chain app (work in progress)
- Frontend: cd apps/web && cp .env.example .env && npm install && npm run dev.
- Auditor: cd services/auditor && cp .env.example .env && npm install && npm run dev.
- Configure the same deployed address in both environments. The auditor signing key must
  correspond to the contract's immutable auditor() address. Keep it in the service's secret
  environment only; never paste it into chat or commit it.
- Mock mode is the default. A report is signed only when the service has the matching auditor
  key; otherwise let the on-chain openWithoutReport path open at High risk.
- On Vercel, signed-report content is cached only in the warm function instance; that cache is
  not durable or shared across serverless instances. The browser also retains campaign content
  locally on the creating device. Add a shared database/KV adapter before relying on cross-device
  report viewing or production persistence.
- **Key-management limitation:** the deployed contract immutable auditor is the same EOA as the
  creator/deployer. The hosted auditor therefore holds a key that can also exercise creator-only
  contract permissions. Keep Vercel project access tightly restricted and never reuse this key
  outside this test deployment. For any deployment with meaningful funds, redeploy with a dedicated
  auditor EOA distinct from the creator/deployer; this existing contract cannot rotate its auditor.
- The current API rate limits use process memory and are best-effort on serverless hosting. They
  reset across cold starts/instances; use a shared rate-limit store before production use.
- Set VITE_DEPLOYMENT_BLOCK to the deployment block so campaign event indexing stays within
  Aevum's documented 1,000-block log-query limit.

## Unfinished
Auditor rotation (C7), production-grade shared storage, provider failover, live-service
operations, independent security review and final demo rehearsal remain open. See [docs/ROADMAP.md](docs/ROADMAP.md).

## Lineage note
Tributary is a new product and a fresh codebase. Nothing is imported from TrustLayer or any
earlier repository. The development method (specification first, requirement IDs, threat-test
matrix, honest limitations) is borrowed from TrustLayer. See [NOTICE](NOTICE).

## AI-assistance note
Tributary's design, specification and code are written by an AI engineer (Claude, by Anthropic).
The human owner sets the goal, supplies accounts and testnet funds, runs the deployments and tests
on their own machine, and accepted the design by delegating all design decisions to the engineer
(recorded in [docs/DESIGN-DECISIONS.md](docs/DESIGN-DECISIONS.md)). The owner did not review every
line or every decision, and no independent security review has happened. Passing tests is not
treated as proof of security. Treat every claim here as the engineer's claim and check it against
the tests and the evidence files in `docs/evidence/`.

## Authors
Hamad-pk (owner and copyright holder). Engineering by an AI engineer, as described in the
AI-assistance note above.

## License
MIT. See [LICENSE](LICENSE).
