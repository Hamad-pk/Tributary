// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Base} from "./Base.t.sol";
import {Tributary} from "../src/Tributary.sol";

/// Increment C5: requestRelease, claimTranche, the 40% first-release cap, history credit at completion.
contract C5Test is Base {
    uint256 internal constant G = 1_000 * ONE;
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

    function _request(uint256 id) internal {
        vm.prank(creator);
        t.requestRelease(id);
    }

    function _claim(uint256 id) internal returns (uint256 amount) {
        uint256 before = t.owed(creator);
        vm.warp(t.campaign(id).claimableAt);
        vm.prank(creator);
        t.claimTranche(id);
        amount = t.owed(creator) - before;
    }

    function _exit(address who, uint256 id) internal {
        vm.prank(who);
        t.exit(id);
    }

    /// An Active campaign at the given final tier (0 Low, 1 Medium, 2 High), funded by three backers.
    function _active(uint8 tier, uint256 a, uint256 b) internal returns (uint256 id) {
        id = createWithBaseline(tier);
        Tributary.Report memory r = reportFor(id, tier);
        t.submitReport(id, r, sign(r));
        assertEq(uint8(t.campaign(id).tier), tier);
        uint256 goal = t.campaign(id).goal;
        _fund(alice, id, a);
        _fund(bob, id, b);
        _fund(carol, id, goal - a - b);
        t.finalize(id);
    }

    // ------------------------------------------------------------------ AUTH-2
    function test_AUTH2_onlyTheCreatorCanRequestOrClaim() public {
        uint256 id = _active(2, 400 * ONE, 300 * ONE);
        address[4] memory others = [alice, makeAddr("stranger"), auditor, address(t)];
        for (uint256 i = 0; i < others.length; i++) {
            vm.prank(others[i]);
            vm.expectRevert(Tributary.NotCreator.selector);
            t.requestRelease(id);
        }
        _request(id);
        vm.warp(t.campaign(id).claimableAt);
        for (uint256 i = 0; i < others.length; i++) {
            vm.prank(others[i]);
            vm.expectRevert(Tributary.NotCreator.selector);
            t.claimTranche(id);
        }
        assertEq(t.owed(creator), 0, "nothing was paid to or by anyone else");
    }

    // ------------------------------------------------------------------ TIER-5 / SAFE-3: schedules and the cap
    function test_TIER5_SAFE3_theFirstTrancheIsNeverMoreThanFortyPercentOnAnyTier() public {
        uint16[3] memory firstBps = [4000, 2500, 2000];
        for (uint8 tier = 0; tier < 3; tier++) {
            uint256 id = _active(tier, 400 * ONE, 300 * ONE);
            _request(id);
            uint256 amount = _claim(id);
            assertEq(amount, (G * firstBps[tier]) / BPS, "first tranche follows the tier");
            assertLe(amount * BPS, G * 4000, "and never exceeds 40% of what was raised");
        }
    }

    function test_SAFE3_everyTierPaysEverythingOutInTheScheduledSteps() public {
        uint256[3] memory steps = [uint256(3), 4, 5];
        for (uint8 tier = 0; tier < 3; tier++) {
            uint256 id = _active(tier, 400 * ONE, 300 * ONE);
            uint16[] memory sch = t.schedule(Tributary.Tier(tier));
            uint256 total;
            for (uint256 k = 0; k < steps[tier]; k++) {
                _request(id);
                uint256 amount = _claim(id);
                uint256 previous = k == 0 ? 0 : sch[k - 1];
                if (k < steps[tier] - 1) assertEq(amount, (G * (sch[k] - previous)) / BPS);
                total += amount;
            }
            Tributary.Campaign memory c = t.campaign(id);
            assertEq(total, G, "the creator receives exactly what was raised");
            assertEq(c.locked, 0);
            assertEq(uint8(c.state), uint8(Tributary.State.Completed));
            assertEq(c.tranchesClaimed, steps[tier]);
        }
    }

    function test_SAFE3_theLastTrancheSweepsTheRoundingDustSoNothingIsStranded() public {
        // 1,000,003 units do not divide evenly into five 20% tranches: each floors, and the dust must still end up
        // with the creator at the end, not locked forever
        uint256 goal = 1_000_003;
        uint256 id = openCampaign(goal);
        _fund(alice, id, 333_334);
        _fund(bob, id, 333_334);
        _fund(carol, id, 333_335);
        t.finalize(id);
        uint256 total;
        for (uint256 k = 0; k < 5; k++) {
            _request(id);
            uint256 amount = _claim(id);
            if (k < 4) {
                assertEq(amount, (goal * 2000) / BPS, "each early tranche is the rounded-down 20%");
            }
            total += amount;
        }
        assertEq(total, goal, "the creator receives every unit raised");
        assertEq(t.campaign(id).locked, 0, "and nothing is left behind");
        assertGt(
            total - 4 * ((goal * 2000) / BPS),
            (goal * 2000) / BPS - 1,
            "the final tranche carried the dust"
        );
    }

    function test_SAFE3_aClaimUsesTheBackersWhoAreStillInNotTheOriginalTotal() public {
        uint256 id = _active(2, 400 * ONE, 300 * ONE); // carol 300; High tier: 20% first
        _request(id);
        _exit(alice, id); // alice leaves during the challenge window
        assertEq(
            t.nextRelease(id), (600 * ONE * 2000) / BPS, "the preview already reflects the exit"
        );
        assertEq(_claim(id), 120 * ONE, "20% of the 600 still in, not of the original 1000");
    }

    function test_SAFE3_exitsAfterAReleaseKeepTheCreatorsEarlierPaymentIntact() public {
        uint256 id = _active(2, 400 * ONE, 300 * ONE);
        _request(id);
        assertEq(_claim(id), 200 * ONE);
        _exit(alice, id); // alice leaves with 80% of her 400
        _exit(bob, id);
        assertEq(t.owed(alice), 320 * ONE);
        assertEq(t.owed(bob), 240 * ONE);
        assertEq(t.owed(creator), 200 * ONE);
        _request(id);
        assertEq(_claim(id), (300 * ONE * 2000) / BPS, "the next tranche is only about carol's 300");
    }

    // ------------------------------------------------------------------ state, windows, boundaries
    function test_SAFE1_onlyActiveCampaignsCanRequestAReleaseAndOnlyWhileBackersRemain() public {
        vm.prank(creator);
        vm.expectRevert(Tributary.UnknownCampaign.selector);
        t.requestRelease(1);

        uint256 open = openCampaign(G);
        vm.prank(creator);
        vm.expectRevert(Tributary.WrongState.selector);
        t.requestRelease(open);

        uint256 failedId = openCampaign(G);
        _fund(alice, failedId, 10 * ONE);
        vm.warp(t.campaign(failedId).deadline);
        t.finalize(failedId);
        vm.prank(creator);
        vm.expectRevert(Tributary.WrongState.selector);
        t.requestRelease(failedId);

        uint256 id = _active(2, 400 * ONE, 300 * ONE);
        _exit(alice, id);
        _exit(bob, id);
        _exit(carol, id);
        vm.prank(creator);
        vm.expectRevert(Tributary.NothingToRelease.selector);
        t.requestRelease(id);
    }

    function test_SAFE1_onlyOneReleaseCanBePendingAndAClaimNeedsARequest() public {
        uint256 id = _active(2, 400 * ONE, 300 * ONE);
        vm.prank(creator);
        vm.expectRevert(Tributary.NoReleasePending.selector);
        t.claimTranche(id);
        _request(id);
        vm.prank(creator);
        vm.expectRevert(Tributary.ReleaseAlreadyPending.selector);
        t.requestRelease(id);
        _claim(id);
        vm.prank(creator);
        vm.expectRevert(Tributary.NoReleasePending.selector);
        t.claimTranche(id);
    }

    function test_SAFE6_theChallengeWindowBoundaryIsInclusiveAndFollowsTheTier() public {
        uint64[3] memory windows = [t.challengeLow(), t.challengeMedium(), t.challengeHigh()];
        for (uint8 tier = 0; tier < 3; tier++) {
            uint256 id = _active(tier, 400 * ONE, 300 * ONE);
            _request(id);
            uint64 claimableAt = t.campaign(id).claimableAt;
            assertEq(claimableAt, block.timestamp + windows[tier], "window comes from the tier");
            vm.warp(claimableAt - 1);
            vm.prank(creator);
            vm.expectRevert(Tributary.ReleaseWindowOpen.selector);
            t.claimTranche(id);
            vm.warp(claimableAt);
            vm.prank(creator);
            t.claimTranche(id); // the first second it is allowed
        }
    }

    function test_SAFE1_requestAndClaimMoveTheProgressClockAndEmitEvents() public {
        uint256 id = _active(2, 400 * ONE, 300 * ONE);
        vm.warp(block.timestamp + 3 days);
        vm.expectEmit(true, false, false, true, address(t));
        emit Tributary.ReleaseRequested(id, 1, uint64(block.timestamp + t.challengeHigh()));
        _request(id);
        Tributary.Campaign memory c = t.campaign(id);
        assertEq(c.lastProgressAt, block.timestamp);
        assertTrue(c.releasePending);

        vm.warp(c.claimableAt);
        vm.expectEmit(true, false, false, true, address(t));
        emit Tributary.TrancheClaimed(id, 1, 200 * ONE, false);
        vm.prank(creator);
        t.claimTranche(id);
        c = t.campaign(id);
        assertEq(c.lastProgressAt, block.timestamp);
        assertFalse(c.releasePending);
        assertEq(c.claimableAt, 0);
    }

    // ------------------------------------------------------------------ ledger and tokens
    function test_ACC1_aClaimMovesNoTokensAndTheCreatorWithdrawsThroughTheLedger() public {
        uint256 id = _active(2, 400 * ONE, 300 * ONE);
        _request(id);
        uint256 contractBefore = token.balanceOf(address(t));
        uint256 claimed = _claim(id);
        assertEq(token.balanceOf(address(t)), contractBefore, "a claim only credits the ledger");
        assertEq(claimed, 200 * ONE);
        assertEq(t.campaign(id).bond, (G * 500) / 10_000, "the bond is untouched by releases");
        vm.prank(creator);
        t.withdraw(creator);
        assertEq(t.owed(creator), 0);
        assertGe(
            token.balanceOf(address(t)), t.totalOwed() + t.campaign(id).locked + t.campaign(id).bond
        );
    }

    function test_AUTH3_aBlockedCreatorStillGetsTheClaimRecordedAndCannotBlockExits() public {
        uint256 id = _active(2, 400 * ONE, 300 * ONE);
        token.setBlacklisted(creator, true);
        _request(id);
        assertEq(
            _claim(id),
            200 * ONE,
            "the claim is recorded even though the token would refuse the creator"
        );
        vm.prank(creator);
        vm.expectRevert(Tributary.TokenTransferFailed.selector);
        t.withdraw(creator);
        _exit(alice, id); // backers are unaffected
        assertEq(t.owed(alice), 320 * ONE);
    }

    function test_SAFE5_exitsStillWorkWhileAReleaseIsPending() public {
        uint256 id = _active(2, 400 * ONE, 300 * ONE);
        _request(id);
        _exit(alice, id);
        _exit(bob, id);
        assertEq(
            t.owed(alice), 400 * ONE, "nothing was released yet, so alice gets everything back"
        );
    }

    function test_SAFE3_ifEveryoneLeavesDuringTheWindowTheClaimIsRefused() public {
        uint256 id = _active(2, 400 * ONE, 300 * ONE);
        _request(id);
        _exit(alice, id);
        _exit(bob, id);
        _exit(carol, id);
        vm.warp(t.campaign(id).claimableAt);
        vm.prank(creator);
        vm.expectRevert(Tributary.NothingToRelease.selector);
        t.claimTranche(id);
        assertEq(t.owed(creator), 0);
    }

    function test_SAFE1_aCompletedCampaignCannotBeReleasedOrExitedAgain() public {
        uint256 id = _active(0, 400 * ONE, 300 * ONE);
        for (uint256 i = 0; i < 3; i++) {
            _request(id);
            _claim(id);
        }
        vm.prank(creator);
        vm.expectRevert(Tributary.WrongState.selector);
        t.requestRelease(id);
        vm.prank(alice);
        vm.expectRevert(Tributary.WrongState.selector);
        t.exit(id);
    }

    // ------------------------------------------------------------------ TIER-6: history credit
    function _complete(uint256 id) internal {
        uint256 steps = t.schedule(t.campaign(id).tier).length;
        for (uint256 i = 0; i < steps; i++) {
            _request(id);
            _claim(id);
        }
        assertEq(uint8(t.campaign(id).state), uint8(Tributary.State.Completed));
    }

    function test_TIER6_completionWithEnoughBackersAndStakeCreditsTheHistory() public {
        uint256 id = _active(2, 400 * ONE, 300 * ONE); // three backers, 1000 tUSD8 raised
        _complete(id);
        Tributary.History memory h = t.history(creator);
        assertEq(h.completed, 1);
        assertEq(h.largestCompletedGoal, G);
        assertEq(h.abandoned, 0);
    }

    function test_TIER6_theCreditChangesTheNextCampaignsBaseline() public {
        // a brand-new creator with a minimum bond is High
        assertEq(uint8(t.baselineTier(creator, G, (G * 500) / 10_000)), uint8(Tributary.Tier.High));
        uint256 id = createWithBaseline(2);
        Tributary.Report memory r = reportFor(id, 2);
        t.submitReport(id, r, sign(r));
        _fund(alice, id, 400 * ONE);
        _fund(bob, id, 300 * ONE);
        _fund(carol, id, 300 * ONE);
        t.finalize(id);
        _complete(id);
        // now one completed campaign: minimum bond gives Medium; a 20% bond gives Low; 4x the goal worsens it
        assertEq(
            uint8(t.baselineTier(creator, G, (G * 500) / 10_000)), uint8(Tributary.Tier.Medium)
        );
        assertEq(uint8(t.baselineTier(creator, G, (G * 2000) / 10_000)), uint8(Tributary.Tier.Low));
        assertEq(
            uint8(t.baselineTier(creator, 4 * G, (4 * G * 2000) / 10_000)),
            uint8(Tributary.Tier.Medium)
        );
    }

    function test_TIER6_tooFewBackersEarnsNothing() public {
        uint256 id = createWithBaseline(2);
        Tributary.Report memory r = reportFor(id, 2);
        t.submitReport(id, r, sign(r));
        _fund(alice, id, 600 * ONE);
        _fund(bob, id, 400 * ONE); // only two backers; the threshold is three
        t.finalize(id);
        _complete(id);
        assertEq(t.history(creator).completed, 0);
    }

    function test_TIER6_backersWhoLeaveDoNotCountSoWalkingAwayEarnsNothing() public {
        uint256 id = _active(2, 400 * ONE, 300 * ONE);
        _request(id);
        _claim(id);
        _exit(carol, id); // one of three leaves after the first release
        _request(id);
        _claim(id);
        _request(id);
        _claim(id);
        _request(id);
        _claim(id);
        _request(id);
        _claim(id);
        assertEq(uint8(t.campaign(id).state), uint8(Tributary.State.Completed));
        assertEq(t.history(creator).completed, 0, "only two backers stayed to the end");
    }

    function test_TIER6_tooLittleStakeStayingInEarnsNothing() public {
        uint256 goal = 1 * ONE; // 1 tUSD8 raised in total, the threshold is 5
        uint256 id = create(goal, (goal * 500) / 10_000);
        Tributary.Report memory r = reportFor(id, 2);
        t.submitReport(id, r, sign(r));
        _fund(alice, id, 400_000);
        _fund(bob, id, 300_000);
        _fund(carol, id, 300_000);
        t.finalize(id);
        _complete(id);
        assertEq(t.history(creator).completed, 0);
    }

    // ------------------------------------------------------------------ fuzz: any mix of releases and exits
    function testFuzz_ACC2_ACC3_SAFE3_anyMixOfReleasesAndExitsConservesEveryToken(
        uint256 goalSeed,
        uint256 aSeed,
        uint256 bSeed,
        uint256 plan
    ) public {
        uint256 min = t.minContribution();
        uint256 goal = bound(goalSeed, t.minGoal(), 100_000 * ONE);
        uint256 a = bound(aSeed, min, goal - 2 * min);
        uint256 b = bound(bSeed, min, goal - a - min);
        uint256 id = _fuzzCampaign(goal, a, b);
        uint256 ops;
        for (uint256 step = 0; step < 8; step++) {
            Tributary.Campaign memory c = t.campaign(id);
            if (c.state != Tributary.State.Active || c.liveShares == 0) break;
            if ((plan >> step) & 1 == 0) {
                _request(id);
                _claim(id);
            } else {
                address who = _firstLive(id);
                if (who == address(0)) break;
                _exit(who, id);
            }
            ops++;
            _checkConservation(id, ops);
        }
    }

    function _fuzzCampaign(uint256 goal, uint256 a, uint256 b) internal returns (uint256 id) {
        id = openCampaign(goal);
        _fund(alice, id, a);
        _fund(bob, id, b);
        _fund(carol, id, goal - a - b);
        t.finalize(id);
    }

    function _firstLive(uint256 id) internal view returns (address) {
        if (!t.exited(id, alice)) return alice;
        if (!t.exited(id, bob)) return bob;
        if (!t.exited(id, carol)) return carol;
        return address(0);
    }

    function _checkConservation(uint256 id, uint256 ops) internal view {
        Tributary.Campaign memory c = t.campaign(id);
        uint256 creatorPaid = t.owed(creator);
        uint256 exitPaid = t.owed(alice) + t.owed(bob) + t.owed(carol);
        // every token is either still locked or has been credited to someone, exactly
        assertEq(c.locked + creatorPaid + exitPaid, c.raised, "tokens were created or lost");
        if (c.state == Tributary.State.Completed) {
            assertEq(c.locked, 0, "a completed campaign must hold nothing");
        }
        if (c.state == Tributary.State.Active) {
            uint256 cum = c.tranchesClaimed == 0 ? 0 : t.schedule(c.tier)[c.tranchesClaimed - 1];
            // ACC-2: what is locked always covers what the backers still in are owed, with limited dust
            assertGe(c.locked * BPS, c.liveShares * (BPS - cum), "ACC-2: under-locked");
            assertLe(
                c.locked * BPS - c.liveShares * (BPS - cum), (ops + 1) * BPS, "ACC-2: too much dust"
            );
            // SAFE-3: the creator never has more than the schedule allows (plus dust)
            assertLe(
                creatorPaid * BPS, c.raised * cum + (ops + 1) * BPS, "SAFE-3: creator overpaid"
            );
        }
    }
}
