# Design decisions D-1 to D-10

Status of every decision: **Approved** by owner delegation (see Decision authority below). The
roadmap fixes only D-6 and D-9 in outline; the rest, including the D-10 safeguards added in this correction pass, are documented engineering decisions. Under the
roadmap's change rule, D-5 deliberately changes the roadmap's "permit contributions" plan, and that
change is recorded here.

## Decision authority

The owner stated that every decision made by the engineer is accepted and that no challenge or
explain-back is required. This waives the roadmap's explain-back rule for the specification phase.
Consequences, recorded so nothing is hidden: the design and code are written by the AI engineer
without line-by-line owner review; the README's AI-assistance note says so; no independent review
has happened. Decisions change only by a written entry in this file.

Format: decision, alternatives, why, costs, evidence, and what would change the decision.

## D-1 One immutable contract, no admin over funds
- **Decision:** a single `Tributary` contract holds every campaign. It is not a proxy, has no pause
  switch and no owner with power over funds. The only privileged role is the governor, who can
  rotate the auditor after a timelock (C7).
- **Alternatives:** a factory that deploys one contract per campaign; an upgradeable contract.
- **Why:** one address to verify and document; a smaller surface; "nobody can change the rules"
  is part of the safety story. History per creator is simple in one contract.
- **Costs:** a bug affects every campaign; mitigated by tests, invariants and the mutation check.
- **Revisit if:** per-campaign isolation becomes more valuable than simplicity.

## D-2 Pull ledger for every payout
- **Decision:** exits, tranche claims and bond returns credit `owed[account]`; `withdraw(to)` pays.
  Token calls happen only in `createCampaign`, `contribute*` and `withdraw`.
- **Alternatives:** push payments at the moment of exit or claim.
- **Why:** tUSD8 has blacklist and pause switches (verified: `paused()`, `isBlacklisted()` exist).
  With pushes, one blocked address could make a shared call revert. With a ledger, a blocked
  account only blocks its own withdrawal, and `withdraw(to)` lets it choose another destination.
- **Costs:** one extra transaction for users.
- **Evidence:** CHAIN-FACTS C02.

## D-3 Asymmetric authority: the report can only raise the tier
- **Decision:** `tier = max(baseline, reportTier)`. The contract recomputes the baseline itself.
  A lower report is ignored. The auditor key never touches funds.
- **Alternatives:** AI sets the tier freely; AI can veto a campaign; no AI.
- **Why:** an AI error or a stolen auditor key can then only make the system more cautious.
  Worst case for a compromised key is delay and griefing, not loss.
- **Costs:** the AI cannot reward a good creator; only history and bond can lower risk.
- **Revisit if:** never lower the floor without a new written decision.

## D-4 Optimistic release with a challenge window and exit rights
- **Decision:** the creator requests a tranche, waits the tier's challenge window, then claims.
  Any backer can exit during or after, receiving their pro-rata share of what is still locked.
  No milestone oracle, no voting.
- **Alternatives:** milestone voting; a trusted milestone verifier; time-based vesting with no exit.
- **Why:** nothing on-chain can judge whether a project delivered; exit rights give each backer
  the final say over their own money without trusting a verifier.
- **Costs:** passive backers can still lose money to a patient bad creator. Stated openly.
- **Also decided:** exit is not allowed while a campaign is still Open (commitment until finalize;
  nobody loses anything because a goal-met campaign refunds 100% on first exit).

## D-5 Contributions use EIP-3009 `receiveWithAuthorization` with a campaign-bound nonce
- **Decision:** one-transaction contribution by `receiveWithAuthorization` to this contract. The
  contract requires `nonce == keccak256(abi.encode(campaignId, salt))`, so a relayer or attacker
  cannot redirect a signed authorization to a different campaign. `approve` plus `contribute`
  stays as the always-available fallback. `contributeWithPermit` is dropped.
