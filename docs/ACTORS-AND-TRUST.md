# Actors, trust assumptions and maximum loss

Status: draft for owner review. "Maximum loss" is the worst outcome for that actor if the other
parties behave as badly as the rules allow. Amounts assume the SPEC v0 proposals.

## Summary

| Actor | What they can do | What they must trust | Maximum loss |
|---|---|---|---|
| Backer | contribute, exit, withdraw | tUSD8 issuer, the Tributary code, the tier rules | Everything they contributed, if they never exit and a bad creator claims every tranche over time. Per release: at most 40% (Low), 25% (Medium) or 20% (High) of their contribution, each only after a challenge window in which they can exit. A backer who checks once per window loses at most what was already released. |
| Creator | create, request, claim, reclaim | tUSD8 issuer, backers not all exiting | The bond, if abandoned. A late or blocked tranche is delayed, not lost. |
| Auditor key | sign one report per campaign | nothing about funds | Cannot lose or move funds. If compromised it can only escalate tiers (griefing: slower releases) or go silent (campaigns open as High). |
| Governor (C7) | rotate the auditor after a timelock | no one | Cannot touch funds. A malicious auditor it installs can still only escalate. |
| Observer | call finalize, markAbandoned, submitReport, openWithoutReport | nothing | None. Every permissionless call is guarded. |
| tUSD8 issuer / proxy admin | pause, blacklist, upgrade tUSD8 | n/a | Can freeze or take 100% of the tUSD8 the Tributary contract holds. Not preventable by Tributary. |
| LLM provider | return text | n/a | Sees only fictional campaign data. Bad output is rejected by schema validation or ignored by the max rule. |
| Aevum operator | order and include transactions | n/a | Testnet only; censorship or downtime delays everything. |
| Frontend host | serve the app | n/a | A malicious frontend could mislead users; the contract and the report-hash check stay authoritative. |

## The tUSD8 issuer is the largest single trust assumption
Our spike showed tUSD8 is a proxy whose implementation and admin are readable on-chain, and the
admin `0x6032E6e660d5C05846B7F305F8A186fA59C6fb88` has no contract code, so it is controlled by a
single key (CHAIN-FACTS, C03 plus follow-up). The token also has pause and blacklist switches.
Whoever holds that key can change what every tUSD8 balance means. Tributary uses a pull
ledger and strict receipt checks to avoid making things worse, but it cannot defend against the
issuer. We state this in the README instead of hiding it. We do not know who holds the key.

## Why the auditor is safe even when compromised
- The contract recomputes the baseline and takes the maximum, so a signature can never lower risk.
- A report is bound to one campaign, one content hash and one policy version, and used once.
- The auditor has no function that moves tokens, and the property scripts in CI check there is
  no path from the auditor or governor role to a token transfer.

## Known limitations we do not claim to solve
1. **Self-funding and fake history.** A creator can fund their own campaigns from other addresses.
   Bond, growth limit, and minimum raised/backers for history credit add friction only.
2. **Patient rugs.** A creator who behaves until the last tranche can still collect it unless backers exit.
3. **Truth of claims.** Nothing verifies that a project is real; the AI sees text, not reality.
4. **Passive backers.** Exit rights only help backers who use them.
5. **Issuer and chain risk** as above.
6. **Single contract.** A bug would affect all campaigns.
