# User stories

Each story lists the requirement IDs that prove it. Requirement IDs are defined in
[SPEC](SPEC.md) section 10 (TIER, ACC, SAFE, AUTH) and in [AUDITOR-SPEC](AUDITOR-SPEC.md) (AUD).
A story is accepted only when every listed ID has passing tests (traceability script).

| ID | Story | Acceptance (requirement IDs) | Notes |
|---|---|---|---|
| US-1 | As a backer I can see a campaign's final tier, risk flags, release schedule, bond and progress before I contribute. | TIER-2, TIER-3, AUD-3 | Risk card in the UI; reads on-chain tier and the signed report. |
| US-2 | As a backer I can contribute in one transaction (authorization) or with approve plus contribute, and I cannot contribute to a campaign I created. | ACC-6, AUTH-5, AUTH-7, SAFE-6, SAFE-10 | Minimum amount and deadline boundary enforced. |
| US-3 | As a backer I can exit at any time after funding closes and receive my exact pro-rata share of what is still locked, once. | ACC-2, ACC-4, SAFE-3, SAFE-5 | Same code path refunds a failed campaign in full. |
| US-4 | As a backer I can withdraw my payout even if another address (including the creator) is blocked by the token issuer. | AUTH-3, AUTH-6, ACC-7 | Pull ledger and `withdraw(to)`. |
| US-5 | As a backer I can check that the report I am shown matches the campaign text I am reading. | TIER-4, AUD-3 | Report viewer recomputes the content hash. |
| US-6 | As a creator I can open a campaign by posting a bond, and I see my baseline tier before the report arrives. | TIER-1, TIER-6, ACC-6, SAFE-8, SAFE-9 | Bond floor and goal bounds enforced. |
| US-7 | As a creator I can request and claim tranches on the tier's schedule, never earlier and never more than my entitlement. | SAFE-3, SAFE-6, AUTH-2, TIER-5 | First release never above 40%. |
| US-8 | As a creator I can reclaim my bond after completion or a failed funding round, but never if it was distributed to backers. | SAFE-4, AUTH-2 | |
| US-9 | As the auditor service I can sign one bounded report per campaign, or stay silent, and the campaign still opens safely. | TIER-2, TIER-3, AUD-5, AUD-7, AUTH-1, SAFE-7 | The service can only raise risk. |
| US-10 | As an observer I can call finalize and markAbandoned and the contract only lets me when the rules allow it. | SAFE-1, SAFE-6 | Permissionless but guarded. |
| US-11 | As the governor I can replace the auditor key after a timelock, and I can never touch funds. | AUTH-4, TIER-2 | Cut first if time slips (C7). |
