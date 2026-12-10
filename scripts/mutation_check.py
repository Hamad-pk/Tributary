#!/usr/bin/env python3
"""Mutation check: apply one deliberate bug at a time to src/Tributary.sol and require the tests to fail.

Stage 1 runs the fast unit and fuzz tests; only if they all pass does stage 2 run the (slow) invariant suite.
The original file is also saved to .mutation_backup/ so that a killed run cannot leave a broken contract behind:
the next start restores it first. Needs forge on PATH. Exit code 1 if any mutation is missed.

  python3 scripts/mutation_check.py                 all mutations
  python3 scripts/mutation_check.py --only C5       names starting with C5
  python3 scripts/mutation_check.py --slice 0:7     a range of the (filtered) list, to run in pieces
  python3 scripts/mutation_check.py --no-baseline   skip the up-front full test run (use when you just ran it)
"""
import os
import pathlib
import signal
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SRC = ROOT / "src" / "Tributary.sol"

# (name, exact original text, mutated text). Single-line anchors so formatting changes do not break them.
MUTATIONS = [
    ("C1 reentrancy lock removed", "if (_locked != 1) revert Reentrancy();", ""),
    ("C1 bond floor uses <= instead of <", "if (bond * BPS < goal * MIN_BOND_BPS)", "if (bond * BPS <= goal * MIN_BOND_BPS)"),
    ("C1 balance-delta check removed", "bool exact = balanceAfter >= balanceBefore && balanceAfter - balanceBefore == amount;", "bool exact = true;"),
    ("C1 growth limit >= instead of >", "goal > GROWTH_LIMIT_FACTOR * largest", "goal >= GROWTH_LIMIT_FACTOR * largest"),
    ("C1 abandoned threshold off by one", "if (abandoned >= 1) return Tier.High;", "if (abandoned > 1) return Tier.High;"),
    ("C1 two completed needs three", "if (completed >= 2) t = Tier.Low;", "if (completed > 2) t = Tier.Low;"),
    ("C1 report window floor off by one", "if (p.reportWindow < FLOOR_WINDOW)", "if (p.reportWindow <= FLOOR_WINDOW)"),
    ("C1 bond improvement threshold 20.01%", "BOND_IMPROVE_BPS = 2000;", "BOND_IMPROVE_BPS = 2001;"),
    ("C1 low first release above the 40% cap", "s[0] = 4000;", "s[0] = 4100;"),
    ("C1 report deadline ignores the window", "uint64 deadline = uint64(block.timestamp) + reportWindow;", "uint64 deadline = uint64(block.timestamp);"),
    ("C1 false return accepted", "if (!ok || badReturn) revert TokenTransferFailed();", "if (!ok) revert TokenTransferFailed();"),
    ("C1 bond may exceed goal", "if (bond > goal) revert BondAboveGoal();", ""),
    # ---- C2
    ("C2 report may lower the tier", "Tier finalTier = reportTier > c.baselineTier ? reportTier : c.baselineTier;", "Tier finalTier = reportTier;"),
    ("C2 signer check removed", "if (_recover(reportDigest(report), signature) != auditor) revert InvalidSigner();", ""),
    ("C2 content hash check removed", "if (report.contentHash != c.contentHash) revert ReportContentMismatch();", ""),
    ("C2 campaign id check removed", "if (report.campaignId != id) revert ReportCampaignMismatch();", ""),
    ("C2 expiry check removed", "if (block.timestamp > report.expiry) revert ReportExpired();", ""),
    ("C2 report window boundary off by one", "if (block.timestamp > c.reportDeadline) revert ReportWindowClosed();", "if (block.timestamp >= c.reportDeadline) revert ReportWindowClosed();"),
    ("C2 fallback boundary off by one", "if (block.timestamp <= c.reportDeadline) revert ReportWindowOpen();", "if (block.timestamp < c.reportDeadline) revert ReportWindowOpen();"),
    ("C2 second report allowed", "if (c.state != State.PendingReport) revert WrongState();", ""),
    ("C2 malleable high-s accepted", "if (uint256(s) > HALF_ORDER || (v != 27 && v != 28)) revert BadSignature();", "if (v != 27 && v != 28) revert BadSignature();"),
    ("C2 fallback opens at baseline instead of High", "_open(id, c, Tier.High, 0);", "_open(id, c, c.baselineTier, 0);"),
    ("C2 policy version check removed", "if (report.policyVersion != POLICY_VERSION) revert ReportPolicyMismatch();", ""),
    ("C2 zero-address signer accepted", "if (signer == address(0)) revert BadSignature();", ""),
    ("C2 typehash drops the flags field", "uint8 tier,uint256 flags,uint256 policyVersion", "uint8 tier,uint256 policyVersion"),
    ("C2 funding deadline ignores the duration", "c.deadline = uint64(block.timestamp) + c.duration;", "c.deadline = uint64(block.timestamp);"),
    ("C2 validity cap removed", "if (report.expiry - report.issuedAt > MAX_REPORT_VALIDITY) revert ReportValidityTooLong();", ""),
    ("C2 zero auditor accepted", "if (auditor_ == address(0)) revert ZeroAuditor();", ""),
    ("C2 tier range check removed", "if (report.tier > uint8(Tier.High)) revert InvalidTier();", ""),
    # ---- C3
    ("C3 contribution deadline boundary off by one", "if (block.timestamp >= c.deadline) revert FundingClosed();", "if (block.timestamp > c.deadline) revert FundingClosed();"),
    ("C3 creator may contribute", "if (backer == c.creator) revert CreatorCannotContribute();", ""),
    ("C3 minimum contribution removed", "if (amount < minContribution) revert AmountBelowMinimum();", ""),
    ("C3 goal cap removed", "if (c.raised + amount > c.goal) revert GoalExceeded();", ""),
    ("C3 authorization nonce not bound to the campaign", "bytes32 nonce = keccak256(abi.encode(id, a.salt));", "bytes32 nonce = keccak256(abi.encode(uint256(1), a.salt));"),
    ("C3 authorization transfer failure ignored", "if (!ok) revert TokenTransferFailed();", ""),
    ("C3 finalize ignores a met goal", "if (c.raised == c.goal) {", "if (false) {"),
    ("C3 finalize boundary off by one", "} else if (block.timestamp >= c.deadline) {", "} else if (block.timestamp > c.deadline) {"),
    ("C3 finalize forgets the shares", "c.liveShares = c.raised;", "c.liveShares = 0;"),
    ("C3 ledger not zeroed before the token call", "owed[msg.sender] = 0;", ""),
    ("C3 totalOwed not reduced on withdraw", "totalOwed -= amount;", ""),
    ("C3 withdraw pays someone else's balance", "uint256 amount = owed[msg.sender];", "uint256 amount = owed[to];"),
    ("C3 totalOwed not raised on credit", "totalOwed += amount;", ""),
    ("C3 every contribution counts as a new backer", "if (contributions[id][backer] == 0) c.backerCount += 1;", "c.backerCount += 1;"),
    ("C3 repeat contributions overwrite", "contributions[id][backer] += amount;", "contributions[id][backer] = amount;"),
    ("C3 locked not increased by contributions", "c.locked += amount;", ""),
    ("C3 outgoing transfer not checked", "bool exact = balanceBefore >= balanceAfter && balanceBefore - balanceAfter == amount;", "bool exact = true;"),
    ("C3 finalize not locked against reentrancy", "function finalize(uint256 id) external nonReentrant {", "function finalize(uint256 id) external {"),
    ("C3 withdraw not locked against reentrancy", "function withdraw(address to) external nonReentrant {", "function withdraw(address to) external {"),
    ("C3 withdraw to the zero address allowed", "if (to == address(0)) revert ZeroAddress();", ""),
    ("C3 contribute not locked against reentrancy", "function contribute(uint256 id, uint256 amount) external nonReentrant {", "function contribute(uint256 id, uint256 amount) external {"),
    ("C3 EIP-3009 contribution not locked against reentrancy", "function contributeWithAuthorization(uint256 id, uint256 amount, Authorization calldata a)\n        external\n        nonReentrant", "function contributeWithAuthorization(uint256 id, uint256 amount, Authorization calldata a)\n        external"),
    ("C3 recipient receipt is not checked on withdrawal", "if (!exactDebit || !exactReceipt) revert UnexpectedTransferAmount();", "if (!exactDebit) revert UnexpectedTransferAmount();"),
    # ---- C4
    ("C4 a backer can exit twice", "if (exited[id][msg.sender]) revert AlreadyExited();", ""),
    ("C4 non-backers can exit", "if (shares == 0) revert NotABacker();", ""),
    ("C4 exit ignores what was already released", "payout = (shares * (BPS - _released(c))) / BPS;", "payout = shares;"),
    ("C4 exit rounds up instead of down", "payout = (shares * (BPS - _released(c))) / BPS;", "payout = (shares * (BPS - _released(c)) + BPS - 1) / BPS;"),
    ("C4 last backer does not sweep the dust", "if (shares == c.liveShares) {", "if (false) {"),
    ("C4 last backer takes only their own share", "payout = c.locked;", "payout = (shares * (BPS - _released(c))) / BPS;"),
    ("C4 live shares not reduced by an exit", "c.liveShares -= shares;", ""),
    ("C4 locked not reduced by an exit", "c.locked -= payout;", ""),
    ("C4 exit not recorded", "exited[id][msg.sender] = true;", ""),
    ("C4 exit allowed in any funded state", "if (!_exitable(c.state)) revert WrongState();", "if (c.state == State.PendingReport) revert WrongState();"),
    ("C4 payout never credited", "_credit(msg.sender, payout + bondShare);", ""),
    ("C4 exit not locked against reentrancy", "function exit(uint256 id) external nonReentrant {", "function exit(uint256 id) external {"),
    ("C4 released lookup off by one", "return schedule(c.tier)[k - 1];", "return schedule(c.tier)[k];"),
    # ---- C5
    ("C5 anyone can request or claim", "if (msg.sender != c.creator) revert NotCreator();", ""),
    ("C5 a second release can be requested while one is pending", "if (c.releasePending) revert ReleaseAlreadyPending();", ""),
    ("C5 claim without a request", "if (!c.releasePending) revert NoReleasePending();", ""),
    ("C5 challenge window boundary off by one", "if (block.timestamp < c.claimableAt) revert ReleaseWindowOpen();", "if (block.timestamp <= c.claimableAt) revert ReleaseWindowOpen();"),
    ("C5 challenge window ignores the tier", "c.claimableAt = uint64(block.timestamp) + challengeWindow(c.tier);", "c.claimableAt = uint64(block.timestamp) + challengeLow;"),
    ("C5 claim ignores exits during the window", "return (c.liveShares * (sch[k] - previous)) / BPS;", "return (c.raised * (sch[k] - previous)) / BPS;"),
    ("C5 last tranche does not sweep the dust", "if (k == sch.length - 1) return c.locked;", "if (false) return c.locked;"),
    ("C5 claim does not count the tranche", "c.tranchesClaimed += 1;", ""),
    ("C5 claim does not reduce locked", "c.locked -= amount;", ""),
    ("C5 claim never credited", "_credit(c.creator, amount);", ""),
    ("C5 completion not recorded", "c.state = State.Completed;", ""),
    ("C5 history credited without thresholds", "if (c.backerCount - c.exitCount >= historyMinBackers && c.liveShares >= historyMinRaised) {", "if (true) {"),
    ("C5 history counts backers who already left", "if (c.backerCount - c.exitCount >= historyMinBackers && c.liveShares >= historyMinRaised) {", "if (c.backerCount >= historyMinBackers && c.liveShares >= historyMinRaised) {"),
    ("C5 history forgets the largest goal", "if (c.goal > h.largestCompletedGoal) h.largestCompletedGoal = c.goal;", ""),
    ("C5 history count not raised", "h.completed += 1;", ""),
    ("C5 pending flag not cleared by a claim", "c.releasePending = false;", ""),
    ("C5 requestRelease not locked against reentrancy", "function requestRelease(uint256 id) external nonReentrant {", "function requestRelease(uint256 id) external {"),
    ("C5 claimTranche not locked against reentrancy", "function claimTranche(uint256 id) external nonReentrant {", "function claimTranche(uint256 id) external {"),
    ("C5 release allowed with no backers left", "if (c.liveShares == 0) revert NothingToRelease();", ""),
    ("C5 exits not counted", "c.exitCount += 1;", ""),
    ("C5 release allowed in any state", "if (c.state != State.Active) revert WrongState();", ""),
    # ---- C6
    ("C6 abandonment boundary off by one", "if (block.timestamp <= uint256(c.lastProgressAt) + idleLimit) revert NotIdleLongEnough();", "if (block.timestamp < uint256(c.lastProgressAt) + idleLimit) revert NotIdleLongEnough();"),
    ("C6 abandonment needs no idle time", "if (block.timestamp <= uint256(c.lastProgressAt) + idleLimit) revert NotIdleLongEnough();", ""),
    ("C6 campaign with no backers can be abandoned", "if (c.liveShares == 0) revert NoBackersLeft();", ""),
    ("C6 abandonment does not fix the shares", "c.liveSharesAtAbandon = c.liveShares;", ""),
    ("C6 abandonment not recorded in the creator's history", "_history[c.creator].abandoned += 1;", ""),
    ("C6 bond may be reclaimed in any state", "if (!reclaimable) revert BondNotReclaimable();", ""),
    ("C6 bond may be reclaimed from a campaign with backers still in", "bool noBackersLeft = c.state == State.Active && c.liveShares == 0;", "bool noBackersLeft = c.state == State.Active;"),
    ("C6 bond may be reclaimed twice", "if (c.bondSettled) revert BondAlreadySettled();", ""),
    ("C6 anyone can reclaim the bond", "if (c.creator != msg.sender) revert NotCreator();", ""),
    ("C6 reclaim does not empty the bond", "c.bondHeld = 0;", ""),
    ("C6 bond never distributed to backers", "if (c.state == State.Abandoned) {", "if (false) {"),
    ("C6 bond split uses the wrong denominator", "bondShare = (shares * c.bond) / c.liveSharesAtAbandon;", "bondShare = (shares * c.bond) / c.liveShares;"),
    ("C6 last backer does not take the bond dust", "bondShare = c.bondHeld;", "bondShare = (shares * c.bond) / c.liveSharesAtAbandon;"),
    ("C6 bond share not deducted from the bond held", "c.bondHeld -= bondShare;", ""),
    ("C6 bond share never credited", "_credit(msg.sender, payout + bondShare);", "_credit(msg.sender, payout);"),
    ("C6 no exit from an abandoned campaign", "return st == State.Failed || st == State.Active || st == State.Abandoned;", "return st == State.Failed || st == State.Active;"),
    ("C6 markAbandoned not locked against reentrancy", "function markAbandoned(uint256 id) external nonReentrant {", "function markAbandoned(uint256 id) external {"),
    ("C6 reclaimBond not locked against reentrancy", "function reclaimBond(uint256 id) external nonReentrant {", "function reclaimBond(uint256 id) external {"),
    ("C6 idle limit may be shorter than a challenge window", 'if (p.idleLimit <= p.challengeHigh) revert InvalidParameterRange("idleLimit");', ""),
]


