# Auditor specification (FROZEN v1)

Status: **frozen** before the auditor service is built. Changing the schema, typed data or flag
bits requires a new `policyVersion`, a written decision and an update of the contract.

## 1. What the auditor is
A service that reads a campaign's on-chain facts plus the creator's text, produces a risk
assessment, applies the max rule against the contract's baseline itself, and signs an EIP-712
report. It has no way to move tokens (AUTH-3) and can only raise risk (TIER-2).

## 2. Content hash (stored on-chain at creation)
`contentHash = keccak256(utf8(canonicalJson(content)))` where `content` has exactly the keys
`title`, `description`, `deliverables` (array of strings) and `evidenceLinks` (array of strings).
Canonical JSON: keys sorted, no whitespace, Unicode normalised to NFC, UTF-8. The report viewer
recomputes this from the text on screen (US-5, AUD-3).

## 3. EIP-712 typed data
Domain: `name = "Tributary"`, `version = "1"`, `chainId = 44005`, `verifyingContract = <Tributary address>`.

```
Report(uint256 campaignId,bytes32 contentHash,uint8 tier,uint256 flags,uint256 policyVersion,uint64 issuedAt,uint64 expiry)
```
- `tier`: 0 Low, 1 Medium, 2 High.
- `flags`: bitmap, informational only, never read by contract logic. Bits:
  0 PROMPT_INJECTION, 1 UNREALISTIC_GOAL, 2 VAGUE_DELIVERABLES, 3 NO_EVIDENCE,
  4 URGENCY_PRESSURE, 5 EMPTY_OR_OFF_TOPIC, 6 SUSPECTED_IMPERSONATION, 7 PROHIBITED_CONTENT.
- `expiry` at most `issuedAt + 24 hours` (P-12).
- A golden vector produced by an independent implementation is in `docs/vectors/report-v1.json`. The contract tests and the auditor service tests must both reproduce its digest and verify its signature (AUD-3).

## 4. Pipeline
1. Read campaign facts from chain; compute the baseline with the mirrored policy (must equal the contract's view).
2. Canonicalize and hash the inputs; build the cache key
   `hash(contentHash, facts, model, promptVersion, policyVersion)`.
3. Mock mode: deterministic rules produce tier and flags. Live mode: adapter calls the model with the
   creator's text inside clear delimiters, told to treat it as data.
4. Validate the model output against the strict schema: tier in the enum, flags from the fixed enum,
   rationale a string of at most 280 characters. Anything else is a failure.
5. `tier = max(baseline, modelTier)`. Injection attempts add the flag and never lower the tier.
6. Sign the typed data. Store the report JSON (inputs hash, tier, flags, rationale, provider, model,
   mode, promptVersion, signature).
7. Return the stored report on any retry of the same cache key.

## 5. Modes and providers
- **Mock (default):** deterministic, needs no keys, reproduces every demo scene.
- **Live:** provider adapters behind one interface: Google's native `generateContent` API and
  OpenRouter's OpenAI-compatible chat API (both exercised in the spike). Provider order is
  configuration: Google AI Studio, then OpenRouter, then nothing. Default pinned model:
  `gemini-3.5-flash-lite`. The adapter reads only the text parts of the first candidate and
  ignores opaque fields such as `thoughtSignature`. Every report records provider, exact model and mode.
- **Pre-generated:** reports for the seeded campaigns are generated ahead of time, signed and
  committed, so judging never depends on a live API.
- Evidence behind these rules (CHAIN-FACTS): a Google model that appeared in the model list returned
  "no longer available to new users" on use, and an OpenRouter free model returned a rate-limit in two of
  three runs. Models can disappear or throttle without notice.

## 6. Failure modes
| Failure | Behaviour |
|---|---|
| Timeout, 404 (model withdrawn), 429, provider down | next provider; if none, no signature |
| Output fails the schema | no signature |
| Daily live-call budget exhausted | no signature; mock still available for demos |
| Signing key unavailable | no signature |
| No signature within the report window | contract opens the campaign as High (TIER-3) |

## 7. Safety limits
Per-address rate limit, input size cap (8 KB), control characters stripped, no URL fetching,
no names or locations sent to the model, and a daily live budget set below the provider's free quota (default 20 calls until the real quota is confirmed).
The signing key and the model key live only in environment variables; the README names a KMS as the
production path and the model key is revoked after the hackathon. Only fictional data is sent live.

## 8. Requirements

| ID | Requirement |
|---|---|
| AUD-1 | Creator text is treated as hostile: delimited, size-capped, control characters stripped, never executed, no URL fetched |
| AUD-2 | Model output is validated against the strict schema; invalid output yields no signature |
| AUD-3 | A report is bound to campaignId, contentHash and policyVersion, and the content hash is recomputable by anyone from the shown text |
| AUD-4 | Injection attempts are flagged and never lower the tier |
| AUD-5 | The service applies the max rule against the mirrored baseline and never signs below it |
| AUD-6 | Retries are idempotent: the same cache key returns the same stored signed report |
| AUD-7 | Any failure produces no signature, so the contract's open-as-High path applies |
| AUD-8 | Signing and provider keys come only from the environment; none appear in the repo, logs or reports |
| AUD-9 | Mock mode is deterministic, is the default, and works with no API key |
| AUD-10 | Per-address rate limits, an input size cap and a daily live budget below the provider quota are enforced |
| AUD-11 | The red-team suite of at least 20 adversarial inputs passes in CI: schema-valid output, never below baseline, injections flagged |
