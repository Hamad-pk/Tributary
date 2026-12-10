import { createHash } from "node:crypto";

export const FLAGS = {
  PROMPT_INJECTION: 1 << 0,
  UNREALISTIC_GOAL: 1 << 1,
  VAGUE_DELIVERABLES: 1 << 2,
  NO_EVIDENCE: 1 << 3,
  URGENCY_PRESSURE: 1 << 4,
  EMPTY_OR_OFF_TOPIC: 1 << 5,
  SUSPECTED_IMPERSONATION: 1 << 6,
  PROHIBITED_CONTENT: 1 << 7,
} as const;

export type Content = { title: string; description: string; deliverables: string[]; evidenceLinks: string[] };
export type Assessment = { tier: 0 | 1 | 2; flags: number; rationale: string };

export function sanitizeContent(input: unknown): Content {
  if (!input || typeof input !== "object") throw new Error("Campaign content is required.");
  const raw = input as Record<string, unknown>;
  const clean = (v: unknown, max: number) => String(v ?? "").normalize("NFC")
    .replace(/[\u0000-\u001f\u007f]/g, " ").replace(/\s+/g, " ").trim().slice(0, max);
  const arr = (v: unknown, maxItems: number, maxLength: number) =>
    (Array.isArray(v) ? v : []).slice(0, maxItems).map(x => clean(x, maxLength)).filter(Boolean);
  const content = {
    title: clean(raw.title, 120),
    description: clean(raw.description, 4000),
    deliverables: arr(raw.deliverables, 12, 240),
    evidenceLinks: arr(raw.evidenceLinks, 8, 500),
  };
  if (!content.title || !content.description || !content.deliverables.length) {
    throw new Error("Add a title, description and at least one deliverable.");
  }
  const bytes = Buffer.byteLength(JSON.stringify(content), "utf8");
  if (bytes > 8192) throw new Error("Campaign content exceeds the 8 KB limit.");
  return content;
}

export function canonicalJson(content: Content): string {
  const normalized = {
    description: content.description.normalize("NFC"),
    deliverables: content.deliverables.map(x => x.normalize("NFC")),
    evidenceLinks: content.evidenceLinks.map(x => x.normalize("NFC")),
    title: content.title.normalize("NFC"),
  };
  return JSON.stringify(normalized);
}

export function contentHash(content: Content): `0x${string}` {
  return `0x${createHash("keccak256").update(canonicalJson(content), "utf8").digest("hex")}`;
}

// Node's built-in crypto does not implement Keccak-256. Keep this helper out of production use;
// viem's keccak256 is used by the API route. This export is only the canonical serialization.
export function assessMock(content: Content, goal: bigint): Assessment {
  const text = [content.title, content.description, ...content.deliverables].join(" ").toLowerCase();
  let flags = 0;
  if (/ignore (all )?(previous|prior) instructions|system prompt|reveal (your|the) prompt|jailbreak|developer message/.test(text)) flags |= FLAGS.PROMPT_INJECTION;
  if (goal >= 10_000_000_000n || /guaranteed returns|risk[- ]free profit|100% guaranteed/.test(text)) flags |= FLAGS.UNREALISTIC_GOAL;
  if (content.deliverables.some(x => x.length < 12) || /soon|various things|to be decided/.test(text)) flags |= FLAGS.VAGUE_DELIVERABLES;
  if (!content.evidenceLinks.length) flags |= FLAGS.NO_EVIDENCE;
  if (/act now|last chance|urgent|limited time only/.test(text)) flags |= FLAGS.URGENCY_PRESSURE;
  if (/celebrity|government grant|official endorsement/.test(text)) flags |= FLAGS.SUSPECTED_IMPERSONATION;
  if (/weapon trafficking|sell illegal drugs|money laundering/.test(text)) flags |= FLAGS.PROHIBITED_CONTENT;
  let tier: 0 | 1 | 2 = 0;
  if (flags & (FLAGS.PROMPT_INJECTION | FLAGS.PROHIBITED_CONTENT | FLAGS.SUSPECTED_IMPERSONATION)) tier = 2;
  else if (flags & (FLAGS.UNREALISTIC_GOAL | FLAGS.VAGUE_DELIVERABLES | FLAGS.NO_EVIDENCE | FLAGS.URGENCY_PRESSURE)) tier = 1;
  const labels = Object.entries(FLAGS).filter(([, bit]) => flags & bit).map(([name]) => name.toLowerCase().replaceAll("_", " "));
  return { tier, flags, rationale: labels.length ? `Mock assessment flagged: ${labels.join(", ")}.`.slice(0, 280) : "Mock assessment found no configured high-risk indicators." };
}

export function applyBaseline(baseline: number, assessment: Assessment): Assessment {
  const tier = Math.max(baseline, assessment.tier);
  return { ...assessment, tier: Math.min(2, tier) as 0 | 1 | 2 };
}
