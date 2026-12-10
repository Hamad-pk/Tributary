# Tributary: Roadmap

Aevum Builder Challenge #1 · internal planning document · schedule-free

Work is ordered by dependency, not by calendar. A phase starts when the gate of the
previous phase passes. Dates are tracked outside this repository.

## 1. Purpose and method

This roadmap is the plan followed before any contract code exists. The method is borrowed
from TrustLayer: specification first, requirement IDs, a trust analysis with maximum loss
per actor, a decision log, a threat-test matrix, tests that carry the IDs, properties
enforced in CI, and honest limitations.

The product and every line of code are new. Nothing is imported from TrustLayer or any
earlier repository, and the README says so.

Tributary is the locked project. Any change to the idea needs a written decision in
`DESIGN-DECISIONS`. The plan assumes zero budget: no paid API, hosting or tooling.

## 2. The product in one paragraph

Tributary is crowdfunding in tUSD8 where money is released on a risk-tiered schedule.
A deterministic on-chain baseline sets the tier from verifiable facts. An AI risk
assessment, signed by an auditor key, can only escalate that tier, never lower it. The
contract maps the final tier to a fixed tranche schedule, caps the first release at 40%,
requires a creator bond, and lets any backer exit with their pro-rata share of the funds
still locked. The AI never touches funds.

## 3. Working agreements

- **Gates.** A phase starts only after the previous gate passes. Two deliberate
  exceptions: the throwaway chain spike in P0, and frontend scaffolding.
- **Function cards.** Every function is documented before it is accepted: what it does,
  why it is needed, who can call it, what can go wrong, how it is tested (by ID), and
  security considerations.
- **Explain-back.** Before an increment is accepted, the owner explains it in their own words
  and the engineer challenges it. Passing tests is not proof of security. *Waived by the owner for
  the specification phase (see DESIGN-DECISIONS, Decision authority); the README discloses this.*
- **No hidden gaps.** A feature that does not work is labelled unfinished in the README,
  never presented as working.
- **Evidence rule.** Any claim about Aevum, tUSD8 or the hackathon rules carries a source
  or a command output. Otherwise it is marked unverified.
- **Repository hygiene.** Repo root is `D:\tributary` (`/mnt/d/tributary` in WSL), an owner
  decision that replaces the earlier WSL-home preference; no spaces in the path. Known cost:
  slower builds and test runs on a Windows drive, mitigated by LF line endings
  (`.gitattributes`), `core.fileMode=false`, and running scripts with `bash script.sh`. Docs
  committed first so history shows design before code, no secrets (Foundry keystore for keys,
  `.env.example` only), secret scan before the repo is public.
- **Disclosure.** The README carries a lineage note and an honest AI-assistance note.
- **Zero budget.** Nothing in the plan may cost money. The LLM stage uses a free-tier
  provider behind an adapter (D-9), judging relies on pre-generated signed reports, and
  the mock auditor is the default.

## 4. Phases and gates

| Phase | Main outputs | Gate to pass |
|---|---|---|
| P0 Setup and chain facts | Repo, MIT license, `.gitignore`, CI skeleton, throwaway chain spike, chain facts register, free LLM API signup test | Spike results recorded |
| P1 Specification set | User stories with IDs, actors and trust, decisions D-1..D-10, lifecycle, tier policy, threat-test matrix v0, invariant list, frozen report schema | Every story has acceptance IDs, every threat has a mechanism and planned test, owner can explain each decision unaided |
| P2 Contract increments | C1..C6 with function cards and unit tests; C7 deferred | Core flow works on a fork and on Aevum, every in-scope revert path tested |
| P3 Testing and security | Fuzz, adversarial, invariants, mutation check, Slither triage, fork tests, critical review | Contract freeze |
| P4 Auditor service | Baseline mirror, schema validation, mock mode, free-tier provider adapter, signer, cache, red-team suite | Red-team gate passes, works without an API key |
| P5 Frontend | Five pages, wallet and network handling, transaction states | Feature freeze |
| P6 Deploy and demo ops | Final deployment, seeded history with pre-generated signed reports, compressed demo windows | Three clean end-to-end runs |
| P7 Docs, video, submission | README, SECURITY, TESTING, ARCHITECTURE, demo video, DoraHacks submission | Checklist passes |

