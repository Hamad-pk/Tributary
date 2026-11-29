// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Base} from "./Base.t.sol";
import {Tributary} from "../src/Tributary.sol";

/// Increment C4: exits and refunds, pro-rata maths, dust, one exit per backer.
contract C4Test is Base {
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

    function _exit(address who, uint256 id) internal returns (uint256 paid) {
        uint256 before = t.owed(who);
        vm.prank(who);
        t.exit(id);
        paid = t.owed(who) - before;
    }

    /// Three backers fund `goal` exactly, and the campaign is finalized Active (High tier: five tranches).
    function _active(uint256 goal, uint256 a, uint256 b) internal returns (uint256 id) {
        id = openCampaign(goal);
        _fund(alice, id, a);
        _fund(bob, id, b);
        _fund(carol, id, goal - a - b);
        t.finalize(id);
        assertEq(uint8(t.campaign(id).state), uint8(Tributary.State.Active));
    }

    /// Two backers fund less than the goal and the deadline passes: Failed.
    function _failed(uint256 a, uint256 b) internal returns (uint256 id) {
        id = openCampaign(G);
        _fund(alice, id, a);
        _fund(bob, id, b);
        vm.warp(t.campaign(id).deadline);
        t.finalize(id);
        assertEq(uint8(t.campaign(id).state), uint8(Tributary.State.Failed));
    }

    // ------------------------------------------------------------------ refunds and one exit per backer
    function test_ACC4_aFailedCampaignRefundsEachBackerInFullExactlyOnce() public {
        uint256 id = _failed(300 * ONE, 200 * ONE);
        assertEq(_exit(alice, id), 300 * ONE);
        assertEq(t.campaign(id).locked, 200 * ONE);
        assertEq(t.campaign(id).liveShares, 200 * ONE);
        assertEq(_exit(bob, id), 200 * ONE);
        assertEq(t.campaign(id).locked, 0);
        assertEq(t.campaign(id).liveShares, 0);
        assertEq(t.totalOwed(), 500 * ONE);
    }

    function test_ACC4_anExitCannotBeRepeatedAndTheRecordRemains() public {
        uint256 id = _failed(300 * ONE, 200 * ONE);
        _exit(alice, id);
        assertTrue(t.exited(id, alice));
        assertEq(t.contributions(id, alice), 300 * ONE, "the contribution history is kept");
        vm.prank(alice);
        vm.expectRevert(Tributary.AlreadyExited.selector);
        t.exit(id);
        assertEq(t.owed(alice), 300 * ONE, "no second payout");
        assertEq(t.campaign(id).locked, 200 * ONE, "other backers' money untouched");
    }

    function test_SAFE5_exitIsOnlyAvailableOnceFundingHasClosed() public {
        vm.prank(alice);
        vm.expectRevert(Tributary.UnknownCampaign.selector);
        t.exit(1);

        uint256 pending = create(G, (G * 500) / 10_000);
        vm.prank(alice);
        vm.expectRevert(Tributary.WrongState.selector);
        t.exit(pending);

        uint256 open = openCampaign(G);
        _fund(alice, open, 10 * ONE);
        vm.prank(alice);
        vm.expectRevert(Tributary.WrongState.selector);
        t.exit(open); // contributions are committed until funding closes
        assertEq(t.owed(alice), 0);
    }

    function test_SAFE5_aCompletedCampaignHasNothingLeftToExit() public {
        uint256 id = _active(G, 400 * ONE, 300 * ONE);
        for (uint256 i = 0; i < 5; i++) {
            t.claimForTest(id);
        }
        assertEq(uint8(t.campaign(id).state), uint8(Tributary.State.Completed));
        vm.prank(alice);
        vm.expectRevert(Tributary.WrongState.selector);
        t.exit(id);
    }

    function test_AUTH6_onlyABackerCanExitAndOnlyForThemselves() public {
        uint256 id = _failed(300 * ONE, 200 * ONE);
        vm.prank(creator);
        vm.expectRevert(Tributary.NotABacker.selector);
        t.exit(id);
        vm.prank(makeAddr("stranger"));
        vm.expectRevert(Tributary.NotABacker.selector);
        t.exit(id);
        assertEq(t.totalOwed(), 0);
    }

    // ------------------------------------------------------------------ pro-rata maths
    function test_ACC2_anActiveCampaignWithNothingReleasedRefundsInFull() public {
        uint256 id = _active(G, 600 * ONE, 300 * ONE);
        assertEq(_exit(alice, id), 600 * ONE);
        assertEq(t.campaign(id).locked, 400 * ONE);
        assertEq(
            uint8(t.campaign(id).state),
            uint8(Tributary.State.Active),
            "an exit does not change the state"
        );
    }

    function test_ACC2_exitAfterReleasesIsTheExactProRataOfWhatIsStillLocked() public {
        uint256 id = _active(G, 600 * ONE, 300 * ONE); // carol 100
        t.claimForTest(id);
        t.claimForTest(id); // High tier: 20% + 20% released, 60% still locked
        assertEq(t.campaign(id).locked, 600 * ONE);
        assertEq(_exit(alice, id), 360 * ONE); // 600 * 60%
        assertEq(_exit(bob, id), 180 * ONE); // 300 * 60%
        assertEq(_exit(carol, id), 60 * ONE); // the last one out takes what is left: 100 * 60%
        assertEq(t.campaign(id).locked, 0);
        assertEq(t.owed(creator), 400 * ONE, "the creator keeps exactly what was released");
    }

    function test_ACC2_theLastBackerOutTakesTheRoundingDust() public {
        uint256 goal = 1_000_000;
        uint256 id = _active(goal, 333_333, 333_333); // carol 333_334
        t.claimForTest(id); // creator claim: 1_000_000 * 20% = 200_000; locked 800_000
        assertEq(_exit(alice, id), 266_666); // floor(333_333 * 0.8) = 266_666.4
        assertEq(_exit(bob, id), 266_666);
        // ideal for carol is floor(333_334 * 0.8) = 267_467? no: 266_667.2 -> 266_667; she gets the dust too
        assertEq(_exit(carol, id), 266_668);
        assertEq(t.campaign(id).locked, 0);
        assertEq(
            t.owed(alice) + t.owed(bob) + t.owed(carol) + t.owed(creator),
            goal,
            "every unit is accounted for"
        );
    }

    function test_ACC2_theOrderOfExitsDoesNotChangeWhatIsFairForEveryoneButTheDust() public {
        uint256 goal = 1_000_000;
        uint256 id = _active(goal, 333_333, 333_333);
        t.claimForTest(id);
        uint256 snap = vm.snapshotState();
        uint256 aFirst = _exit(alice, id);
        _exit(bob, id);
        _exit(carol, id);
        vm.revertToState(snap);
        _exit(carol, id);
        _exit(bob, id);
        uint256 aLast = _exit(alice, id);
        assertEq(aFirst, 266_666);
        assertLe(aLast - aFirst, 2, "the last exiter gets at most the dust on top");
    }

    struct Scenario {
        uint256 id;
        uint256 goal;
        uint256 claims;
        uint256 cum; // cumulative basis points released to the creator
        uint256[3] shares;
    }

    function _who(uint256 i) internal view returns (address) {
        return i == 0 ? alice : (i == 1 ? bob : carol);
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

    function _scenario(uint256 goalSeed, uint256 aSeed, uint256 bSeed, uint8 claimsSeed)
        internal
        returns (Scenario memory sc)
    {
        uint256 min = t.minContribution();
        sc.goal = bound(goalSeed, t.minGoal(), 100_000 * ONE);
        uint256 a = bound(aSeed, min, sc.goal - 2 * min);
        uint256 b = bound(bSeed, min, sc.goal - a - min);
        sc.shares = [a, b, sc.goal - a - b];
        sc.id = _active(sc.goal, a, b);
        sc.claims = bound(claimsSeed, 0, 4);
        for (uint256 i = 0; i < sc.claims; i++) {
            t.claimForTest(sc.id);
        }
        sc.cum = sc.claims == 0 ? 0 : t.schedule(Tributary.Tier.High)[sc.claims - 1];
    }

    function _checkedExit(Scenario memory sc, uint256 who, uint256 step)
        internal
        returns (uint256 paid)
    {
        uint256 ideal = (sc.shares[who] * (BPS - sc.cum)) / BPS;
        paid = _exit(_who(who), sc.id);
        Tributary.Campaign memory c = t.campaign(sc.id);
        if (step < 2) {
            assertEq(paid, ideal, "everyone but the last gets exactly the rounded-down share");
            // ACC-2: what is locked covers what the remaining backers are owed, with at most one unit of
            // dust per operation so far (releases plus exits)
            uint256 owedToLive = c.liveShares * (BPS - sc.cum);
            assertGe(c.locked * BPS, owedToLive, "ACC-2: under-locked");
            assertLe(
                c.locked * BPS - owedToLive, (sc.claims + step + 1) * BPS, "ACC-2: too much dust"
            );
        } else {
            assertGe(paid, ideal, "the last exiter never gets less than the ideal");
            assertLe(paid - ideal, sc.claims + 3, "and gets at most one unit of dust per operation");
            assertEq(c.locked, 0);
            assertEq(c.liveShares, 0);
        }
    }

    function testFuzz_ACC2_ACC3_exitsAndReleasesConserveEveryTokenWithinOneUnitPerOperation(
        uint256 goalSeed,
        uint256 aSeed,
        uint256 bSeed,
        uint8 claimsSeed,
        uint256 orderSeed
    ) public {
        Scenario memory sc = _scenario(goalSeed, aSeed, bSeed, claimsSeed);
        uint256[3] memory order = _perm(orderSeed);
        uint256 paidToBackers;
        for (uint256 step = 0; step < 3; step++) {
            paidToBackers += _checkedExit(sc, order[step], step);
        }
        // ACC-3: nothing is created or lost; the creator's releases plus all exits equal everything raised
        assertEq(paidToBackers + t.owed(creator), sc.goal, "ACC-3: tokens leaked or were created");
    }

    // ------------------------------------------------------------------ nobody can block an exit
    function test_SAFE5_ACC4_anIssuerBlockOnTheBackerStopsTheWithdrawalNotTheExit() public {
        uint256 id = _failed(300 * ONE, 200 * ONE);
        token.setBlacklisted(alice, true);
        assertEq(
            _exit(alice, id),
            300 * ONE,
            "the claim is recorded even though the token would refuse her"
        );
        vm.prank(alice);
        vm.expectRevert(Tributary.TokenTransferFailed.selector);
        t.withdraw(alice);
        vm.prank(alice);
        t.withdraw(makeAddr("alicesOtherWallet"));
        assertEq(token.balanceOf(makeAddr("alicesOtherWallet")), 300 * ONE);
    }

    function test_SAFE5_aPausedTokenDoesNotBlockExitsOnlyTheirPayout() public {
        uint256 id = _failed(300 * ONE, 200 * ONE);
        token.setPaused(true);
        assertEq(_exit(alice, id), 300 * ONE);
        assertEq(_exit(bob, id), 200 * ONE);
        token.setPaused(false);
        vm.prank(alice);
        t.withdraw(alice);
        assertEq(t.owed(alice), 0);
    }

    function test_SAFE5_everyOrderOfExitsWorksForEveryBacker() public {
        uint256 id = _active(G, 500 * ONE, 300 * ONE);
        t.claimForTest(id);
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
            vm.revertToState(snap);
        }
    }

    function test_SAFE5_theCreatorAndOthersActingCannotPreventAnExit() public {
        uint256 id = _active(G, 500 * ONE, 300 * ONE);
        // everything anyone else can do in this state: finalize again, withdraw, create other campaigns
        vm.expectRevert(Tributary.WrongState.selector);
        t.finalize(id);
        vm.prank(creator);
        vm.expectRevert(Tributary.NothingOwed.selector);
        t.withdraw(creator);
        openCampaign(G);
        vm.warp(block.timestamp + 365 days);
        assertEq(_exit(alice, id), 500 * ONE);
    }

    // ------------------------------------------------------------------ ledger and state
    function test_ACC1_exitMovesNoTokensAndOnlyCreditsTheLedger() public {
        uint256 id = _failed(300 * ONE, 200 * ONE);
        uint256 contractBefore = token.balanceOf(address(t));
        uint256 aliceBefore = token.balanceOf(alice);
        _exit(alice, id);
        assertEq(token.balanceOf(address(t)), contractBefore, "no token left the contract");
        assertEq(token.balanceOf(alice), aliceBefore);
        assertEq(t.owed(alice), 300 * ONE);
        assertEq(t.totalOwed(), 300 * ONE);
        assertGe(
            token.balanceOf(address(t)), t.totalOwed() + t.campaign(id).locked + t.campaign(id).bond
        );
    }

    function test_SAFE1_exitEmitsExitedAndKeepsTheState() public {
        uint256 id = _failed(300 * ONE, 200 * ONE);
        vm.expectEmit(true, true, false, true, address(t));
        emit Tributary.Exited(id, alice, 300 * ONE, 300 * ONE);
        _exit(alice, id);
        assertEq(uint8(t.campaign(id).state), uint8(Tributary.State.Failed));
        assertEq(
            t.campaign(id).raised,
            500 * ONE,
            "total raised is a historical fact and does not shrink"
        );
    }

    function test_ACC2_aBackerWhoContributedTwiceExitsOnceForTheirWholeStake() public {
        uint256 id = openCampaign(G);
        _fund(alice, id, 100 * ONE);
        _fund(alice, id, 50 * ONE);
        _fund(bob, id, 10 * ONE);
        vm.warp(t.campaign(id).deadline);
        t.finalize(id);
        assertEq(_exit(alice, id), 150 * ONE);
        vm.prank(alice);
        vm.expectRevert(Tributary.AlreadyExited.selector);
        t.exit(id);
    }
}
