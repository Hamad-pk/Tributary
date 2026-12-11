import { describe, expect, it } from "vitest";
import { assertAuditorSignerMatches, assertCampaignReportable } from "./security.js";

const deployedAuditor = "0xE1d402E447557C7ac19a59d892a9506eF3471fca" as const;

describe("auditor signing guards", () => {
  it("accepts the configured immutable auditor address case-insensitively", () => {
    expect(() => assertAuditorSignerMatches(deployedAuditor, deployedAuditor.toLowerCase() as typeof deployedAuditor)).not.toThrow();
  });

  it("refuses to sign when the configured key belongs to another address", () => {
    expect(() => assertAuditorSignerMatches("0x0000000000000000000000000000000000000001", deployedAuditor))
      .toThrow(/does not match the contract's immutable auditor/);
  });

  it("only permits reports while a campaign is PendingReport", () => {
    expect(() => assertCampaignReportable(1, 1_800_000_100n, 1_800_000_000n)).not.toThrow();
    expect(() => assertCampaignReportable(2, 1_800_000_100n, 1_800_000_000n)).toThrow(/no longer awaiting/);
  });

  it("allows the exact report deadline and rejects the next second", () => {
    expect(() => assertCampaignReportable(1, 1_800_000_000n, 1_800_000_000n)).not.toThrow();
    expect(() => assertCampaignReportable(1, 1_800_000_000n, 1_800_000_001n)).toThrow(/window has closed/);
  });
});
