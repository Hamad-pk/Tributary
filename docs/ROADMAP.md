# Tributary: Roadmap

Aevum Builder Challenge #1 · implementation plan and project history

Work is ordered by dependency, not by calendar. A phase starts when the gate of the
previous phase passes. Dates are tracked outside this repository.

## 1. Purpose and method

This document records the project's original dependency-ordered implementation plan. It is retained as planning history; current deployment details and outstanding verification work are summarized in the README and TESTING guide. The workflow uses specification-first planning, requirement IDs, a trust analysis with maximum loss per actor, a decision log, a threat-test matrix, tests that carry the IDs, properties enforced in CI, and documented limitations.

The product and codebase are new. No code, contracts or documents are imported from TrustLayer or any earlier repository. See the README's project-lineage section and [NOTICE](../NOTICE) for the lineage statement.

Tributary is the locked project. Any change to the idea needs a written decision in
DESIGN-DECISIONS. The original plan assumed a zero-budget implementation; current hosting and provider configuration are described in the README.

## 2. The product in one paragraph

Tributary is crowdfunding in tUSD8 where money is released on a risk-tiered schedule.
A deterministic on-chain baseline sets the tier from verifiable facts. An optional AI risk
assessment, signed by an auditor key, can only escalate that tier, never lower it. The
contract maps the final tier to a fixed tranche schedule, caps the first release at 40%,
requires a creator bond, and lets any backer exit with their pro-rata share of the funds
still locked. The auditor does not control or transfer funds.

## 3. Working agreements

- **Gates.** A phase starts only after the previous gate passes. Two deliberate
  exceptions: the throwaway chain spike in P0, and frontend scaffolding.
- **Function cards.** Every function is documented before it is accepted: what it does,
  why it is needed, who can call it, what can go wrong, how it is tested (by ID), and
  security considerations.
- **Review.** Each increment is checked against its requirements and tests. Passing tests is not proof of security.
- **No hidden gaps.** A feature that does not work is labelled unfinished in the README,
  never presented as working.
- **Evidence rule.** Any claim about Aevum, tUSD8 or the hackathon rules carries a source
  or a command output. Otherwise it is marked unverified.
- **Repository hygiene.** Keep secrets out of version control, use a local Foundry keystore for deployment keys, commit only example environment files, and run a secret scan before making the repository public. Use LF line endings and the documented shell commands for reproducible local builds.
- **Zero budget.** This was an original planning constraint; current hosting and provider configuration may differ. The README documents the current runtime settings.

## 4. Phases and gates

| Phase | Main outputs | Gate to pass |
|---|---|---|
| P0 Setup and chain facts | Repo, MIT license, .gitignore, CI skeleton, throwaway chain spike, chain facts register, free LLM API signup test | Spike results recorded |
| P1 Specification set | User stories with IDs, actors and trust, decisions D-1..D-10, lifecycle, tier policy, threat-test matrix v0, invariant list, frozen report schema | Every story has acceptance IDs, every threat has a mechanism and planned test, each decision has a documented rationale and alternatives |
| P2 Contract increments | C1..C6 with function cards and unit tests | Core flow works on a fork and on Aevum, every in-scope revert path tested |
| P3 Testing and security | Fuzz, adversarial, invariants, mutation check, Slither triage, fork tests, critical review | Contract freeze |
| P4 Auditor service | Baseline mirror, schema validation, mock mode, free-tier provider adapter, signer, cache, red-team suite | Red-team gate passes, works without an API key |
| P5 Frontend | Campaign list, campaign detail, creation, creator actions, wallet and network handling | Feature freeze |
| P6 Deploy and demo ops | Testnet deployment, hosted applications, demo configuration and operational checks | Deployment facts recorded; limitations documented |
| P7 Docs, video, submission | README with problem, architecture flowcharts, workflows, environment variables, testnet addresses, reproduction steps, ABI/API examples, constraints, roadmap, lineage and authorship; public demo video; submission fields | README checklist complete; video link opens without login; submission fields complete |

P4 runs in parallel with P3 because the report schema and EIP-712 typed data are frozen in P1.

## 5. Phases and implementation history

The detailed original phase plan, contract increments, testing approach, auditor design and frontend scope are retained below as planning history. Current implementation status and operational limitations are summarized in the root README and TESTING guide.

### P0. Setup and chain facts

1. Establish the repository and project structure.
2. Add LICENSE (MIT), NOTICE, .gitignore, and example environment files.
3. Configure Foundry for Solidity 0.8.28 and the Shanghai EVM target.
4. Probe Aevum testnet behaviour and record the results in [CHAIN-FACTS](CHAIN-FACTS.md).
5. Record third-party starter-kit use and license terms where applicable.

### P1. Specification set

| Document | Content |
|---|---|
| USER-STORIES | Stories for backer, creator, auditor service and observer |
| ACTORS-AND-TRUST | Trust assumptions and maximum loss per actor |
| DESIGN-DECISIONS | Decisions, alternatives and rationale |
| LIFECYCLE | State machine and time windows |
| TIER-POLICY | Baseline rules, tier table, policy version and caps |
| AUDITOR-SPEC | Report schema, EIP-712 typed data, flag enum and failure modes |
| THREAT-TEST-MATRIX | Threats, mitigations and test IDs |
| INVARIANTS | Accounting, safety and authorization properties |

