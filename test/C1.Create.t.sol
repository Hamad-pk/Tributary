// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Base, TributaryHarness} from "./Base.t.sol";
import {Tributary, IERC20Min} from "../src/Tributary.sol";
import {MockTUSD8, NoReturnToken, ReentrantToken} from "./mocks/MockTUSD8.sol";

/// Increment C1: parameters, baseline tier policy, createCampaign with bond.
/// Test names embed requirement IDs (see scripts/check_traceability.py).
contract C1Test is Base {
    // ------------------------------------------------------------------ helpers
    function _bond(uint256 goal, uint256 bps) internal pure returns (uint256) {
        return (goal * bps) / 10_000;
    }

    function _tier(uint32 c, uint32 a, uint256 m, uint256 g, uint256 b)
        internal
        view
        returns (Tributary.Tier)
    {
        return t.exposedBaseline(c, a, m, g, b);
    }

    function _expectFloor(Tributary.Params memory p, bytes32 name) internal {
        vm.expectRevert(abi.encodeWithSelector(Tributary.ParameterBelowFloor.selector, name));
        new Tributary(IERC20Min(address(token)), auditor, p);
    }

    function _expectRange(Tributary.Params memory p, bytes32 name) internal {
        vm.expectRevert(abi.encodeWithSelector(Tributary.InvalidParameterRange.selector, name));
        new Tributary(IERC20Min(address(token)), auditor, p);
    }

    function _expectCeiling(Tributary.Params memory p, bytes32 name) internal {
        vm.expectRevert(abi.encodeWithSelector(Tributary.ParameterAboveCeiling.selector, name));
        new Tributary(IERC20Min(address(token)), auditor, p);
    }

    // ------------------------------------------------------------------ TIER-1: baseline policy
    uint256 internal constant G = 1_000 * ONE;

    function test_TIER1_E1_newCreatorMinimumBondIsHigh() public view {
        assertEq(uint8(_tier(0, 0, 0, G, _bond(G, 500))), uint8(Tributary.Tier.High));
    }

    function test_TIER1_E2_newCreatorTwentyPercentBondIsMedium() public view {
        assertEq(uint8(_tier(0, 0, 0, G, _bond(G, 2000))), uint8(Tributary.Tier.Medium));
    }

    function test_TIER1_E3_oneCompletedMinimumBondIsMedium() public view {
        assertEq(uint8(_tier(1, 0, G, G, _bond(G, 500))), uint8(Tributary.Tier.Medium));
    }

    function test_TIER1_E4_oneCompletedTwentyPercentBondIsLow() public view {
        assertEq(uint8(_tier(1, 0, G, G, _bond(G, 2000))), uint8(Tributary.Tier.Low));
    }

    function test_TIER1_E5_twoCompletedIsLow() public view {
        assertEq(uint8(_tier(2, 0, G, G, _bond(G, 500))), uint8(Tributary.Tier.Low));
    }

    function test_TIER1_E6_twoCompletedFourTimesLargestIsMedium() public view {
        uint256 goal = 4 * G;
        assertEq(uint8(_tier(2, 0, G, goal, _bond(goal, 500))), uint8(Tributary.Tier.Medium));
    }

    function test_TIER1_E7_oneCompletedBondAndGrowthCancelOut() public view {
        uint256 goal = 4 * G;
        assertEq(uint8(_tier(1, 0, G, goal, _bond(goal, 2000))), uint8(Tributary.Tier.Medium));
    }

    function test_TIER1_E8_anyAbandonedIsHigh() public view {
        assertEq(uint8(_tier(3, 1, G, G, _bond(G, 2000))), uint8(Tributary.Tier.High));
    }

    function test_TIER1_E9_growthLimitNeedsHistory() public view {
        uint256 goal = 100 * G;
        assertEq(uint8(_tier(0, 0, 0, goal, _bond(goal, 2000))), uint8(Tributary.Tier.Medium));
    }

    function test_TIER1_bondBoundaryAtTwentyPercent() public view {
        uint256 goal = 10_000_000; // 20% is exactly 2,000,000
        assertEq(
            uint8(_tier(1, 0, goal, goal, 1_999_999)),
            uint8(Tributary.Tier.Medium),
            "just below 20%"
        );
        assertEq(
            uint8(_tier(1, 0, goal, goal, 2_000_000)), uint8(Tributary.Tier.Low), "exactly 20%"
        );
    }

    function test_TIER1_growthLimitBoundaryAtThreeTimesLargest() public view {
        uint256 m = 1_000_000;
        uint256 bond = 3_000_000; // 100% of the goal: always improves
        assertEq(
            uint8(_tier(1, 0, m, 3 * m, bond)), uint8(Tributary.Tier.Low), "exactly 3x is allowed"
        );
        assertEq(
            uint8(_tier(1, 0, m, 3 * m + 1, bond + 1)),
            uint8(Tributary.Tier.Medium),
            "3x plus 1 is worsened"
        );
    }

    function test_TIER1_viewReadsCreatorHistory() public {
        t.setHistory(creator, 2, 0, G);
        assertEq(uint8(t.baselineTier(creator, G, _bond(G, 500))), uint8(Tributary.Tier.Low));
        assertEq(
            uint8(t.baselineTier(makeAddr("stranger"), G, _bond(G, 500))),
            uint8(Tributary.Tier.High)
        );
        t.setHistory(creator, 2, 1, G);
        assertEq(uint8(t.baselineTier(creator, G, _bond(G, 500))), uint8(Tributary.Tier.High));
    }

    function test_TIER1_createCampaignStoresTheBaselineFromHistory() public {
        t.setHistory(creator, 1, 0, G);
        uint256 id = create(G, _bond(G, 2000));
        assertEq(uint8(t.campaign(id).baselineTier), uint8(Tributary.Tier.Low));
        uint256 id2 = create(4 * G, _bond(4 * G, 2000)); // growth limit worsens Low to Medium
        assertEq(uint8(t.campaign(id2).baselineTier), uint8(Tributary.Tier.Medium));
    }

    function testFuzz_TIER1_abandonedAlwaysHigh(uint32 c, uint32 a, uint256 m, uint256 g, uint256 b)
        public
        view
    {
        a = uint32(bound(a, 1, type(uint32).max));
        m = bound(m, 0, 1e30);
        g = bound(g, 1, 1e30);
        b = bound(b, 0, g);
        assertEq(uint8(_tier(c, a, m, g, b)), uint8(Tributary.Tier.High));
    }

    function testFuzz_TIER1_moreBondNeverWorse(
        uint32 c,
        uint256 m,
        uint256 g,
        uint256 b1,
        uint256 b2
    ) public view {
        m = bound(m, 0, 1e30);
        g = bound(g, 1, 1e30);
        b1 = bound(b1, 0, g);
        b2 = bound(b2, b1, g);
        assertLe(uint8(_tier(c, 0, m, g, b2)), uint8(_tier(c, 0, m, g, b1)));
    }

    function testFuzz_TIER1_moreCompletedNeverWorse(
        uint32 c1,
        uint32 c2,
        uint256 m,
        uint256 g,
        uint256 b
    ) public view {
        m = bound(m, 0, 1e30);
        g = bound(g, 1, 1e30);
        b = bound(b, 0, g);
        c2 = uint32(bound(c2, c1, type(uint32).max));
        assertLe(uint8(_tier(c2, 0, m, g, b)), uint8(_tier(c1, 0, m, g, b)));
    }

    // ------------------------------------------------------------------ TIER-5: schedules
    function test_TIER5_scheduleValuesAreExact() public view {
        uint16[] memory low = t.schedule(Tributary.Tier.Low);
        uint16[] memory med = t.schedule(Tributary.Tier.Medium);
        uint16[] memory high = t.schedule(Tributary.Tier.High);
        assertEq(low.length, 3);
        assertEq(med.length, 4);
        assertEq(high.length, 5);
        assertEq(low[0], 4000);
        assertEq(low[1], 7000);
        assertEq(med[0], 2500);
        assertEq(med[3], 10_000);
        assertEq(high[0], 2000);
        assertEq(high[3], 8000);
    }

    function test_TIER5_everyFirstReleaseAtMostFortyPercentAndSchedulesAreStrictlyIncreasing()
        public
        view
    {
        for (uint8 i = 0; i < 3; i++) {
            uint16[] memory s = t.schedule(Tributary.Tier(i));
            assertLe(s[0], 4000, "first release above the 40% cap");
            assertEq(s[s.length - 1], 10_000, "schedule must end at 100%");
            for (uint256 k = 1; k < s.length; k++) {
                assertGt(s[k], s[k - 1], "schedule must be strictly increasing");
            }
        }
    }

    function test_TIER5_riskierTiersReleaseMoreSlowlyAtEveryStep() public view {
        uint16[] memory low = t.schedule(Tributary.Tier.Low);
        uint16[] memory med = t.schedule(Tributary.Tier.Medium);
        uint16[] memory high = t.schedule(Tributary.Tier.High);
        assertLe(high[0], med[0]);
        assertLe(med[0], low[0]);
        assertGe(high.length, med.length);
        assertGe(med.length, low.length);
    }

    // ------------------------------------------------------------------ SAFE-8: constructor floors
    function test_SAFE8_floorsAreAcceptedExactlyAtTheFloor() public {
        Tributary x = new Tributary(IERC20Min(address(token)), auditor, floorParams());
        assertEq(x.reportWindow(), 30);
        assertEq(x.minDuration(), 60);
        assertEq(x.idleLimit(), 120);
        assertEq(x.challengeLow(), 30);
        assertEq(x.minGoal(), 100_000);
        assertEq(x.historyMinBackers(), 2);
    }

    function test_SAFE8_reportWindowBelowFloorReverts() public {
        Tributary.Params memory p = floorParams();
        p.reportWindow = 29;
        _expectFloor(p, "reportWindow");
    }

    function test_SAFE8_challengeWindowsBelowFloorRevert() public {
        Tributary.Params memory p = floorParams();
        p.challengeLow = 29;
        _expectFloor(p, "challengeLow");
        p = floorParams();
        p.challengeMedium = 29;
        _expectFloor(p, "challengeMedium");
        p = floorParams();
        p.challengeHigh = 29;
        _expectFloor(p, "challengeHigh");
    }

    function test_SAFE8_minDurationBelowFloorReverts() public {
        Tributary.Params memory p = floorParams();
        p.minDuration = 59;
        _expectFloor(p, "minDuration");
    }

    function test_SAFE8_idleLimitBelowFloorReverts() public {
        Tributary.Params memory p = floorParams();
        p.idleLimit = 119;
        _expectFloor(p, "idleLimit");
    }

    function test_SAFE8_minGoalBelowFloorReverts() public {
        Tributary.Params memory p = floorParams();
        p.minGoal = 99_999;
        _expectFloor(p, "minGoal");
    }

    function test_SAFE8_minContributionZeroReverts() public {
        Tributary.Params memory p = floorParams();
        p.minContribution = 0;
        _expectFloor(p, "minContribution");
    }

    function test_SAFE8_historyThresholdsBelowFloorRevert() public {
        Tributary.Params memory p = floorParams();
        p.historyMinRaised = 99_999;
        _expectFloor(p, "historyMinRaised");
        p = floorParams();
        p.historyMinBackers = 1;
        _expectFloor(p, "historyMinBackers");
    }

    function test_SAFE8_zeroWindowsAreRejectedNotJustSmallOnes() public {
        Tributary.Params memory p = floorParams();
        p.reportWindow = 0;
        p.challengeLow = 0;
        p.challengeMedium = 0;
        p.challengeHigh = 0;
        _expectFloor(p, "reportWindow");
    }

    function test_SAFE8_inconsistentRangesRevert() public {
        Tributary.Params memory p = productionParams();
        p.maxDuration = p.minDuration - 1;
        _expectRange(p, "maxDuration");

        p = productionParams();
        p.maxGoal = p.minGoal - 1;
        _expectRange(p, "maxGoal");

        p = productionParams();
        p.maxGoal = uint256(type(uint128).max) + 1;
        _expectRange(p, "maxGoal");

        p = productionParams();
        p.minContribution = p.minGoal + 1;
        _expectRange(p, "minContribution");
    }

    function test_SAFE8_riskierTiersCannotGetShorterChallengeWindows() public {
        Tributary.Params memory p = productionParams();
        p.challengeMedium = p.challengeLow - 1;
        _expectRange(p, "challengeWindows");

        p = productionParams();
        p.challengeHigh = p.challengeMedium - 1;
        _expectRange(p, "challengeWindows");
    }

    function test_SAFE8_tokenWithoutCodeIsRejected() public {
        vm.expectRevert(Tributary.TokenHasNoCode.selector);
        new Tributary(IERC20Min(address(0xdead)), auditor, productionParams());
    }

    function test_SAFE8_challengeWindowViewMatchesParameters() public view {
        assertEq(t.challengeWindow(Tributary.Tier.Low), 2 days);
        assertEq(t.challengeWindow(Tributary.Tier.Medium), 4 days);
        assertEq(t.challengeWindow(Tributary.Tier.High), 7 days);
    }

    function test_SAFE11_timeParameterCeilingsAreAcceptedExactlyAtTheCeiling() public {
        Tributary.Params memory p = productionParams();
        p.reportWindow = 1 days;
        p.minDuration = 60 days;
        p.maxDuration = 60 days;
        p.idleLimit = 30 days;
        p.challengeLow = 7 days;
        p.challengeMedium = 7 days;
        p.challengeHigh = 7 days;
        Tributary x = new Tributary(IERC20Min(address(token)), auditor, p);
        assertEq(x.reportWindow(), 1 days);
        assertEq(x.minDuration(), 60 days);
        assertEq(x.maxDuration(), 60 days);
        assertEq(x.idleLimit(), 30 days);
        assertEq(x.challengeHigh(), 7 days);
    }

    function test_SAFE11_eachTimeParameterAboveItsCeilingReverts() public {
        Tributary.Params memory p = productionParams();
        p.reportWindow = 1 days + 1;
        _expectCeiling(p, "reportWindow");
        p = productionParams();
        p.minDuration = 60 days + 1;
        _expectCeiling(p, "minDuration");
        p = productionParams();
        p.maxDuration = 60 days + 1;
        _expectCeiling(p, "maxDuration");
        p = productionParams();
        p.idleLimit = 30 days + 1;
        _expectCeiling(p, "idleLimit");
        p = productionParams();
        p.challengeLow = 7 days + 1;
        _expectCeiling(p, "challengeLow");
        p = productionParams();
        p.challengeMedium = 7 days + 1;
        _expectCeiling(p, "challengeMedium");
        p = productionParams();
        p.challengeHigh = 7 days + 1;
        _expectCeiling(p, "challengeHigh");
    }

    function test_SAFE11_createRejectsReportDeadlineOutsideUint64BeforePullingBond() public {
        uint256 bond = _bond(G, 500);
        vm.warp(uint256(type(uint64).max) - t.reportWindow() + 1);
        uint256 creatorBefore = token.balanceOf(creator);
        vm.prank(creator);
        vm.expectRevert(Tributary.TimestampOutOfRange.selector);
        t.createCampaign(G, 7 days, bond, keccak256("edge timestamp"));
        assertEq(token.balanceOf(creator), creatorBefore);
        assertEq(t.campaignCount(), 0);
    }

    function test_SAFE11_maximumDurationOpensWithARepresentableDeadline() public {
        uint256 bond = _bond(G, 500);
        uint64 maximumDuration = t.maxDuration();
        vm.prank(creator);
        uint256 id = t.createCampaign(G, maximumDuration, bond, keccak256("maximum duration"));
        vm.warp(t.campaign(id).reportDeadline + 1);
        t.openWithoutReport(id);
        assertEq(t.campaign(id).deadline, block.timestamp + 60 days);
    }

    function test_SAFE11_openRejectsFundingDeadlineOutsideUint64InsteadOfTruncating() public {
        uint256 id = create(G, _bond(G, 500));
        uint64 duration = t.campaign(id).duration;
        vm.warp(uint256(type(uint64).max) - duration + 1);
        vm.expectRevert(Tributary.TimestampOutOfRange.selector);
        t.openWithoutReport(id);
        assertEq(uint8(t.campaign(id).state), uint8(Tributary.State.PendingReport));
        assertEq(t.campaign(id).bondHeld, t.campaign(id).bond);
    }

    // ------------------------------------------------------------------ SAFE-9: creation bounds
    function test_SAFE9_goalBoundsAreInclusive() public {
        uint256 minG = t.minGoal();
        uint256 maxG = t.maxGoal();
        create(minG, _bond(minG, 500) + 1);
        create(maxG, _bond(maxG, 500));

        vm.startPrank(creator);
        vm.expectRevert(Tributary.GoalOutOfBounds.selector);
        t.createCampaign(minG - 1, 7 days, minG, keccak256("x"));
        vm.expectRevert(Tributary.GoalOutOfBounds.selector);
        t.createCampaign(maxG + 1, 7 days, maxG, keccak256("x"));
        vm.stopPrank();
    }

    function test_SAFE9_durationBoundsAreInclusive() public {
        uint64 minD = t.minDuration();
        uint64 maxD = t.maxDuration();
        vm.startPrank(creator);
        t.createCampaign(G, minD, _bond(G, 500), keccak256("x"));
        t.createCampaign(G, maxD, _bond(G, 500), keccak256("x"));
        vm.expectRevert(Tributary.DurationOutOfBounds.selector);
        t.createCampaign(G, minD - 1, _bond(G, 500), keccak256("x"));
        vm.expectRevert(Tributary.DurationOutOfBounds.selector);
        t.createCampaign(G, maxD + 1, _bond(G, 500), keccak256("x"));
        vm.stopPrank();
    }

    function test_SAFE9_zeroContentHashReverts() public {
        vm.prank(creator);
        vm.expectRevert(Tributary.EmptyContentHash.selector);
        t.createCampaign(G, 7 days, _bond(G, 500), bytes32(0));
    }

    function test_SAFE9_bondBelowFivePercentReverts() public {
        vm.startPrank(creator);
        vm.expectRevert(Tributary.BondTooLow.selector);
        t.createCampaign(G, 7 days, _bond(G, 500) - 1, keccak256("x"));
        vm.expectRevert(Tributary.BondTooLow.selector);
        t.createCampaign(G, 7 days, 0, keccak256("x"));
        t.createCampaign(G, 7 days, _bond(G, 500), keccak256("x")); // exactly 5% is fine
        vm.stopPrank();
    }

    function test_SAFE9_bondFloorNeverRoundsInTheCreatorsFavour() public {
        uint256 goal = 1_000_001; // 5% is 50,000.05, so 50,000 is below the floor
        vm.startPrank(creator);
        vm.expectRevert(Tributary.BondTooLow.selector);
        t.createCampaign(goal, 7 days, 50_000, keccak256("x"));
        t.createCampaign(goal, 7 days, 50_001, keccak256("x"));
        vm.stopPrank();
    }

    function test_SAFE9_bondAboveGoalReverts() public {
        vm.startPrank(creator);
        vm.expectRevert(Tributary.BondAboveGoal.selector);
        t.createCampaign(G, 7 days, G + 1, keccak256("x"));
        t.createCampaign(G, 7 days, G, keccak256("x")); // a bond equal to the goal is allowed
        vm.stopPrank();
    }

    function testFuzz_SAFE9_createSucceedsExactlyWhenAllBoundsHold(
        uint256 goal,
        uint64 duration,
        uint256 bond
    ) public {
        goal = bound(goal, 0, 200_000 * ONE);
        bond = bound(bond, 0, 300_000 * ONE);
        duration = uint64(bound(duration, 0, 120 days));
        bool ok = goal >= t.minGoal() && goal <= t.maxGoal() && duration >= t.minDuration()
            && duration <= t.maxDuration() && bond <= goal && bond * 10_000 >= goal * 500;
        vm.prank(creator);
        try t.createCampaign(goal, duration, bond, keccak256("x")) {
            assertTrue(ok, "created although a bound was violated");
        } catch {
            assertFalse(ok, "rejected although every bound held");
        }
    }

    // ------------------------------------------------------------------ SAFE-1: creation state
    function test_SAFE1_createStartsInPendingReportWithDeadline() public {
        uint256 bond = _bond(G, 500);
        uint256 id = create(G, bond);
        Tributary.Campaign memory c = t.campaign(id);
        assertEq(id, 1);
        assertEq(c.creator, creator);
        assertEq(uint8(c.state), uint8(Tributary.State.PendingReport));
        assertEq(c.goal, G);
        assertEq(c.bond, bond);
        assertEq(c.duration, 7 days);
        assertEq(c.contentHash, keccak256("campaign text"));
        assertEq(c.createdAt, block.timestamp);
        assertEq(c.reportDeadline, block.timestamp + t.reportWindow());
    }

    function test_SAFE1_idsIncrementFromOneAndUnknownIdsHaveNoState() public {
        assertEq(uint8(t.campaign(1).state), uint8(Tributary.State.None));
        assertEq(create(G, _bond(G, 500)), 1);
        assertEq(create(G, _bond(G, 500)), 2);
        assertEq(t.campaignCount(), 2);
        assertEq(uint8(t.campaign(3).state), uint8(Tributary.State.None));
        assertEq(uint8(t.campaign(0).state), uint8(Tributary.State.None));
    }

    function test_SAFE1_createEmitsCampaignCreated() public {
        uint256 bond = _bond(G, 500);
        vm.expectEmit(true, true, false, true, address(t));
        emit Tributary.CampaignCreated(
            1,
            creator,
            G,
            7 days,
            bond,
            keccak256("campaign text"),
            Tributary.Tier.High,
            uint64(block.timestamp + 1 days)
        );
        create(G, bond);
    }

    // ------------------------------------------------------------------ ACC-6: strict receipt of the bond
    function test_ACC6_exactReceiptHoldsTheBond() public {
        uint256 bond = _bond(G, 500);
        uint256 before = token.balanceOf(creator);
        create(G, bond);
        assertEq(token.balanceOf(address(t)), bond);
        assertEq(token.balanceOf(creator), before - bond);
    }

    function test_ACC6_feeOnTransferTokenReverts() public {
        token.setFeeBps(100); // receiver gets 1% less than requested
        vm.prank(creator);
        vm.expectRevert(Tributary.UnexpectedTransferAmount.selector);
        t.createCampaign(G, 7 days, _bond(G, 500), keccak256("x"));
        assertEq(t.campaignCount(), 0, "failed creation must leave no campaign");
    }

    function test_ACC6_tokenReturningFalseReverts() public {
        token.setReturnFalse(true);
        vm.prank(creator);
        vm.expectRevert(Tributary.TokenTransferFailed.selector);
        t.createCampaign(G, 7 days, _bond(G, 500), keccak256("x"));
    }

    function test_ACC6_tokenThatLiesAboutTransferringReverts() public {
        token.setLying(true); // returns true but moves nothing
        vm.prank(creator);
        vm.expectRevert(Tributary.UnexpectedTransferAmount.selector);
        t.createCampaign(G, 7 days, _bond(G, 500), keccak256("x"));
    }

    function test_ACC6_missingAllowanceReverts() public {
        address other = makeAddr("other");
        token.mint(other, 100 * ONE);
        vm.prank(other);
        vm.expectRevert(Tributary.TokenTransferFailed.selector);
        t.createCampaign(G, 7 days, _bond(G, 500), keccak256("x"));
    }

    function test_ACC6_tokenReturningNothingButMovingTheAmountWorks() public {
        NoReturnToken nr = new NoReturnToken();
        Tributary x = new Tributary(IERC20Min(address(nr)), auditor, productionParams());
        nr.mint(creator, 100 * ONE);
        vm.startPrank(creator);
        nr.approve(address(x), type(uint256).max);
        x.createCampaign(G, 7 days, _bond(G, 500), keccak256("x"));
        vm.stopPrank();
        assertEq(nr.balanceOf(address(x)), _bond(G, 500));
    }

    function test_ACC6_donatedTokensDoNotChangeTheReceiptCheck() public {
        token.mint(address(t), 777); // someone donates before the creator posts a bond
        uint256 bond = _bond(G, 500);
        create(G, bond);
        assertEq(t.campaign(1).bond, bond, "bond records the delta, not the balance");
        assertEq(token.balanceOf(address(t)), bond + 777);
    }

    // ------------------------------------------------------------------ THR-10: reentrancy
    function test_THR10_createCampaignReentrancyIsBlocked() public {
        ReentrantToken rt = new ReentrantToken();
        Tributary x = new Tributary(IERC20Min(address(rt)), auditor, productionParams());
        rt.mint(creator, 100 * ONE);
        rt.arm(x);
        vm.startPrank(creator);
        rt.approve(address(x), type(uint256).max);
        x.createCampaign(G, 7 days, _bond(G, 500), keccak256("x"));
        vm.stopPrank();
        assertFalse(rt.reentered(), "the nested call must not succeed");
        assertEq(
            bytes4(rt.innerRevert()), Tributary.Reentrancy.selector, "nested call must hit the lock"
        );
        assertEq(x.campaignCount(), 1);
    }
}
