// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Base} from "./Base.t.sol";
import {Tributary, IERC20Min} from "../src/Tributary.sol";

/// Increment C6: markAbandoned, the bond's return or distribution, exits in an abandoned campaign.
contract C6Test is Base {
    uint256 internal constant G = 1_000 * ONE;
    uint256 internal constant BOND = 50 * ONE; // 5% of G
    uint256 internal constant BPS = 10_000;
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal carol = makeAddr("carol");

    function setUp() public override {
        super.setUp();
        fundBacker(alice, 100_000 * ONE);
        fundBacker(bob, 100_000 * ONE);
        fundBacker(carol, 100_000 * ONE);
    }

    function _fund(address who, uint256 id, uint256 amount) internal {
        vm.prank(who);
        t.contribute(id, amount);
    }

    function _exit(address who, uint256 id) internal returns (uint256 paid) {
        uint256 before = t.owed(who);
        vm.prank(who);
        t.exit(id);
        paid = t.owed(who) - before;
    }

    function _active(uint256 goal, uint256 a, uint256 b) internal returns (uint256 id) {
        id = openCampaign(goal);
        _fund(alice, id, a);
        _fund(bob, id, b);
        _fund(carol, id, goal - a - b);
        t.finalize(id);
        assertEq(uint8(t.campaign(id).state), uint8(Tributary.State.Active));
    }

    /// The creator reclaims the bond; returns how much their owed balance grew.
    function _reclaim(uint256 id) internal returns (uint256 gained) {
        uint256 before = t.owed(creator);
        vm.prank(creator);
        t.reclaimBond(id);
        gained = t.owed(creator) - before;
    }

    function _idleEnd(uint256 id) internal view returns (uint256) {
        return uint256(t.campaign(id).lastProgressAt) + t.idleLimit();
    }

    function _abandon(uint256 id) internal {
        vm.warp(_idleEnd(id) + 1);
        t.markAbandoned(id);
        assertEq(uint8(t.campaign(id).state), uint8(Tributary.State.Abandoned));
    }

    function _failed() internal returns (uint256 id) {
        id = openCampaign(G);
        _fund(alice, id, 100 * ONE);
        vm.warp(t.campaign(id).deadline);
        t.finalize(id);
        assertEq(uint8(t.campaign(id).state), uint8(Tributary.State.Failed));
    }

    function _completed() internal returns (uint256 id) {
        id = _active(G, 400 * ONE, 300 * ONE);
        for (uint256 i = 0; i < 5; i++) {
            release(id);
        }
        assertEq(uint8(t.campaign(id).state), uint8(Tributary.State.Completed));
    }

    // ------------------------------------------------------------------ markAbandoned: when
    function test_SAFE6_theIdleBoundaryIsExclusive() public {
        uint256 id = _active(G, 400 * ONE, 300 * ONE);
        uint256 end = _idleEnd(id);
        vm.warp(end); // exactly lastProgressAt + idleLimit: still not abandonable
        vm.expectRevert(Tributary.NotIdleLongEnough.selector);
        t.markAbandoned(id);
        vm.warp(end + 1);
        t.markAbandoned(id);
        assertEq(uint8(t.campaign(id).state), uint8(Tributary.State.Abandoned));
    }

    function test_SAFE1_onlyActiveCampaignsWithBackersLeftCanBeAbandoned() public {
        vm.expectRevert(Tributary.UnknownCampaign.selector);
        t.markAbandoned(1);

        uint256 pending = create(G, BOND);
        vm.warp(block.timestamp + 365 days);
        vm.expectRevert(Tributary.WrongState.selector);
        t.markAbandoned(pending);

        uint256 failedId = _failed();
        vm.warp(block.timestamp + 365 days);
        vm.expectRevert(Tributary.WrongState.selector);
        t.markAbandoned(failedId);

        uint256 done = _completed();
        vm.warp(block.timestamp + 365 days);
        vm.expectRevert(Tributary.WrongState.selector);
        t.markAbandoned(done);

        uint256 empty = _active(G, 400 * ONE, 300 * ONE);
        _exit(alice, empty);
        _exit(bob, empty);
        _exit(carol, empty);
        vm.warp(_idleEnd(empty) + 1);
        vm.expectRevert(Tributary.NoBackersLeft.selector);
        t.markAbandoned(empty);
    }

    function test_SAFE1_anyoneCanMarkAbandoned() public {
        uint256 id = _active(G, 400 * ONE, 300 * ONE);
        vm.warp(_idleEnd(id) + 1);
        vm.prank(makeAddr("stranger"));
        t.markAbandoned(id);
        assertEq(uint8(t.campaign(id).state), uint8(Tributary.State.Abandoned));
    }

    function test_SAFE6_requestsAndClaimsResetTheIdleClock() public {
        uint256 id = _active(G, 400 * ONE, 300 * ONE);
        vm.warp(block.timestamp + t.idleLimit() - 1 days); // almost idle
        vm.prank(creator);
        t.requestRelease(id); // the creator acts: the clock restarts
        vm.warp(_idleEnd(id));
        vm.expectRevert(Tributary.NotIdleLongEnough.selector);
        t.markAbandoned(id);

        vm.warp(t.campaign(id).claimableAt);
        vm.prank(creator);
        t.claimTranche(id); // and again
        vm.warp(_idleEnd(id));
        vm.expectRevert(Tributary.NotIdleLongEnough.selector);
        t.markAbandoned(id);
        vm.warp(_idleEnd(id) + 1);
        t.markAbandoned(id);
    }

    function test_SAFE1_abandonmentFreezesTheSharesAndKillsAPendingRelease() public {
        uint256 id = _active(G, 400 * ONE, 300 * ONE);
        vm.prank(creator);
        t.requestRelease(id);
        _exit(carol, id); // 700 still in
        vm.warp(_idleEnd(id) + 1);
        vm.expectEmit(true, false, false, true, address(t));
        emit Tributary.CampaignAbandoned(id, 700 * ONE, BOND);
        t.markAbandoned(id);

        Tributary.Campaign memory c = t.campaign(id);
        assertEq(c.liveSharesAtAbandon, 700 * ONE);
        assertTrue(c.bondSettled);
        assertFalse(c.releasePending);
        assertEq(c.claimableAt, 0);
        vm.warp(block.timestamp + 30 days);
        vm.prank(creator);
        vm.expectRevert(Tributary.WrongState.selector);
        t.claimTranche(id);
        vm.prank(creator);
        vm.expectRevert(Tributary.WrongState.selector);
        t.requestRelease(id);
    }

    function test_TIER6_abandonmentIsRecordedAndForcesTheHighestBaselineForever() public {
        t.setHistory(creator, 2, 0, G); // a good record: two completed campaigns
        uint256 id = createWithBaseline(0);
        Tributary.Report memory r = reportFor(id, 0);
        t.submitReport(id, r, sign(r));
        _fund(alice, id, 400 * ONE);
        _fund(bob, id, 300 * ONE);
        _fund(carol, id, 300 * ONE);
        t.finalize(id);
        assertEq(uint8(t.baselineTier(creator, G, (G * 2000) / BPS)), uint8(Tributary.Tier.Low));
        _abandon(id);
        Tributary.History memory h = t.history(creator);
        assertEq(h.abandoned, 1);
        assertEq(h.completed, 2, "the earlier record is kept");
        assertEq(uint8(t.baselineTier(creator, G, (G * 2000) / BPS)), uint8(Tributary.Tier.High));
    }

    // ------------------------------------------------------------------ the bond: distribution
    function test_SAFE4_theBondIsSplitAmongTheBackersStillInByTheirStakes() public {
        uint256 id = _active(G, 400 * ONE, 300 * ONE); // carol 300
        _abandon(id);
        assertEq(t.campaign(id).bondHeld, BOND);
        assertEq(_exit(alice, id), 400 * ONE + 20 * ONE, "refund plus 40% of the bond");
        assertEq(_exit(bob, id), 300 * ONE + 15 * ONE);
        assertEq(_exit(carol, id), 300 * ONE + 15 * ONE);
        assertEq(t.campaign(id).bondHeld, 0, "the whole bond was distributed");
        assertEq(t.campaign(id).locked, 0);
        assertEq(t.owed(creator), 0, "the creator gets nothing back");
    }

    function test_SAFE4_backersWhoLeftBeforeAbandonmentGetNoShareOfTheBond() public {
        uint256 id = _active(G, 400 * ONE, 300 * ONE);
        assertEq(_exit(alice, id), 400 * ONE); // leaves before abandonment, no bond share
        _abandon(id);
        assertEq(t.campaign(id).liveSharesAtAbandon, 600 * ONE);
        assertEq(_exit(bob, id), 300 * ONE + 25 * ONE, "half of the bond");
        assertEq(_exit(carol, id), 300 * ONE + 25 * ONE);
        vm.prank(alice);
        vm.expectRevert(Tributary.AlreadyExited.selector);
        t.exit(id);
        assertEq(t.owed(alice), 400 * ONE);
    }

    function test_SAFE4_exitsAfterReleasesStillPayTheScheduleFractionPlusTheBondShare() public {
        uint256 id = _active(G, 400 * ONE, 300 * ONE);
        release(id);
        release(id); // High tier: 40% released
        _abandon(id);
        // alice: 400 * 60% = 240, plus 40% of the 50 bond = 20
        assertEq(_exit(alice, id), 240 * ONE + 20 * ONE);
        assertEq(_exit(bob, id), 180 * ONE + 15 * ONE);
        assertEq(_exit(carol, id), 180 * ONE + 15 * ONE);
        assertEq(t.owed(creator), 400 * ONE, "the creator keeps what was released and nothing more");
    }

    function test_SAFE4_theBondDustGoesToTheLastBackerOutAndNothingIsStranded() public {
        uint256 goal = 1_000_003;
        uint256 bond = (goal * 500 + 9_999) / 10_000; // 50_001
        uint256 id = openCampaign(goal);
        _fund(alice, id, 333_334);
        _fund(bob, id, 333_334);
        _fund(carol, id, 333_335);
        t.finalize(id);
        _abandon(id);
        uint256 total;
        uint256[3] memory stakes = [uint256(333_334), 333_334, 333_335];
        address[3] memory who = [alice, bob, carol];
        for (uint256 i = 0; i < 3; i++) {
            uint256 paid = _exit(who[i], id);
            uint256 bondPart = paid - stakes[i];
            if (i < 2) {
                assertEq(
                    bondPart, (stakes[i] * bond) / goal, "early exits get the rounded-down share"
                );
            }
            total += bondPart;
        }
        assertEq(total, bond, "every unit of the bond reached a backer");
        assertEq(t.campaign(id).bondHeld, 0);
    }

    function test_SAFE4_exitEmitsTheBondShare() public {
        uint256 id = _active(G, 400 * ONE, 300 * ONE);
        _abandon(id);
        vm.expectEmit(true, true, false, true, address(t));
        emit Tributary.BondShareCredited(id, alice, 20 * ONE);
        _exit(alice, id);
    }

    // ------------------------------------------------------------------ the bond: never both
    function test_SAFE4_anAbandonedCampaignsBondCanNeverBeReturnedToTheCreator() public {
        uint256 id = _active(G, 400 * ONE, 300 * ONE);
        _abandon(id);
        vm.prank(creator);
        vm.expectRevert(Tributary.BondNotReclaimable.selector);
        t.reclaimBond(id);
        _exit(alice, id);
        vm.prank(creator);
        vm.expectRevert(Tributary.BondNotReclaimable.selector);
        t.reclaimBond(id);
        assertEq(t.owed(creator), 0);
    }

    function test_SAFE4_aBondThatWasReturnedCanNeverBeDistributedBecauseTheCampaignCannotBeAbandoned()
        public
    {
        uint256 id = _completed();
        vm.prank(creator);
        t.reclaimBond(id);
        vm.warp(block.timestamp + 365 days);
        vm.expectRevert(Tributary.WrongState.selector);
        t.markAbandoned(id);

        uint256 failedId = _failed();
        vm.prank(creator);
        t.reclaimBond(failedId);
        vm.warp(block.timestamp + 365 days);
        vm.expectRevert(Tributary.WrongState.selector);
        t.markAbandoned(failedId);
    }

    function test_SAFE4_aBondCanBeReclaimedOnlyOnce() public {
        uint256 id = _failed();
        vm.prank(creator);
        t.reclaimBond(id);
        uint256 owedAfter = t.owed(creator);
        vm.prank(creator);
        vm.expectRevert(Tributary.BondAlreadySettled.selector);
        t.reclaimBond(id);
        assertEq(t.owed(creator), owedAfter, "no second payment");
        assertEq(t.campaign(id).bondHeld, 0);
    }

    function test_SAFE4_theBondIsReclaimableOnlyAfterCompletionFailureOrWhenNoBackerIsLeft()
        public
    {
        vm.prank(creator);
        vm.expectRevert(Tributary.UnknownCampaign.selector);
        t.reclaimBond(1);

        uint256 pending = create(G, BOND);
        vm.prank(creator);
        vm.expectRevert(Tributary.BondNotReclaimable.selector);
        t.reclaimBond(pending);

        uint256 open = openCampaign(G);
        vm.prank(creator);
        vm.expectRevert(Tributary.BondNotReclaimable.selector);
        t.reclaimBond(open);

        uint256 live = _active(G, 400 * ONE, 300 * ONE);
        vm.prank(creator);
        vm.expectRevert(Tributary.BondNotReclaimable.selector);
        t.reclaimBond(live); // an Active campaign with backers still in keeps the bond locked

        uint256 failedId = _failed();
        assertEq(_reclaim(failedId), BOND);

        uint256 done = _completed();
        assertEq(
            _reclaim(done), BOND, "a completed campaign returns the bond (on top of the tranches)"
        );

        uint256 deserted = _active(G, 400 * ONE, 300 * ONE);
        _exit(alice, deserted);
        _exit(bob, deserted);
        _exit(carol, deserted);
        assertEq(_reclaim(deserted), BOND, "nobody is left to compensate, so the bond returns");
    }

    function test_AUTH2_onlyTheCreatorCanReclaimTheBond() public {
        uint256 id = _failed();
        vm.prank(alice);
        vm.expectRevert(Tributary.NotCreator.selector);
        t.reclaimBond(id);
        vm.prank(makeAddr("stranger"));
        vm.expectRevert(Tributary.NotCreator.selector);
        t.reclaimBond(id);
        assertEq(t.owed(creator), 0);
    }

    function test_ACC1_reclaimMovesNoTokensAndTheCreatorWithdrawsTheBondThroughTheLedger() public {
        uint256 id = _failed();
        uint256 contractBefore = token.balanceOf(address(t));
        vm.prank(creator);
        t.reclaimBond(id);
        assertEq(token.balanceOf(address(t)), contractBefore, "only the ledger moved");
        uint256 before = token.balanceOf(creator);
        vm.prank(creator);
        t.withdraw(creator);
        assertEq(token.balanceOf(creator), before + BOND);
    }

    function test_AUTH3_aBlockedCreatorStillGetsTheBondRecordedAndNoOneElseIsAffected() public {
        uint256 id = _failed();
        token.setBlacklisted(creator, true);
        vm.prank(creator);
        t.reclaimBond(id);
        assertEq(t.owed(creator), BOND);
        vm.prank(creator);
        vm.expectRevert(Tributary.TokenTransferFailed.selector);
        t.withdraw(creator);
        assertEq(_exit(alice, id), 100 * ONE, "the backer's refund is unaffected");
    }

    // ------------------------------------------------------------------ exits in an abandoned campaign
    function test_SAFE5_everyLiveBackerCanLeaveAnAbandonedCampaignInAnyOrder() public {
        uint256 id = _active(G, 400 * ONE, 300 * ONE);
        release(id);
        _abandon(id);
        uint256 snap = vm.snapshotState();
        uint256[3][6] memory perms = [
            [uint256(0), 1, 2],
            [uint256(0), 2, 1],
            [uint256(1), 0, 2],
            [uint256(1), 2, 0],
            [uint256(2), 0, 1],
            [uint256(2), 1, 0]
        ];
        address[3] memory who = [alice, bob, carol];
        for (uint256 p = 0; p < 6; p++) {
            for (uint256 s = 0; s < 3; s++) {
                vm.prank(who[perms[p][s]]);
                t.exit(id);
            }
            assertEq(t.campaign(id).locked, 0);
            assertEq(t.campaign(id).bondHeld, 0);
            vm.revertToState(snap);
        }
    }

    function test_SAFE5_aBlockOnAnAbandonedCampaignsBackerStopsOnlyTheirWithdrawal() public {
        uint256 id = _active(G, 400 * ONE, 300 * ONE);
        _abandon(id);
        token.setBlacklisted(alice, true);
        assertEq(_exit(alice, id), 420 * ONE);
        vm.prank(alice);
        vm.expectRevert(Tributary.TokenTransferFailed.selector);
        t.withdraw(alice);
        assertEq(_exit(bob, id), 315 * ONE);
    }

    // ------------------------------------------------------------------ a constructor rule found while building C6
    function test_SAFE8_theIdleLimitMustExceedTheLongestChallengeWindow() public {
        Tributary.Params memory p = floorParams();
        p.challengeHigh = p.idleLimit; // equal is not enough: a prompt creator could be abandoned mid-window
        vm.expectRevert(
            abi.encodeWithSelector(Tributary.InvalidParameterRange.selector, bytes32("idleLimit"))
        );
        new Tributary(IERC20Min(address(token)), auditor, p);

        p.idleLimit = p.challengeHigh + 1; // one second longer is enough
        new Tributary(IERC20Min(address(token)), auditor, p);
    }

    // ------------------------------------------------------------------ fuzz
    struct Scenario {
        uint256 id;
        uint256 goal;
        uint256 bond;
        uint256 releases;
        uint256 cum; // cumulative basis points released to the creator
        uint256[3] stakes;
    }

    function _scenario(uint256 goalSeed, uint256 aSeed, uint256 bSeed, uint8 releasesSeed)
        internal
        returns (Scenario memory sc)
    {
        uint256 min = t.minContribution();
        sc.goal = bound(goalSeed, t.minGoal(), 100_000 * ONE);
        uint256 a = bound(aSeed, min, sc.goal - 2 * min);
        uint256 b = bound(bSeed, min, sc.goal - a - min);
        sc.stakes = [a, b, sc.goal - a - b];
        sc.id = _active(sc.goal, a, b);
        sc.bond = t.campaign(sc.id).bond;
        sc.releases = bound(releasesSeed, 0, 3);
        for (uint256 i = 0; i < sc.releases; i++) {
            release(sc.id);
        }
        sc.cum = sc.releases == 0 ? 0 : t.schedule(Tributary.Tier.High)[sc.releases - 1];
        _abandon(sc.id);
    }

    function _who(uint256 i) internal view returns (address) {
        return i == 0 ? alice : (i == 1 ? bob : carol);
    }

    function _exitAll(Scenario memory sc, uint256[3] memory order)
        internal
        returns (uint256 bondPaid)
    {
        for (uint256 step = 0; step < 3; step++) {
            uint256 i = order[step];
            uint256 paid = _exit(_who(i), sc.id);
            uint256 ideal = (sc.stakes[i] * (BPS - sc.cum)) / BPS;
            assertGe(paid, ideal, "a backer never gets less than the refund share");
            if (step < 2) bondPaid += paid - ideal;
        }
    }

    function testFuzz_SAFE4_ACC3_anAbandonedCampaignConservesEveryTokenIncludingTheBond(
        uint256 goalSeed,
        uint256 aSeed,
        uint256 bSeed,
        uint8 releasesSeed,
        uint256 orderSeed
    ) public {
        Scenario memory sc = _scenario(goalSeed, aSeed, bSeed, releasesSeed);
        uint256 bondPaid = _exitAll(sc, _perm(orderSeed));
        Tributary.Campaign memory c = t.campaign(sc.id);
        assertEq(c.locked, 0);
        assertEq(c.bondHeld, 0, "the bond was fully distributed");
        uint256 backersPaid = t.owed(alice) + t.owed(bob) + t.owed(carol);
        assertEq(
            backersPaid + t.owed(creator),
            sc.goal + sc.bond,
            "every token of stakes and bond is accounted for"
        );
        assertLe(
            t.owed(creator) * BPS,
            sc.goal * sc.cum + (sc.releases + 1) * BPS,
            "the creator got only its releases"
        );
        assertLe(bondPaid, sc.bond);
    }

    function _perm(uint256 seed) internal pure returns (uint256[3] memory) {
        uint256[3][6] memory perms = [
            [uint256(0), 1, 2],
            [uint256(0), 2, 1],
            [uint256(1), 0, 2],
            [uint256(1), 2, 0],
            [uint256(2), 0, 1],
            [uint256(2), 1, 0]
        ];
        return perms[seed % 6];
    }
}
