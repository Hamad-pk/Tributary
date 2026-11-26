#!/usr/bin/env python3
"""Traceability gate for Tributary.

Spec phase (no tests yet):
  - every ID defined exactly once (first table column in docs/*.md)
  - every ID mentioned anywhere in docs/ is defined
  - every THR row plans at least one requirement ID, every US row lists at least one
  - every requirement ID (TIER, ACC, SAFE, AUTH, AUD) is planned in the threat matrix or INVARIANTS.md
Test phase (any test/**/*.t.sol or services/**/test_*.py exists):
  - every ID planned in the threat matrix has at least one test
  - every ID embedded in a test name is a defined ID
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

errors = []


def prefix(i):
    return i.split("-")[0]


defined = {}
rows = {}
for md in sorted(DOCS.glob("*.md")):
    for m in DEF_RE.finditer(md.read_text()):
        i = m.group(1)
        if i in defined:
            errors.append(f"duplicate definition of {i} in {md.name} and {defined[i]}")
        defined[i] = md.name
        rows[i] = [c.strip() for c in m.group(2).split("|")]

for md in sorted(DOCS.glob("*.md")):
    for i in sorted(set(ID_RE.findall(md.read_text()))):
        if i not in defined:
            errors.append(f"{md.name} mentions undefined ID {i}")

planned = set()
for i, cols in rows.items():
    if prefix(i) == "THR":
        # columns after the ID: threat, defence, planned tests, level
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
if test_files:
    seen = set()
    for f in test_files:
        for name in re.findall(r"function\s+(\w+)|def\s+(test\w+)", f.read_text()):
            fn = name[0] or name[1]
            for p, n in TEST_TOKEN_RE.findall(fn):
                tid = f"{p}-{n}"
                seen.add(tid)
                if tid not in defined:
                    errors.append(f"{f.name}: test {fn} names unknown ID {tid}")
    for i in sorted(planned):
        if i not in seen:
            errors.append(f"{i} is planned in the threat matrix but no test names it")
    mode = f"test phase ({len(test_files)} test files)"
else:
    mode = "spec phase (no tests yet)"

if errors:
    print(f"TRACEABILITY FAILED [{mode}]")
    for e in errors:
        print(" -", e)
    sys.exit(1)
reqs = sum(1 for i in defined if prefix(i) in REQ_PREFIXES)
print(f"traceability ok [{mode}]: {len(defined)} IDs defined ({reqs} requirements), "
      f"{len(planned)} planned in the threat matrix")
