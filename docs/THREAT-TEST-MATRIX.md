# Threat-test matrix (v0)

Every threat names its defence and the requirement IDs whose tests will prove it. Test names embed
the IDs (for example `test_TIER2_reportBelowBaselineIgnored`). The traceability script fails CI if a
threat has no planned ID, an ID has no test once tests exist, or a test names an unknown ID.
Rows marked **limitation** are risks we reduce but do not remove; the README states them.

| ID | Threat | Defence | Planned tests (IDs) | Level |
|---|---|---|---|---|
| THR-1 | Auditor key stolen or malicious: signs hostile reports | max rule; report bound and used once; no fund function | TIER-2, AUTH-1, SAFE-2, SAFE-7 | unit, adversarial |
| THR-2 | Report replayed on another campaign, after expiry, or with another content hash or policy version | typed data binds all four; expiry check; one report per campaign | TIER-4, SAFE-7 | unit |
| THR-3 | Auditor offline or slow | open-as-High after the report window | TIER-3, AUD-7 | unit, service |
| THR-4 | Prompt injection in creator text | hostile-input handling; injection flagged; max rule | AUD-1, AUD-4, AUD-11 | service |
| THR-5 | Model returns invalid or garbage output | strict schema; max rule applied by the service | AUD-2, AUD-5, AUD-7 | service |
| THR-6 | Model withdrawn, throttled or non-reproducible | provider chain, pinned model, idempotent cache, mock default, pre-generated reports | AUD-6, AUD-9 | service |
| THR-7 | Secrets leak (signing or provider key) | environment only, secret scan, redacted logs | AUD-8 | service, CI |
| THR-8 | Abuse or cost exhaustion of the auditor endpoint | rate limits, size cap, daily budget | AUD-10 | service |
| THR-9 | UI shows text that differs from what was audited | content hash recomputed by the report viewer | AUD-3 | service, UI |
| THR-10 | Reentrancy through a contract receiver or a changed token, including the EIP-3009 callback | reentrancy lock on state-changing paths; owed zeroed before withdrawal | ACC-7, AUTH-6, test_THR10_reentrantEIP3009ContributionIsBlocked | adversarial |
| THR-11 | One blocked or paused address blocks others | pull ledger and `withdraw(to)` | AUTH-3, ACC-1 | adversarial |
| THR-12 | **limitation** tUSD8 issuer freezes or upgrades the token | cannot be prevented; accounting stays consistent; documented | ACC-6, ACC-1 | fork, adversarial |
| THR-13 | Fee-on-transfer or changed token behaviour on incoming or outgoing transfers | strict contract debit and exact sender/recipient balance deltas revert on mismatch | ACC-6, ACC-8 | adversarial |
| THR-14 | Direct token donation distorts accounting | donations are never credited | ACC-5, ACC-1 | fuzz, invariant |
| THR-15 | Signed authorization redirected or front-run | nonce bound to campaign; only payee path | AUTH-7 | adversarial |
| THR-16 | **limitation** Creator self-funds or farms history | creator blocked from own campaign; history thresholds add friction only | AUTH-5, TIER-6 | unit |
| THR-17 | Creator claims early or more than entitled | request, window, claim order; amount formula | SAFE-3, SAFE-6, AUTH-2 | unit, fuzz |
| THR-18 | Rounding or exit-versus-claim ordering extracts value | floors; last-exiter and last-tranche dust rules | ACC-2, ACC-3, SAFE-3 | fuzz, invariant |
| THR-19 | Double exit | one exit per backer | ACC-4 | unit, invariant |
| THR-20 | Bond both returned and distributed | single settled flag | SAFE-4 | unit, invariant |
| THR-21 | Boundary off-by-one at deadline, finalize or window | exact boundary rules | SAFE-6 | unit |
| THR-22 | Illegal transition or premature abandonment | guards on every transition | SAFE-1, SAFE-6 | unit, invariant |
| THR-23 | Governor installs a hostile auditor | timelock; auditor can only escalate | AUTH-4, TIER-2 | unit |
| THR-24 | Demo windows set to zero or too small | constructor floors | SAFE-8 | unit |
| THR-25 | Baseline gamed with fake history or a bond | deterministic rules; growth limit; thresholds | TIER-1, TIER-6 | unit, fuzz |
| THR-26 | A role blocks a backer's exit | no function can block `exit` | SAFE-5 | invariant |
| THR-27 | Schedule with a first release above the cap | schedules are compile-time constants; a test asserts every schedule | TIER-5, SAFE-3 | unit |
| THR-28 | Campaign opened with out-of-range parameters or an undersized bond | creation bounds and bond floor with no rounding in the creator's favour | SAFE-9 | unit, fuzz |
| THR-29 | Contribution accepted outside the funding window, below the minimum, above the goal, or from the creator | one shared check for both contribution paths | SAFE-10, SAFE-6, AUTH-5 | unit, invariant |
| THR-30 | Creator collects early tranches and goes silent | idle clock, permissionless abandonment, the bond goes to the backers still in, exits always open | SAFE-6, SAFE-5, SAFE-4 | unit, invariant |
| THR-31 | Excessive time parameters or a timestamp/deadline that cannot fit in uint64 | constructor ceilings and checked timestamp conversion/addition | SAFE-11 | unit, adversarial |
