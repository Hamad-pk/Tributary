import type { Address } from "viem";

export function assertAuditorSignerMatches(configuredSigner: Address, onchainAuditor: Address): void {
  if (configuredSigner.toLowerCase() !== onchainAuditor.toLowerCase()) {
    throw new Error("Configured AUDITOR_SIGNING_KEY does not match the contract's immutable auditor() address.");
  }
}

export function assertCampaignReportable(state: number, reportDeadline: bigint, chainTimestamp: bigint): void {
  // State.PendingReport is enum value 1 in Tributary.sol.
  if (state !== 1) throw new Error("Campaign is no longer awaiting an auditor report.");
  // The contract permits submitReport at the exact deadline and rejects only after it.
  if (chainTimestamp > reportDeadline) {
    throw new Error("The campaign report window has closed. Use the on-chain High-risk fallback instead.");
  }
}