P4 runs in parallel with P3 because the report schema and EIP-712 typed data are frozen in P1.

## 5. Phase details

### P0. Setup and chain facts

1. Create the repo at `D:\tributary`; the first commit is this roadmap.
2. Add LICENSE (MIT), NOTICE, `.gitignore`, `.env.example`.
3. Configure `foundry.toml`: `evm_version = shanghai`, pinned solc, default / ci /
   invariant profiles.
4. Run a throwaway spike, kept off `main`, that proves: deploy to Aevum, a `transferFrom`
   balance-delta check, a permit signed against the real tUSD8 domain, an event read over
   a wide block range, legacy transaction handling, and an explorer verification attempt.
   Record every result in `docs/CHAIN-FACTS.md`.
5. If the starter kit is obtainable, reuse its Shanghai opcode checker with credit and
   the MIT notice. Otherwise write a short opcode scan.

### P1. Specification set

| Document | Content | Done when |
|---|---|---|
| USER-STORIES | Stories US-n for backer, creator, auditor service, observer | Each has acceptance criteria with IDs |
| ACTORS-AND-TRUST | Trust assumptions and maximum loss per actor, including the auditor key and the tUSD8 issuer | Every actor has a stated worst case |
| DESIGN-DECISIONS | D-1 to D-9 with alternatives and reasons | Owner can defend each one aloud |
| LIFECYCLE | State machine and time windows | Every transition has a caller and a guard |
| TIER-POLICY | Baseline rules, tier table, policyVersion, caps | Parameters fixed and versioned |
| AUDITOR-SPEC | Report schema, EIP-712 typed data, flag enum, failure modes | Frozen before P4 starts |
| THREAT-TEST-MATRIX | Each threat, its mechanism, its planned test IDs | No threat without a planned test |
| INVARIANTS | ACC, SAFE, AUTH properties in plain language | Each maps to a handler action set |

### P2. Contract increments

| ID | Increment | Key tests | Cut priority |
|---|---|---|---|
| C1 | `createCampaign`, bond, baseline tier, views | Bond floor, goal bounds, tier table, balance-delta accounting | Keep |
| C2 | `submitReport` (EIP-712), `openWithoutReport`, tier = max(baseline, report) | Replay, expiry, wrong campaign or content hash, forged signer, report below baseline ignored | Keep |
| C3 | `contribute` (approve) and `contributeWithAuthorization` (EIP-3009), `finalize`, owed ledger, `withdraw(to)` | Minimum amount, creator blocked, campaign-bound authorization nonce, payee-only token call, replay, deadline boundary, reentrancy, state zeroed before transfer | Keep |
| C4 | Refunds for failed campaigns through exit | Pro-rata exactness, one exit per backer, last-exiter dust | Keep |
| C5 | `requestRelease`, `claimTranche`, 40% first-tranche cap | Order, window boundary, amount after exits, last tranche sweep | Keep |
| C6 | Exit in Active and Abandoned, `markAbandoned`, bond distribution, `reclaimBond` | Exit versus claim ordering, bond never both returned and distributed | Keep |
| C7 | Timelocked auditor rotation | Cannot touch funds, timelock bounds | Deferred; not part of this hackathon submission |

Submission scope: C1-C6. C7 auditor rotation is deliberately deferred; the no-report fallback
already opens a campaign as High. The C6 creator bond is implemented and retained. Live LLM
mode is optional for the demo; deterministic mock assessment and valid signed reports are the
priority.
Never cut: the deterministic baseline, the tier-floor rule, exit rights, the pull ledger, or a
working tUSD8 payment flow.

