#!/usr/bin/env python3
"""Mutation check: apply one deliberate bug at a time to src/Tributary.sol and require the tests to fail.
Always restores the original file. Needs forge on PATH. Exit code 1 if any mutation is missed."""
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SRC = ROOT / "src" / "Tributary.sol"

# (name, exact original text, mutated text). Single-line anchors so formatting changes do not break them.
MUTATIONS = [
    ("C1 reentrancy lock removed", "if (_locked != 1) revert Reentrancy();", ""),
    ("C1 bond floor uses <= instead of <", "if (bond * BPS < goal * MIN_BOND_BPS)", "if (bond * BPS <= goal * MIN_BOND_BPS)"),
    ("C1 balance-delta check removed", "if (balanceAfter < balanceBefore || balanceAfter - balanceBefore != amount) {", "if (false) {"),
    ("C1 growth limit >= instead of >", "goal > GROWTH_LIMIT_FACTOR * largest", "goal >= GROWTH_LIMIT_FACTOR * largest"),
    ("C1 abandoned threshold off by one", "if (abandoned >= 1) return Tier.High;", "if (abandoned > 1) return Tier.High;"),
    ("C1 two completed needs three", "if (completed >= 2) t = Tier.Low;", "if (completed > 2) t = Tier.Low;"),
    ("C1 report window floor off by one", "if (p.reportWindow < FLOOR_WINDOW)", "if (p.reportWindow <= FLOOR_WINDOW)"),
    ("C1 bond improvement threshold 20.01%", "BOND_IMPROVE_BPS = 2000;", "BOND_IMPROVE_BPS = 2001;"),
    ("C1 low first release above the 40% cap", "s[0] = 4000;", "s[0] = 4100;"),
    ("C1 report deadline ignores the window", "uint64 deadline = uint64(block.timestamp) + reportWindow;", "uint64 deadline = uint64(block.timestamp);"),
    ("C1 false return accepted", "if (!ok || (ret.length != 0 && (ret.length != 32 || !abi.decode(ret, (bool))))) {", "if (!ok) {"),
    ("C1 bond may exceed goal", "if (bond > goal) revert BondAboveGoal();", ""),
]


def tests_pass():
    r = subprocess.run(["forge", "test"], cwd=ROOT, capture_output=True, text=True)
    out = r.stdout + r.stderr
    if "Compiler run failed" in out:
        return None
    return r.returncode == 0


original = SRC.read_text()
missed = []
try:
    base = tests_pass()
    if base is not True:
        print("Baseline tests do not pass; fix that before a mutation check.")
        sys.exit(2)
    for name, old, new in MUTATIONS:
        if old not in original:
            print(f"ANCHOR MISSING  {name}: update scripts/mutation_check.py")
            missed.append(name)
            continue
        SRC.write_text(original.replace(old, new, 1))
        res = tests_pass()
        if res is None:
            print(f"COMPILE ERROR   {name}")
            missed.append(name)
        elif res:
            print(f"MISSED          {name}")
            missed.append(name)
        else:
            print(f"caught          {name}")
finally:
    SRC.write_text(original)

print(f"\n{len(MUTATIONS) - len(missed)} of {len(MUTATIONS)} mutations caught")
sys.exit(1 if missed else 0)