ENV = dict(os.environ, FOUNDRY_INVARIANT_RUNS="32", FOUNDRY_INVARIANT_DEPTH="64")
BACKUP_DIR = ROOT / ".mutation_backup"
BACKUP = BACKUP_DIR / "Tributary.sol"


def forge(args):
    r = subprocess.run(["forge", "test", *args], cwd=ROOT, capture_output=True, text=True, env=ENV)
    out = r.stdout + r.stderr
    if "Compiler run failed" in out:
        return None
    return r.returncode == 0


def outcome():
    """'unit' or 'invariant' if the mutation was caught, 'missed' if every test passed, None on a compile error."""
    unit = forge(["--fail-fast", "--no-match-contract", "InvariantTest"])
    if unit is None:
        return None
    if not unit:
        return "unit"
    inv = forge(["--fail-fast", "--match-contract", "InvariantTest"])
    if inv is None:
        return None
    return "missed" if inv else "invariant"


if "--help" in sys.argv or "-h" in sys.argv:
    print(__doc__)
    sys.exit(0)

# `timeout` and Ctrl-C send SIGTERM/SIGINT: turn them into a normal exit so the cleanup below always runs
signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))

# a previous run that was killed may have left a mutated file: restore it before doing anything
if BACKUP.exists():
    SRC.write_text(BACKUP.read_text())
    print("restored src/Tributary.sol from an interrupted earlier run")