### P3. Testing and security

- **Unit tests** cover every transition, authorization, revert and exact time boundary.
  Test names embed the requirement IDs.
- **Fuzz tests** cover pro-rata exactness, tranche amounts after exits, boundary
  exclusivity, and authorization over arbitrary callers and times.
- **Adversarial tests** use a mock tUSD8 with blacklist and pause switches to prove one
  blocked address never blocks another, plus donated tokens, EIP-3009 payee-only enforcement and
  replay protection, replayed reports and reentrant receivers.
- **Invariants** use a state-aware handler mixing valid actions, invalid calls, boundary
  time jumps and direct token donations, with per-action hit counts checked so the suite
  cannot pass vacuously.
- **Mutation check** with at least eight deliberate bugs, all caught: phantom owed
  balance, exit not zeroed, tranche off by one, report allowed to lower the tier, 40% cap
  removed, bond both returned and distributed, owed not zeroed before transfer, finalize
  boundary off by one. Run locally, documented in `TESTING.md`.
- **Static analysis and fork tests.** Slither with every finding triaged in `SECURITY.md`,
  and fork tests against the real tUSD8 on Aevum.
- **Critical review.** The frozen contract is reviewed adversarially and every weakness
  written down before the freeze.

Targets are coverage of every ID and every revert path, not test counts.

### P4. Auditor service

- **Inputs:** structured on-chain facts plus the creator's text, treated as hostile and
  delimited. The model never sees names or locations and fetches no URLs in the MVP.
- **Pipeline:** canonicalize and hash inputs, call the model, validate output against a
  strict schema (tier, flags from a fixed enum, short rationale), apply the max rule
  against the baseline, sign EIP-712, cache by input hash + model version + prompt
  version so retries are idempotent.
- **Modes:** a deterministic mock is the default, so judges can reproduce everything
  without keys. Live mode calls a free-tier LLM through a provider-agnostic adapter
  (OpenAI-compatible endpoints, Google AI Studio or OpenRouter first; D-9). Every report
  records provider, model and mode. Reports for seeded campaigns are generated ahead of
  time, signed and committed.
- **Failure handling:** a timeout or invalid output falls back to the contract's
  open-as-High path. Per-address rate limits, an input size cap and a daily call budget
  set below the provider's free quota.
- **Keys:** the signing key lives in an environment variable, never in the repo. The
  README names a KMS as the production path. The free-tier LLM key is handled the same
  way and revoked after the hackathon; only fictional campaign data is ever sent to it.
- **Red-team gate:** at least 20 adversarial creator inputs. Output must be schema-valid,
  never below the baseline, and injection attempts must be flagged. CI gate.

### P5. Frontend

React, TypeScript, Vite, wagmi, viem. Pages: campaign list; campaign detail (risk card,
tier and schedule, progress, contribute, exit); create campaign (bond, evidence links);
creator dashboard (tranche timeline, request release); report viewer that checks the
report hash against the inputs.

Requirements: wallet connect, add and switch to chain 44005, transaction states with
explorer links, custom-error messages in plain language, HTTP polling only, event reads
in chunks of 1,000 blocks, mobile layout, basic accessibility, a clear mock-auditor banner.

### P6. Deploy and demo ops

Final deployment after the contract freeze. Record address, deploy transaction, block and
commit hash. Use explorer verification if it works, otherwise a bytecode check script plus
the commit hash. Seed testnet creators with completed history so every tier can be shown,
with signed reports generated and committed ahead of time. Set compressed demo windows at
deploy, with enforced minimum floors (D-6). Run the full demo three times without
intervention and record a backup of each scene.

### P7. Docs, video, submission

README structured to the hackathon's requirements: problem, architecture flowcharts, core
workflows, environment variables, testnet addresses, step-by-step reproduction,
integration depth with ABI and API examples, known constraints, roadmap, lineage note,
authorship note.

Demo script, four scenes, each an edge case:

