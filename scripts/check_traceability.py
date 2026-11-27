#!/usr/bin/env python3
"""Traceability gate for Tributary.

Always checked (errors):
  - every ID is defined exactly once (first table column in docs/**/*.md)
  - every ID mentioned in docs (outside docs/evidence) is defined
  - every THR row plans at least one requirement ID, every US row lists at least one
  - every requirement ID (TIER, ACC, SAFE, AUTH, AUD) is planned in the threat matrix or INVARIANTS.md
  - every ID embedded in a test name is a defined ID
Coverage of planned IDs by tests:
  - progress mode (default): printed as covered/pending, not an error
  - strict mode: an error. Strict applies when docs/CONTRACT-FREEZE exists or --strict is passed.
Test names embed IDs as tokens, e.g. test_TIER2_reportBelowBaselineIgnored (TIER-2).
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs"
PREFIXES = "US|ACC|SAFE|AUTH|TIER|AUD|THR"
REQ_PREFIXES = {"ACC", "SAFE", "AUTH", "TIER", "AUD"}
ID_RE = re.compile(rf"\b(?:{PREFIXES})-\d+\b")
DEF_RE = re.compile(rf"^\|\s*((?:{PREFIXES})-\d+)\s*\|(.*)$", re.M)
TEST_TOKEN_RE = re.compile(rf"(?<![A-Za-z0-9])({PREFIXES})(\d+)(?![0-9])")

strict = "--strict" in sys.argv or (DOCS / "CONTRACT-FREEZE").exists()
errors = []


def prefix(i):
    return i.split("-")[0]


def doc_files():
    return sorted(p for p in DOCS.rglob("*.md") if "evidence" not in p.relative_to(DOCS).parts)


defined, rows = {}, {}
for md in doc_files():
    for m in DEF_RE.finditer(md.read_text()):
        i = m.group(1)
        if i in defined:
            errors.append(f"duplicate definition of {i} in {md.name} and {defined[i]}")
        defined[i] = md.name
        rows[i] = [c.strip() for c in m.group(2).split("|")]

for md in doc_files():
    for i in sorted(set(ID_RE.findall(md.read_text()))):
        if i not in defined:
            errors.append(f"{md.name} mentions undefined ID {i}")

planned = set()
for i, cols in rows.items():
    if prefix(i) == "THR":
        ids = ID_RE.findall(cols[2]) if len(cols) > 2 else []
        if not ids:
            errors.append(f"{i} plans no requirement IDs")
        planned.update(ids)
    if prefix(i) == "US":
        ids = ID_RE.findall(cols[1]) if len(cols) > 1 else []
        if not ids:
            errors.append(f"{i} lists no acceptance IDs")

inv = DOCS / "INVARIANTS.md"
invariant_ids = set(ID_RE.findall(inv.read_text())) if inv.exists() else set()
for i in sorted(defined):
    if prefix(i) in REQ_PREFIXES and i not in planned and i not in invariant_ids:
        errors.append(f"{i} is defined but not planned in the threat matrix or INVARIANTS.md")

test_files = list((ROOT / "test").rglob("*.t.sol")) + list((ROOT / "services").rglob("test_*.py"))
seen = set()
for f in test_files:
    for name in re.findall(r"function\s+(\w+)|def\s+(test\w+)", f.read_text()):
        fn = name[0] or name[1]
        for p, n in TEST_TOKEN_RE.findall(fn):
            tid = f"{p}-{n}"
            seen.add(tid)
            if tid not in defined:
                errors.append(f"{f.name}: test {fn} names unknown ID {tid}")

pending = sorted(i for i in planned if i not in seen)
if strict:
    for i in pending:
        errors.append(f"{i} is planned in the threat matrix but no test names it (strict mode)")

if errors:
    print("TRACEABILITY FAILED")
    for e in errors:
        print(" -", e)
    sys.exit(1)

covered = len(planned) - len(pending)
mode = "strict" if strict else "progress"
print(f"traceability ok [{mode}]: {len(defined)} IDs defined, {covered} of {len(planned)} planned IDs have a test")
if pending and not strict:
    print("  pending (no test names them yet): " + ", ".join(pending))