original = SRC.read_text()
BACKUP_DIR.mkdir(exist_ok=True)
BACKUP.write_text(original)

only = sys.argv[sys.argv.index("--only") + 1] if "--only" in sys.argv else ""
selected = [m for m in MUTATIONS if m[0].startswith(only)]
if "--slice" in sys.argv:
    lo, hi = sys.argv[sys.argv.index("--slice") + 1].split(":")
    selected = selected[int(lo or 0): int(hi) if hi else None]

missed = []
try:
    if "--no-baseline" not in sys.argv and outcome() != "missed":
        print("Baseline tests do not pass; fix that before a mutation check.")
        sys.exit(2)
    # note: outcome() returns "missed" when everything passes, which is the baseline we want
    for name, old, new in selected:
        if old not in original:
            print(f"ANCHOR MISSING  {name}: update scripts/mutation_check.py")
            missed.append(name)
            continue
        SRC.write_text(original.replace(old, new, 1))
        res = outcome()
        if res is None:
            print(f"COMPILE ERROR   {name}")
            missed.append(name)
        elif res == "missed":
            print(f"MISSED          {name}")
            missed.append(name)
        else:
            print(f"caught ({res:9s}) {name}")
finally:
    SRC.write_text(original)
    if BACKUP.exists():
        BACKUP.unlink()
    try:
        BACKUP_DIR.rmdir()
    except OSError:
        pass

print(f"\n{len(selected) - len(missed)} of {len(selected)} mutations caught")
sys.exit(1 if missed else 0)