1. A creator with history gets Low tier and receives tranches.
2. A suspicious creator with injection text is escalated to High and the injection visibly fails.
3. A tranche is contested, backers exit and the remaining funds are refunded pro rata.
4. A forged or out-of-bounds report is rejected on-chain and the auditor key is rotated,
   or the auditor is unavailable and the campaign opens as High.

Video: 3 to 5 minutes, link works without login. The DoraHacks form requires a GitHub
link and a demo video.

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

Test names embed IDs. A script fails CI if an ID in the threat-test matrix has no test,
or a test names an unknown ID.

## 7. Documentation set

Root: README, LICENSE, NOTICE, SECURITY, TESTING, `.env.example`.
In `docs/`: ROADMAP, SPEC, USER-STORIES, ACTORS-AND-TRUST, DESIGN-DECISIONS, LIFECYCLE,
TIER-POLICY, AUDITOR-SPEC, THREAT-TEST-MATRIX, INVARIANTS, ARCHITECTURE (diagrams),
CHAIN-FACTS, DEMO-SCRIPT. Each document is written when its phase runs, not at the end.

## 8. CI gates (target state)

- `forge fmt --check`, build with `evm_version = shanghai` plus the opcode check
- `forge test` (default and ci profiles) and the invariant profile
- Slither, contract size and gas snapshot
- Property scripts: no path from auditor or admin role to a token transfer, no
  `delegatecall` or `selfdestruct`, token calls only in `createCampaign`, `contribute`
  and `withdraw`
- Traceability script and the auditor red-team suite
- Frontend typecheck, lint and build
- Secret scan before the repo goes public

## 9. Judging coverage

| Criterion (points) | What proves it |
|---|---|
| UX and presentation (15) | Risk card, tranche timeline, plain-language errors, mobile layout, one-sentence pitch |
| Clear demo (10) | Four failure-first scenes, reproducible through mock mode, three clean runs |
| Documentation (10) | README to the hackathon's requirements, full docs set, diagrams |
| Innovation (20) | Asymmetric-authority AI with risk-tiered release |
| Technical quality and integration (15) | EIP-712 attestations, EIP-3009 and approve-based contributions, pull ledger, idempotent pipeline, fork tests on real tUSD8 |
| Real-world utility (15) | Sourced problem statement, business model and distribution plan, QDay mainnet path |
| Safety, trust and controls (15) | Bounded auditor, bond, exit rights, red-team suite, threat matrix, honest limitations |

## 10. Risk register

| Risk | Mitigation | Decision trigger |
|---|---|---|
| Crowdfunding track is not actually empty | Differentiate on asymmetric authority and risk-tiered release | Re-check entries when visible |
| Rubric favors agentic payments; Tributary is an advisor | Describe honestly, claim no more than it does | None, accept the risk |
| Aevum behaves differently from Ethereum (cdk-erigon validium) | P0 spike, fork tests, early deploy | Any spike failure |
| tUSD8 issuer can pause, block or possibly upgrade | Pull ledger, blacklist tests, documented assumption | Proxy check result |
| LLM variance and API dependence | Mock default, cache, live mode optional | Red-team gate fails twice |
| Reputation farming and self-funding | Bond, 40% cap, UI concentration display, documented limitation | None |
| Existing-product rule | Fresh repo, no imports, lineage note | None |
| DoraHacks access limited during review | Submit early, keep proof of submitted fields | — |
| Zero budget | Free-tier adapter, pre-generated signed reports, mock default, daily call budget under free quota | Both signups fail: drop the live-AI claim from the pitch |
| Idea churn | Idea frozen, changes only by written decision | None |

## 11. Submission checklist

- Submitted well before the deadline
- Repo is public and opens in a logged-out browser
- No private keys, `.env` files or API keys in the repo or its commit history
- README lets a stranger run the project
- Contracts are deployed on the official Aevum testnet
- Demo video link works without login
- All team members are listed and registered
- GitHub link and demo video fields are filled in on DoraHacks