### P2. Contract increments

| ID | Increment | Scope |
|---|---|---|
| C1 | Campaign creation | createCampaign, creator bond, deterministic baseline tier and views |
| C2 | Auditor report | EIP-712 submitReport, openWithoutReport, final tier is never below baseline |
| C3 | Contributions and accounting | Approve-based and EIP-3009 contributions, finalization, pull ledger and withdraw(to) |
| C4 | Failed campaign exit | Pro-rata refunds and last-exiter dust handling |
| C5 | Tranche release | requestRelease, claimTranche and first-tranche cap |
| C6 | Abandonment and bond | Active/abandoned exits, markAbandoned, bond distribution and reclaimBond |

### P3. Testing and security

The test strategy includes unit, fuzz, adversarial, invariant, mutation, static-analysis and real-token fork tests. The current results and limitations are recorded in [TESTING.md](../TESTING.md); passing tests are not a substitute for independent security review.

### P4. Auditor service

The service canonicalizes and hashes campaign content, checks it against on-chain state, computes deterministic risk flags, optionally calls a live model, applies the baseline floor, and signs a typed EIP-712 report. Mock mode is deterministic and does not require a model provider key. The contract remains the authority for signature acceptance and fund movement.

### P5. Frontend

The frontend is a React, TypeScript and Vite application using viem for EVM reads and wallet transactions. It provides campaign discovery, campaign details, creation, contribution, exits, creator tranche actions and report information. Current frontend configuration is listed in the README.

### P6. Deploy and demo operations

The project has a deployed Aevum testnet instance and hosted frontend/auditor API. The root README records their addresses, configuration and known gaps. The deployed report window is demo-compressed and immutable for that instance.

### P7. Docs, video and submission

The P7 checklist is maintained in the root README. The README is the entry point for judges and contributors; supporting specification, trust, threat, testing and deployment details remain in linked documents.

Demo scenes planned for the recording:

1. A creator with history receives the deterministic baseline tier and the report is shown.
2. Suspicious campaign text triggers deterministic risk flags and cannot lower the baseline.
3. A tranche challenge and backer exit are demonstrated, with any unverified deployed behaviour labelled clearly.
4. An invalid/forged report is rejected, or the no-report fallback opens the campaign at High risk.

The demo video should be 3–5 minutes and accessible without login. Add its public URL to the README before submission. The submission form should include the public repository, public video and deployed application links, subject to the official hackathon rules.

## 6. IDs and traceability

| Prefix | Meaning |
|---|---|
| US | User story |
| ACC | Accounting invariant |
| SAFE | State-machine safety property |
| AUTH | Authorization rule |
| TIER | Tier policy rule |
| AUD | Auditor service requirement |
| THR | Threat |
| D | Design decision |

Test names embed IDs. CI includes a traceability check for requirement references.

## 7. Documentation map

- Root: [README](../README.md), [DEPLOYMENT](../DEPLOYMENT.md), [TESTING](../TESTING.md), [NOTICE](../NOTICE), [LICENSE](../LICENSE).
- docs/: [SPEC](SPEC.md), [USER-STORIES](USER-STORIES.md), [ACTORS-AND-TRUST](ACTORS-AND-TRUST.md), [DESIGN-DECISIONS](DESIGN-DECISIONS.md), [LIFECYCLE](LIFECYCLE.md), [TIER-POLICY](TIER-POLICY.md), [AUDITOR-SPEC](AUDITOR-SPEC.md), [THREAT-TEST-MATRIX](THREAT-TEST-MATRIX.md), [INVARIANTS](INVARIANTS.md), [CHAIN-FACTS](CHAIN-FACTS.md), and function cards.

## 8. Judging coverage

| Criterion | Project evidence |
|---|---|
| UX and presentation | Risk tier, tranche schedule, campaign details and wallet flows |
| Clear demo | Reproducible testnet walkthrough with limitations stated |
| Documentation | README, linked specifications, test guide and deployment guide |
| Innovation | Asymmetric auditor authority and risk-tiered release |
| Technical quality and integration | EIP-712 reports, EIP-3009 and approve-based contributions, pull ledger and fork tests |
| Real-world utility | Crowdfunding use case and documented limitations |
| Safety, trust and controls | Baseline floor, creator bond, backer exit rights, threat matrix and test coverage |

## 9. Risk register

| Risk | Mitigation / status |
|---|---|
| Model variance and API availability | Deterministic checks and mock mode; live model is optional |
| Auditor key compromise | Contract limits authority to report escalation; production key separation is still required |
| tUSD8 issuer controls | External token issuer/proxy risk remains |
| Serverless cache and rate limits | Current in-memory behaviour is documented; shared storage is needed for production |
| Testnet timing | Demo-compressed immutable parameters; deploy a new instance to change them |
| Incomplete end-to-end verification | README labels report and lifecycle verification gaps explicitly |
| Security assurance | No independent audit completed; do not use with production funds |

## 10. Submission checklist

- Public repository URL opens in a logged-out browser.
- No private keys, .env files or API keys are committed.
- README covers the P7 checklist and provides reproduction instructions.
- Deployed testnet addresses and known constraints are documented.
- Demo video link works without login and is 3–5 minutes.
- Hackathon submission form contains the repository, video and required project links.
- Team/author information matches the official registration and submission rules.
