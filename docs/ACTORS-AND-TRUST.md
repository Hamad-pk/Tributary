# Actors, trust assumptions and maximum loss

"Maximum loss" is the worst outcome for an actor if the other parties behave as badly as the rules allow. Amounts and examples refer to the parameters in [SPEC](SPEC.md).

## Summary

| Actor | What they can do | What they must trust | Maximum loss |
|---|---|---|---|
| Backer | contribute, exit, withdraw | tUSD8 issuer, the Tributary code, the tier rules | Everything they contributed if they never exit and a creator claims every tranche over time. Each release is capped by the tier schedule and follows a challenge window in which the backer can exit. |
| Creator | create, request, claim, reclaim | tUSD8 issuer, backers not all exiting | The bond if the campaign is abandoned. A late or blocked tranche is delayed, not lost. |
| Auditor key | sign one report per campaign | the report policy and signing-key security | Cannot move funds. A compromised key can only escalate tiers, delaying releases, or remain unavailable so campaigns open at High risk. |
| Observer | call finalize, markAbandoned, submitReport, openWithoutReport | the contract's permissionless-call guards | No direct loss from calling these functions. |
| tUSD8 issuer / proxy admin | pause, blacklist, upgrade tUSD8 | n/a | Can freeze or take the tUSD8 held by the Tributary contract. This risk cannot be prevented by Tributary. |
| LLM provider | process campaign text and return an assessment | provider availability and handling of submitted data | Receives the campaign text sent for assessment. Invalid output is rejected; the contract's max rule prevents a report from lowering the baseline tier. |
| Aevum operator | order and include transactions | n/a | Testnet censorship or downtime can delay transactions. |
| Frontend host | serve the app | n/a | A malicious frontend could mislead users; the contract and report-hash check remain authoritative. |

## The tUSD8 issuer is a major trust assumption

The chain investigation found that tUSD8 is an upgradeable proxy and that its implementation and admin are readable on-chain. The admin address has no contract code and appears to be a key-controlled account. The token also exposes pause and blacklist functionality. Whoever controls the proxy admin may be able to change token behavior or freeze balances. Tributary uses a pull ledger and strict receipt checks, but it cannot defend against the issuer's administrative powers. See [CHAIN-FACTS](CHAIN-FACTS.md).

## Why the auditor is bounded

- The contract recomputes the baseline and takes the maximum of the baseline and report tier, so a signature cannot lower risk.
- A report is bound to one campaign, one content hash and one policy version, and is accepted at most once.
- The auditor has no function that moves tokens. The contract's token-transfer paths are separate from report verification.

## Known limitations

1. **Self-funding and fake history.** A creator can fund their own campaigns from other addresses. Bond, growth limit, and minimum raised/backers for history credit add friction only.
2. **Patient rugs.** A creator who behaves until the last tranche can still collect it unless backers exit.
3. **Truth of claims.** Nothing verifies that a project is real; an automated assessment evaluates submitted text, not the underlying real-world facts.
4. **Passive backers.** Exit rights only help backers who use them.
5. **Issuer and chain risk** as described above.
6. **Single contract.** A bug would affect all campaigns deployed to that instance.
7. **Key separation.** In the current test deployment, the auditor and creator/deployer addresses are the same. The hosted auditor key therefore also has creator permissions. Do not use this deployment for meaningful funds.