- **Alternatives:** permit-based contribution (the roadmap's plan).
- **Why:** as I understand EIP-3009, only the payee can submit a receive authorization, so it
  cannot be front-run into a failure the way a public permit signature can. The spike proved
  both flows work on the real tUSD8 and that a replayed permit reverts, so permit would still
  need a try/catch plus allowance check.
- **Costs:** depends on tUSD8 keeping this function after any upgrade; the fallback covers that.
- **Implemented in C3:** `contributeWithAuthorization(id, amount, auth)`. The contribution is credited to the signer (`auth.from`) whoever relays it, and the nonce must equal `keccak256(abi.encode(id, salt))`.
- **Evidence:** CHAIN-FACTS C09, C09b, C10. The spike only exercised the success case for
  EIP-3009; a C3 test must prove a wrong caller and a wrong campaign both fail.

## D-6 Compressed demo windows with enforced floors
- **Decision (from the roadmap):** windows are constructor parameters. The contract enforces
  floors (windows at least 30 s, funding duration at least 60 s, idle limit at least 120 s) so a
  deployment cannot be made unsafe by setting zero. Production defaults are in SPEC section 4.
- **Why:** a four-scene demo cannot wait days; floors keep the rules meaningful.
- **Evidence:** about 1.01 s block time (C01).
- **Idle limit versus challenge windows (found in C6):** the idle limit must be strictly longer than the longest challenge window, enforced in the constructor, so a creator who requests promptly can never be abandoned while waiting out the window.

## D-7 Share-based accounting with integer floors and strict receipt checks
- **Decision:** accounting as in SPEC section 6: each backer holds shares equal to their
  contribution; releases are cumulative fractions of live shares; dust goes to the last tranche or
  the last exiter. Every incoming transfer must equal the requested amount (balance delta check)
  or the call reverts.
- **Alternatives:** recompute proportions from raw balances each time; credit whatever delta arrives.
- **Why:** the formulas are exact and fuzzable. Reverting on a mismatch keeps accounting solvent
  if the token ever changes behaviour.
- **Evidence:** today there is no fee on transfer (C08), but tUSD8 is upgradeable (C03).
- **Implemented in C4:** `exit` pays `contribution * (10000 - released) / 10000` rounded down and the last backer out takes whatever is still locked, so no dust is stranded. Fuzz tests show every token is accounted for to the unit.

## D-8 Creator bond with automatic distribution on abandonment
- **Decision:** bond of at least 5% of goal, held by the contract. Returned to the creator on
  Completed, Failed, or when no backer is left; split among live backers on Abandoned.
- **Alternatives:** no bond; slashing decided by a governor.
- **Why:** skin in the game with no human judge.
- **Bond range:** between 5% and 100% of the goal. A bond above the goal adds no safety and invites overflow edge cases.
- **History credit (C5):** a completed campaign credits the creator only if enough backers are still in at the end with enough stake. Counting backers who stayed, not everyone who ever contributed, stops the cheap trick of contributing and exiting to look popular. It does not stop a determined creator using several addresses (documented limitation).
- **Implemented in C6:** abandonment is permissionless and clock-based; the bond is split by stake among the backers who are still in at that moment, with the last backer out taking the remainder; it can never also be returned to the creator, and a campaign whose bond was returned can never be abandoned.
- **Costs:** abandonment is judged only by inactivity. A creator who stays active but delivers
  nothing is only limited by exit rights.

## D-9 The AI stage: free-tier provider behind an adapter, mock by default
- **Decision (from the roadmap):** deterministic mock is the default. Live mode calls a free-tier
  model through a provider-agnostic adapter. Reports for seeded campaigns are pre-generated,
  signed and committed. A timeout or invalid output falls back to the open-as-High path.
- **Provider order (from the spike):** Google AI Studio first, OpenRouter second, then nothing.
  Default pinned model: Google `gemini-3.5-flash-lite`. Evidence across three runs:
  `gemini-2.5-flash-lite` appeared in Google's model list but returned 404 "no longer available to
  new users", so a list is not proof of access; `gemini-3.5-flash-lite` then returned a normal answer
  (HTTP 200). OpenRouter's free `google/gemma-4-31b-it:free` returned 429, then 200, then 429, so it is
  a fallback at best. Models can disappear or throttle without notice, so the model is pinned and
  recorded in every report, retries are cached, and live AI is never required.
- **Costs:** live AI is never required for judging. If both providers fail, the roadmap's rule
  stands: drop the live-AI claim from the pitch and ship the mock.
- **Evidence:** docs/evidence/llm-signup-run-2.md and llm-signup-run-3.md.


## D-10 Bounded time configuration and exact outgoing receipt
- **Decision:** impose constructor ceilings of 1 day for the report window, 60 days for minimum and maximum funding durations, 30 days for the idle limit, and 7 days for each challenge window. All stored timestamp conversions and deadline additions are checked against the `uint64` range. Withdrawals must decrease Tributary's token balance and increase the selected recipient's token balance by exactly the credited amount.
- **Alternatives:** leave time parameters uncapped and rely on deployer care; verify only the contract's outgoing balance delta; or support fee-on-transfer behavior and account for the recipient's reduced receipt.
- **Why:** deployment parameters are part of the contract's safety boundary. Oversized durations can make opening impossible, while unchecked casts can silently truncate timestamps. A withdrawal that clears `owed` while the recipient receives less violates the pull-ledger promise.
- **Costs:** unusual deployment windows are rejected. Any tUSD8 upgrade that changes outgoing transfer receipt semantics will cause withdrawals to revert rather than silently short-pay users.
- **Evidence:** SAFE-11 boundary tests, ACC-8 recipient-fee test, and checked timestamp helpers. Real tUSD8 fork verification remains outstanding.
