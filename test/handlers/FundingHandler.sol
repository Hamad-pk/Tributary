// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {Tributary} from "../../src/Tributary.sol";
import {TributaryHarness} from "../Base.t.sol";
import {MockTUSD8} from "../mocks/MockTUSD8.sol";

/// @dev State-aware handler for the invariant suite. Each action prepares the preconditions it needs, so random
///      sequences reach deep states (full campaigns, failed campaigns, owed balances) instead of reverting on
///      the first step. Every action counts how often it was selected and how often it really did its work;
///      `assertNotVacuous` fails a run in which an action was selected but never succeeded.
contract FundingHandler is Test {
    uint256 internal constant N_ACTIONS = 15;
    // action ids
    uint256 internal constant CREATE = 0;
    uint256 internal constant OPEN_REPORT = 1;
    uint256 internal constant OPEN_FALLBACK = 2;
    uint256 internal constant CONTRIBUTE = 3;
    uint256 internal constant CONTRIBUTE_AUTH = 4;
    uint256 internal constant FINALIZE = 5;
    uint256 internal constant WITHDRAW = 6;
    uint256 internal constant DONATE = 7;
    uint256 internal constant WARP = 8;
    uint256 internal constant INVALID_CALL = 9;
    uint256 internal constant EXIT = 10;
    uint256 internal constant RELEASE_REQUEST = 11;
    uint256 internal constant RELEASE_CLAIM = 12;
    uint256 internal constant ABANDON = 13;
    uint256 internal constant RECLAIM = 14;

    TributaryHarness public t;
    MockTUSD8 public token;
    uint256 internal auditorPk;

    address[] public creators;
    address[] public backers;
    uint256[] internal backerPks;
    address[] public destinations;

    // ghost accounting, maintained independently of the contract
    mapping(uint256 => uint256) public ghostRaised;
    uint256 public ghostTotalContributed;
    uint256 public ghostDonated;
    uint256 public ghostCredited;
    uint256 public ghostWithdrawn;
    mapping(uint256 => uint256) public ghostExitPaid; // tokens credited to exiting backers, per campaign
    mapping(uint256 => uint256) public ghostCreatorPaid; // tokens credited to the creator by claims, per campaign
    mapping(uint256 => uint256) public ghostFirstClaim; // size of the creator's first claim, per campaign
    mapping(uint256 => uint256) public ghostOps; // successful exits plus claims, per campaign (bounds the dust)
    mapping(uint256 => uint256) public ghostBondShares; // bond tokens credited to backers of an abandoned campaign
    mapping(uint256 => uint256) public ghostBondReturned; // bond tokens credited back to the creator
    bool public illegalAbandon; // set if a campaign was abandoned when it should not have been possible
    bool public illegalReclaim; // set if a bond was reclaimed when it should not have been possible
    bool public unauthorizedRelease; // set if anyone but the creator ever managed to request or claim
    mapping(uint256 => uint8) internal lastState;
    bool public illegalTransition;

    uint256[15] public selected;
    uint256[15] public succeeded;
    uint256 internal nonce;

    constructor(TributaryHarness t_, MockTUSD8 token_, uint256 auditorPk_) {
        t = t_;
        token = token_;
        auditorPk = auditorPk_;
        for (uint256 i = 0; i < 2; i++) {
            address c = makeAddr(string.concat("creator", vm.toString(i)));
            creators.push(c);
            vm.prank(c);
            token.approve(address(t), type(uint256).max);
        }
        for (uint256 i = 0; i < 4; i++) {
            (address b, uint256 pk) = makeAddrAndKey(string.concat("backer", vm.toString(i)));
            backers.push(b);
            backerPks.push(pk);
            vm.prank(b);
            token.approve(address(t), type(uint256).max);
        }
        for (uint256 i = 0; i < 3; i++) {
            destinations.push(makeAddr(string.concat("dest", vm.toString(i))));
        }
    }

    // ------------------------------------------------------------------ actions
    function create(uint256 seed) external {
        selected[CREATE]++;
        _createNew(seed);
        succeeded[CREATE]++;
        _observe();
    }

    function openWithReport(uint256 seed, uint8 tier) external {
        selected[OPEN_REPORT]++;
        uint256 id = _ensurePending(seed);
        Tributary.Campaign memory c = t.campaign(id);
        if (block.timestamp > c.reportDeadline) {
            // too late for a report: the fallback is the only way, so this counts as that
            t.openWithoutReport(id);
        } else {
            Tributary.Report memory r = Tributary.Report({
                campaignId: id,
                contentHash: c.contentHash,
                tier: uint8(bound(tier, 0, 2)),
                flags: seed,
                policyVersion: 1,
                issuedAt: uint64(block.timestamp),
                expiry: uint64(block.timestamp + 1 hours)
            });
            (uint8 v, bytes32 rr, bytes32 ss) = vm.sign(auditorPk, t.reportDigest(r));
            t.submitReport(id, r, abi.encodePacked(rr, ss, v));
        }
        succeeded[OPEN_REPORT]++;
        _observe();
    }

    function openWithoutReport(uint256 seed) external {
        selected[OPEN_FALLBACK]++;
        uint256 id = _ensurePending(seed);
        uint64 deadline = t.campaign(id).reportDeadline;
        if (block.timestamp <= deadline) vm.warp(deadline + 1);
        t.openWithoutReport(id);
        succeeded[OPEN_FALLBACK]++;
        _observe();
    }

    function contribute(uint256 idSeed, uint256 backerSeed, uint256 amountSeed) external {
        selected[CONTRIBUTE]++;
        uint256 id = _ensureOpenWithRoom(idSeed);
        address backer = backers[backerSeed % backers.length];
        _contributeTracked(backer, id, _amountFor(id, amountSeed));
        succeeded[CONTRIBUTE]++;
        _observe();
    }

    function contributeWithAuthorization(uint256 idSeed, uint256 backerSeed, uint256 amountSeed)
        external
    {
        selected[CONTRIBUTE_AUTH]++;
        uint256 id = _ensureOpenWithRoom(idSeed);
        uint256 bi = backerSeed % backers.length;
        address backer = backers[bi];
        uint256 amount = _amountFor(id, amountSeed);
        token.mint(backer, amount);

        bytes32 salt = keccak256(abi.encode("salt", nonce++));
        bytes32 authNonce = keccak256(abi.encode(id, salt));
        uint256 validBefore = block.timestamp + 1 hours;
        bytes32 structHash = keccak256(
            abi.encode(
                token.RECEIVE_WITH_AUTHORIZATION_TYPEHASH(),
                backer,
                address(t),
                amount,
                uint256(0),
                validBefore,
                authNonce
            )
        );
        bytes32 digest =
            keccak256(abi.encodePacked("\x19\x01", token.DOMAIN_SEPARATOR(), structHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(backerPks[bi], digest);

        vm.prank(address(uint160(uint256(keccak256(abi.encode("relayer", backerSeed)))))); // an arbitrary relayer
        t.contributeWithAuthorization(
            id, amount, Tributary.Authorization(backer, 0, validBefore, salt, v, r, s)
        );
        ghostRaised[id] += amount;
        ghostTotalContributed += amount;
        succeeded[CONTRIBUTE_AUTH]++;
        _observe();
    }

    function finalize(uint256 idSeed) external {
        selected[FINALIZE]++;
        uint256 id = _pick(Tributary.State.Open, idSeed);
        if (id == 0) id = _ensureOpenWithRoom(idSeed);
        Tributary.Campaign memory c = t.campaign(id);
        if (c.raised != c.goal && block.timestamp < c.deadline) vm.warp(c.deadline);
        t.finalize(id);
        succeeded[FINALIZE]++;
        _observe();
    }

    function withdraw(uint256 actorSeed, uint256 toSeed) external {
        selected[WITHDRAW]++;
        address actor = _actor(actorSeed);
        if (t.owed(actor) == 0) {
            // simulate a payout from a later increment: back it with real tokens so the contract stays solvent
            uint256 amt = bound(actorSeed, 1, 100e6);
            token.mint(address(t), amt);
            t.credit(actor, amt);
            ghostCredited += amt;
        }
        _withdraw(actor, destinations[toSeed % destinations.length]);
        succeeded[WITHDRAW]++;
        _observe();
    }

    function donate(uint256 amountSeed) external {
        selected[DONATE]++;
        uint256 amt = bound(amountSeed, 1, 1_000e6);
        token.mint(address(t), amt);
        ghostDonated += amt;
        succeeded[DONATE]++;
        _observe();
    }

    function exitBacker(uint256 idSeed, uint256 backerSeed) external {
        selected[EXIT]++;
        (uint256 id, address backer, bool found) = _findLiveBacker(idSeed, backerSeed);
        if (!found) {
            _newFinalized(idSeed);
            (id, backer, found) = _findLiveBacker(idSeed, backerSeed);
        }
        _exitTracked(id, backer);
        succeeded[EXIT]++;
        _observe();
    }

    /// The creator requests a release (preparing an Active campaign with no pending release if needed).
    function releaseRequest(uint256 idSeed) external {
        selected[RELEASE_REQUEST]++;
        uint256 id = _ensureActive(false, idSeed);
        vm.prank(t.campaign(id).creator);
        t.requestRelease(id);
        succeeded[RELEASE_REQUEST]++;
        _observe();
    }

    /// The creator claims a pending release after waiting out its window (requesting one first if needed).
    function releaseClaim(uint256 idSeed) external {
        selected[RELEASE_CLAIM]++;
        uint256 id = _ensureActive(true, idSeed);
        Tributary.Campaign memory c = t.campaign(id);
        if (block.timestamp < c.claimableAt) vm.warp(c.claimableAt);
        _claimTracked(id);
        succeeded[RELEASE_CLAIM]++;
        _observe();
    }

    /// Someone marks an idle campaign abandoned (idling it first, by letting time pass, if needed).
    function abandonCampaign(uint256 idSeed) external {
        selected[ABANDON]++;
        uint256 id = _pickActive(false, idSeed);
        if (id == 0) id = _pickActive(true, idSeed);
        if (id == 0) id = _newActive(idSeed);
        Tributary.Campaign memory c = t.campaign(id);
        uint256 idleEnd = uint256(c.lastProgressAt) + t.idleLimit();
        if (block.timestamp <= idleEnd) vm.warp(idleEnd + 1);
        vm.prank(address(uint160(uint256(keccak256(abi.encode("anyone", idSeed))))));
        t.markAbandoned(id);
        succeeded[ABANDON]++;
        _observe();
    }

    /// The creator takes a bond back from a campaign that allows it (building a failed one if none exists).
    function reclaimBondAction(uint256 idSeed) external {
        selected[RECLAIM]++;
        uint256 id = _pickReclaimable(idSeed);
        if (id == 0) id = _newFailed(idSeed);
        address creatorOfId = t.campaign(id).creator;
        uint256 before = t.owed(creatorOfId);
        vm.prank(creatorOfId);
        t.reclaimBond(id);
        ghostBondReturned[id] += t.owed(creatorOfId) - before;
        succeeded[RECLAIM]++;
        _observe();
    }

    function warpTime(uint256 secs) external {
        selected[WARP]++;
        vm.warp(block.timestamp + bound(secs, 1, 3 days));
        succeeded[WARP]++;
        _observe();
    }

    /// Calls that should mostly fail: random ids and senders. Anything that does succeed is legitimate and is
    /// still tracked through `_observe` and the contract's own state.
    function invalidCall(uint256 seed, uint256 idSeed, address who) external {
        selected[INVALID_CALL]++;
        uint256 id = bound(idSeed, 0, t.campaignCount() + 2);
        uint256 pick = seed % 12;
        if (pick >= 10) {
            if (pick == 10) _hostileAbandon(seed, idSeed);
            else _hostileReclaim(seed, idSeed);
            succeeded[INVALID_CALL]++;
            _observe();
            return;
        }
        if (pick >= 8) {
            _hostileRelease(pick == 8, seed, idSeed);
            succeeded[INVALID_CALL]++;
            _observe();
            return;
        }
        if (pick >= 6) {
            _hostileExit(pick == 6, seed, idSeed);
            succeeded[INVALID_CALL]++;
            _observe();
            return;
        }
        if (pick >= 4) {
            _hostileContribution(pick == 4, seed, idSeed);
            succeeded[INVALID_CALL]++;
            _observe();
            return;
        }
        vm.startPrank(who);
        if (pick == 0) {
            try t.finalize(id) {} catch {}
        } else if (pick == 1) {
            try t.openWithoutReport(id) {} catch {}
        } else if (pick == 2) {
            Tributary.Report memory r =
                Tributary.Report(id, bytes32(seed), uint8(seed), seed, seed, 0, 0);
            try t.submitReport(
                id, r, abi.encodePacked(bytes32(seed), bytes32(idSeed), uint8(27))
            ) {}
                catch {}
        } else {
            uint256 before = t.owed(who);
            try t.withdraw(destinations[seed % destinations.length]) {
                ghostWithdrawn += before;
            } catch {}
        }
        vm.stopPrank();
        succeeded[INVALID_CALL]++;
        _observe();
    }

    // ------------------------------------------------------------------ helpers
    /// Tries to break two contribution rules: pay more than the goal allows, or let the creator fund their own
    /// campaign. If the contract wrongly accepts it, the tally below records it and an invariant fails.
    function _hostileContribution(bool overfund, uint256 seed, uint256 idSeed) internal {
        uint256 id = _pick(Tributary.State.Open, idSeed);
        if (id == 0) return;
        Tributary.Campaign memory c = t.campaign(id);
        address who;
        uint256 amount;
        if (overfund) {
            who = backers[seed % backers.length];
            amount = (c.goal - c.raised) + bound(seed, 1, c.goal);
        } else {
            who = c.creator;
            amount = t.minContribution();
        }
        token.mint(who, amount);
        uint256 raisedBefore = c.raised;
        vm.prank(who);
        try t.contribute(id, amount) {} catch {}
        uint256 delta = t.campaign(id).raised - raisedBefore;
        ghostRaised[id] += delta;
        ghostTotalContributed += delta;
    }

    function _contributeTracked(address backer, uint256 id, uint256 amount) internal {
        token.mint(backer, amount);
        vm.prank(backer);
        t.contribute(id, amount);
        ghostRaised[id] += amount;
        ghostTotalContributed += amount;
    }

    function _claimTracked(uint256 id) internal {
        Tributary.Campaign memory c = t.campaign(id);
        uint256 before = t.owed(c.creator);
        vm.prank(c.creator);
        t.claimTranche(id);
        uint256 paid = t.owed(c.creator) - before;
        ghostCreatorPaid[id] += paid;
        ghostOps[id]++;
        if (t.campaign(id).tranchesClaimed == 1) ghostFirstClaim[id] = paid;
    }

    /// Anyone but the creator tries to request or claim. Success would be a bug: it sets a flag the invariants read.
    function _hostileRelease(bool request, uint256 seed, uint256 idSeed) internal {
        uint256 n = t.campaignCount();
        if (n == 0) return;
        uint256 id = 1 + (idSeed % n);
        address creatorOfId = t.campaign(id).creator;
        address who = _actor(seed);
        if (who == creatorOfId) who = backers[seed % backers.length];
        vm.prank(who);
        if (request) {
            try t.requestRelease(id) {
                unauthorizedRelease = true;
            } catch {}
        } else {
            try t.claimTranche(id) {
                unauthorizedRelease = true;
            } catch {}
        }
    }

    /// An Active campaign whose backers have not all left, with a release pending or not as asked. Prepares one
    /// if none exists, so the action always has something real to do.
    function _ensureActive(bool wantPending, uint256 seed) internal returns (uint256 id) {
        id = _pickActive(wantPending, seed);
        if (id != 0) return id;
        if (wantPending) {
            id = _ensureActive(false, seed);
            vm.prank(t.campaign(id).creator);
            t.requestRelease(id);
            return id;
        }
        // none without a pending release: clear one that is pending, then look again
        uint256 pending = _pickActive(true, seed);
        if (pending != 0) {
            Tributary.Campaign memory c = t.campaign(pending);
            if (block.timestamp < c.claimableAt) vm.warp(c.claimableAt);
            _claimTracked(pending);
            _observe();
            id = _pickActive(false, seed);
            if (id != 0) return id;
        }
        return _newActive(seed);
    }

    function _pickActive(bool pending, uint256 seed) internal view returns (uint256) {
        uint256 n = t.campaignCount();
        uint256 matches;
        for (uint256 i = 1; i <= n; i++) {
            if (_isActive(i, pending)) matches++;
        }
        if (matches == 0) return 0;
        uint256 k = seed % matches;
        for (uint256 i = 1; i <= n; i++) {
            if (_isActive(i, pending)) {
                if (k == 0) return i;
                k--;
            }
        }
        return 0;
    }

    function _isActive(uint256 id, bool pending) internal view returns (bool) {
        Tributary.Campaign memory c = t.campaign(id);
        return c.state == Tributary.State.Active && c.liveShares > 0 && c.releasePending == pending;
    }

    /// A campaign funded to its goal by three backers and finalized: Active. Three backers is exactly the history
    /// threshold, so exits later decide whether the campaign still qualifies for credit.
    function _newActive(uint256 seed) internal returns (uint256 id) {
        id = _createNew(seed);
        _openNew(id, seed);
        uint256 goal = t.campaign(id).goal;
        uint256 first = seed % backers.length;
        uint256 third = goal / 3;
        _contributeTracked(backers[first], id, third);
        _contributeTracked(backers[(first + 1) % backers.length], id, third);
        _contributeTracked(backers[(first + 2) % backers.length], id, goal - 2 * third);
        t.finalize(id);
        _observe();
    }

    function _eligibleReclaim(uint256 id) internal view returns (bool) {
        Tributary.Campaign memory c = t.campaign(id);
        bool noBackers = c.state == Tributary.State.Active && c.liveShares == 0;
        return (c.state == Tributary.State.Completed
                || c.state == Tributary.State.Failed
                || noBackers) && !c.bondSettled;
    }

    function _pickReclaimable(uint256 seed) internal view returns (uint256) {
        uint256 n = t.campaignCount();
        uint256 matches;
        for (uint256 i = 1; i <= n; i++) {
            if (_eligibleReclaim(i)) matches++;
        }
        if (matches == 0) return 0;
        uint256 k = seed % matches;
        for (uint256 i = 1; i <= n; i++) {
            if (_eligibleReclaim(i)) {
                if (k == 0) return i;
                k--;
            }
        }
        return 0;
    }

    /// A campaign that failed to reach its goal: Failed, bond not yet returned.
    function _newFailed(uint256 seed) internal returns (uint256 id) {
        id = _createNew(seed);
        _openNew(id, seed);
        _contributeTracked(backers[seed % backers.length], id, t.minContribution());
        Tributary.Campaign memory c = t.campaign(id);
        if (block.timestamp < c.deadline) vm.warp(c.deadline);
        t.finalize(id);
        _observe();
    }

    /// Anyone tries to abandon a campaign. Success when the rules do not allow it sets a flag the invariants read.
    function _hostileAbandon(uint256 seed, uint256 idSeed) internal {
        uint256 n = t.campaignCount();
        if (n == 0) return;
        uint256 id = 1 + (idSeed % n);
        // aim at the dangerous case: an Active campaign, whether or not it has been idle long enough
        for (uint256 j = 0; j < n; j++) {
            uint256 cand = 1 + (((idSeed % n) + j) % n);
            if (t.campaign(cand).state == Tributary.State.Active) {
                id = cand;
                break;
            }
        }
        Tributary.Campaign memory c = t.campaign(id);
        bool eligible = c.state == Tributary.State.Active && c.liveShares > 0
            && block.timestamp > uint256(c.lastProgressAt) + t.idleLimit();
        vm.prank(_actor(seed));
        try t.markAbandoned(id) {
            if (!eligible) illegalAbandon = true;
        } catch {}
    }

    /// Anyone, or the creator at the wrong time, tries to reclaim a bond.
    function _hostileReclaim(uint256 seed, uint256 idSeed) internal {
        uint256 n = t.campaignCount();
        if (n == 0) return;
        uint256 id = 1 + (idSeed % n);
        // aim at the dangerous case: a bond that is still held and must not be reclaimable yet
        for (uint256 j = 0; j < n; j++) {
            uint256 cand = 1 + (((idSeed % n) + j) % n);
            if (!t.campaign(cand).bondSettled && !_eligibleReclaim(cand)) {
                id = cand;
                break;
            }
        }
        address creatorOfId = t.campaign(id).creator;
        address who = seed % 4 != 0 ? creatorOfId : _actor(seed);
        bool eligible = who == creatorOfId && _eligibleReclaim(id);
        uint256 before = t.owed(creatorOfId);
        vm.prank(who);
        try t.reclaimBond(id) {
            if (!eligible) illegalReclaim = true;
            ghostBondReturned[id] += t.owed(creatorOfId) - before;
        } catch {}
    }

    function creatorCountTotal() external view returns (uint256) {
        return creators.length;
    }

    function _exitTracked(uint256 id, address backer) internal {
        uint256 owedBefore = t.owed(backer);
        uint256 bondBefore = t.campaign(id).bondHeld;
        vm.prank(backer);
        t.exit(id);
        _recordExit(id, backer, owedBefore, bondBefore);
    }

    /// Splits what an exit credited into the refund part and the bond share, using the bond left in the campaign.
    function _recordExit(uint256 id, address who, uint256 owedBefore, uint256 bondBefore) internal {
        uint256 credited = t.owed(who) - owedBefore;
        uint256 bondShare = bondBefore - t.campaign(id).bondHeld;
        ghostExitPaid[id] += credited - bondShare;
        ghostBondShares[id] += bondShare;
        ghostOps[id]++;
    }

    /// Tries to exit twice, or to exit as someone who may not. A wrongful success shows up in the tally.
    function _hostileExit(bool repeat, uint256 seed, uint256 idSeed) internal {
        uint256 n = t.campaignCount();
        if (n == 0) return;
        uint256 id = 1 + (idSeed % n);
        address who;
        if (repeat) {
            // prefer a backer who already exited
            who = backers[seed % backers.length];
            for (uint256 j = 0; j < backers.length; j++) {
                address cand = backers[((seed % backers.length) + j) % backers.length];
                if (t.exited(id, cand)) {
                    who = cand;
                    break;
                }
            }
        } else {
            who = _actor(seed);
        }
        uint256 owedBefore = t.owed(who);
        uint256 bondBefore = t.campaign(id).bondHeld;
        vm.prank(who);
        try t.exit(id) {
            _recordExit(id, who, owedBefore, bondBefore);
        } catch {}
    }

    /// A finalized campaign (Failed or Active) with two contributors, built from scratch.
    function _newFinalized(uint256 seed) internal {
        uint256 id = _createNew(seed);
        _openNew(id, seed);
        _contributeTracked(backers[seed % backers.length], id, _amountFor(id, seed));
        if (_hasRoom(id)) {
            _contributeTracked(
                backers[((seed % backers.length) + 1) % backers.length],
                id,
                _amountFor(id, seed >> 4)
            );
        }
        Tributary.Campaign memory c = t.campaign(id);
        if (c.raised != c.goal && block.timestamp < c.deadline) vm.warp(c.deadline);
        t.finalize(id);
        _observe();
    }

    /// First live backer found, scanning from a seeded offset.
    function _findLiveBacker(uint256 idSeed, uint256 backerSeed)
        internal
        view
        returns (uint256 id, address backer, bool found)
    {
        uint256 n = t.campaignCount();
        uint256 total;
        for (uint256 i = 1; i <= n; i++) {
            for (uint256 j = 0; j < backers.length; j++) {
                if (_isLive(i, backers[j])) total++;
            }
        }
        if (total == 0) return (0, address(0), false);
        uint256 k = ((idSeed % total) + (backerSeed % total)) % total;
        for (uint256 i = 1; i <= n; i++) {
            for (uint256 j = 0; j < backers.length; j++) {
                if (_isLive(i, backers[j])) {
                    if (k == 0) return (i, backers[j], true);
                    k--;
                }
            }
        }
    }

    function _isLive(uint256 id, address backer) internal view returns (bool) {
        Tributary.State st = t.campaign(id).state;
        return (st == Tributary.State.Failed || st == Tributary.State.Active)
            && t.contributions(id, backer) > 0 && !t.exited(id, backer);
    }

    function _actor(uint256 seed) internal view returns (address) {
        uint256 n = creators.length + backers.length;
        uint256 i = seed % n;
        return i < creators.length ? creators[i] : backers[i - creators.length];
    }

    function actorCount() external view returns (uint256) {
        return creators.length + backers.length;
    }

    function actorAt(uint256 i) external view returns (address) {
        return i < creators.length ? creators[i] : backers[i - creators.length];
    }

    function backerCountTotal() external view returns (uint256) {
        return backers.length;
    }

    function _withdraw(address actor, address to) internal {
        uint256 before = t.owed(actor);
        vm.prank(actor);
        t.withdraw(to);
        ghostWithdrawn += before;
    }

    function _createNew(uint256 seed) internal returns (uint256 id) {
        address creator = creators[seed % creators.length];
        uint256 goal = bound(seed, t.minGoal(), 5_000e6);
        uint256 bond = (goal * 500 + 9_999) / 10_000; // 5% rounded up
        uint64 duration = uint64(bound(seed >> 8, t.minDuration(), t.maxDuration()));
        token.mint(creator, bond);
        vm.prank(creator);
        id = t.createCampaign(goal, duration, bond, keccak256(abi.encode("text", nonce++)));
        _observe(); // record the intermediate PendingReport state before anything else happens
    }

    function _ensurePending(uint256 seed) internal returns (uint256 id) {
        id = _pick(Tributary.State.PendingReport, seed);
        if (id == 0) id = _createNew(seed);
    }

    function _ensureOpenWithRoom(uint256 seed) internal returns (uint256 id) {
        uint256 n = t.campaignCount();
        uint256 matches;
        for (uint256 i = 1; i <= n; i++) {
            if (_hasRoom(i)) matches++;
        }
        if (matches > 0) {
            uint256 k = seed % matches;
            for (uint256 i = 1; i <= n; i++) {
                if (_hasRoom(i)) {
                    if (k == 0) return i;
                    k--;
                }
            }
        }
        id = _createNew(seed);
        _openNew(id, seed);
    }

    function _openNew(uint256 id, uint256 seed) internal {
        Tributary.Campaign memory c = t.campaign(id);
        Tributary.Report memory r = Tributary.Report({
            campaignId: id,
            contentHash: c.contentHash,
            tier: uint8(seed % 3),
            flags: 0,
            policyVersion: 1,
            issuedAt: uint64(block.timestamp),
            expiry: uint64(block.timestamp + 1 hours)
        });
        (uint8 v, bytes32 rr, bytes32 ss) = vm.sign(auditorPk, t.reportDigest(r));
        t.submitReport(id, r, abi.encodePacked(rr, ss, v));
        _observe();
    }

    function _hasRoom(uint256 id) internal view returns (bool) {
        Tributary.Campaign memory c = t.campaign(id);
        return c.state == Tributary.State.Open && block.timestamp < c.deadline
            && c.goal - c.raised >= t.minContribution();
    }

    function _amountFor(uint256 id, uint256 seed) internal view returns (uint256) {
        Tributary.Campaign memory c = t.campaign(id);
        return bound(seed, t.minContribution(), c.goal - c.raised);
    }

    function _pick(Tributary.State st, uint256 seed) internal view returns (uint256) {
        uint256 n = t.campaignCount();
        uint256 matches;
        for (uint256 i = 1; i <= n; i++) {
            if (t.campaign(i).state == st) matches++;
        }
        if (matches == 0) return 0;
        uint256 k = seed % matches;
        for (uint256 i = 1; i <= n; i++) {
            if (t.campaign(i).state == st) {
                if (k == 0) return i;
                k--;
            }
        }
        return 0;
    }

    /// Records every campaign's state and flags any move that the lifecycle does not allow.
    function _observe() internal {
        uint256 n = t.campaignCount();
        for (uint256 i = 1; i <= n; i++) {
            uint8 now_ = uint8(t.campaign(i).state);
            uint8 was = lastState[i];
            bool ok = now_ == was || (was == 0 && now_ == 1) // None -> PendingReport
                || (was == 1 && now_ == 2) // PendingReport -> Open
                || (was == 2 && (now_ == 3 || now_ == 4)) // Open -> Failed or Active
                || (was == 4 && (now_ == 5 || now_ == 6)); // Active -> Completed or Abandoned
            if (!ok) illegalTransition = true;
            lastState[i] = now_;
        }
    }

    /// Fails if an action was selected during this run but never once did its work.
    function assertNotVacuous() external view {
        for (uint256 i = 0; i < N_ACTIONS; i++) {
            require(
                selected[i] == 0 || succeeded[i] > 0, "an action was selected but never succeeded"
            );
        }
    }

    function totalSelected() external view returns (uint256 s) {
        for (uint256 i = 0; i < N_ACTIONS; i++) {
            s += selected[i];
        }
    }
}
