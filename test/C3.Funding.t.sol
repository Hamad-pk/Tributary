// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Base, TributaryHarness} from "./Base.t.sol";
import {Tributary, IERC20Min} from "../src/Tributary.sol";
import {MockTUSD8, HookToken} from "./mocks/MockTUSD8.sol";

/// Increment C3: contributions (approve and EIP-3009 paths), finalize, owed ledger, withdraw.
contract C3Test is Base {
    uint256 internal constant G = 1_000 * ONE;
    address internal alice;
    uint256 internal alicePk;
    address internal bob = makeAddr("bob");

    function setUp() public override {
        super.setUp();
        (alice, alicePk) = makeAddrAndKey("alice");
        fundBacker(alice, 10_000 * ONE);
        fundBacker(bob, 10_000 * ONE);
    }

    function _contribute(address who, uint256 id, uint256 amount) internal {
        vm.prank(who);
        t.contribute(id, amount);
    }

    function _auth(uint256 id, uint256 amount, bytes32 salt)
        internal
        view
        returns (Tributary.Authorization memory)
    {
        return authorizationFor(
            token, t, alicePk, alice, id, amount, salt, 0, block.timestamp + 1 hours
        );
    }

    /// Swap in a fresh deployment that uses a hook token, with creator and backers funded.
    function _useHookToken() internal returns (HookToken h) {
        h = new HookToken();
        token = h;
        t = new TributaryHarness(IERC20Min(address(h)), auditor, productionParams());
        token.mint(creator, 10_000_000 * ONE);
        vm.prank(creator);
        token.approve(address(t), type(uint256).max);
        fundBacker(alice, 10_000 * ONE);
        fundBacker(bob, 10_000 * ONE);
    }

    // ------------------------------------------------------------------ contribute: recording
    function test_SAFE1_contributeRecordsAmountsAndTheBacker() public {
        uint256 id = openCampaign(G);
        uint256 before = token.balanceOf(address(t));
        _contribute(alice, id, 100 * ONE);
        Tributary.Campaign memory c = t.campaign(id);
        assertEq(c.raised, 100 * ONE);
        assertEq(c.locked, 100 * ONE);
        assertEq(c.backerCount, 1);
        assertEq(t.contributions(id, alice), 100 * ONE);
        assertEq(token.balanceOf(address(t)), before + 100 * ONE);
    }

    function test_SAFE1_repeatContributionsAccumulateAndCountOneBacker() public {
        uint256 id = openCampaign(G);
        _contribute(alice, id, 10 * ONE);
        _contribute(alice, id, 15 * ONE);
        _contribute(bob, id, 5 * ONE);
        Tributary.Campaign memory c = t.campaign(id);
        assertEq(t.contributions(id, alice), 25 * ONE);
        assertEq(t.contributions(id, bob), 5 * ONE);
        assertEq(c.raised, 30 * ONE);
        assertEq(c.backerCount, 2, "alice counts once");
    }

    function test_SAFE1_contributeEmitsContributed() public {
        uint256 id = openCampaign(G);
        vm.expectEmit(true, true, false, true, address(t));
        emit Tributary.Contributed(id, alice, 40 * ONE, 40 * ONE);
        _contribute(alice, id, 40 * ONE);
    }

    // ------------------------------------------------------------------ SAFE-10: contribution rules
    function test_SAFE10_belowTheMinimumRevertsAndTheMinimumIsAccepted() public {
        uint256 id = openCampaign(G);
        uint256 min = t.minContribution();
        vm.prank(alice);
        vm.expectRevert(Tributary.AmountBelowMinimum.selector);
        t.contribute(id, min - 1);
        vm.prank(alice);
        vm.expectRevert(Tributary.AmountBelowMinimum.selector);
        t.contribute(id, 0);
        _contribute(alice, id, min);
        assertEq(t.campaign(id).raised, min);
    }

    function test_SAFE10_theGoalIsAHardCap() public {
        uint256 id = openCampaign(G);
        _contribute(alice, id, G - 10 * ONE);
        vm.prank(bob);
        vm.expectRevert(Tributary.GoalExceeded.selector);
        t.contribute(id, 10 * ONE + 1);
        _contribute(bob, id, 10 * ONE); // exactly the remainder
        assertEq(t.campaign(id).raised, G);
        uint256 min = t.minContribution();
        vm.prank(bob);
        vm.expectRevert(Tributary.GoalExceeded.selector);
        t.contribute(id, min);
    }

    function test_SAFE10_onlyOpenCampaignsAcceptContributions() public {
        vm.prank(alice);
        vm.expectRevert(Tributary.UnknownCampaign.selector);
        t.contribute(1, 10 * ONE);

        uint256 id = create(G, (G * 500) / 10_000); // PendingReport
        vm.prank(alice);
        vm.expectRevert(Tributary.WrongState.selector);
        t.contribute(id, 10 * ONE);

        Tributary.Report memory r = reportFor(id, 2);
        t.submitReport(id, r, sign(r));
        _contribute(alice, id, G); // fills the goal
        t.finalize(id); // Active
        vm.prank(bob);
        vm.expectRevert(Tributary.WrongState.selector);
        t.contribute(id, 10 * ONE);
    }

    function test_SAFE6_contributionDeadlineBoundaryIsExclusive() public {
        uint256 id = openCampaign(G);
        uint64 deadline = t.campaign(id).deadline;
        vm.warp(deadline - 1);
        _contribute(alice, id, 10 * ONE); // the last second that accepts money
        vm.warp(deadline);
        vm.prank(bob);
        vm.expectRevert(Tributary.FundingClosed.selector);
        t.contribute(id, 10 * ONE);
    }

    // ------------------------------------------------------------------ AUTH-5: creator blocked
    function test_AUTH5_theCreatorCannotContributeToItsOwnCampaign() public {
        uint256 id = openCampaign(G);
        vm.prank(creator);
        vm.expectRevert(Tributary.CreatorCannotContribute.selector);
        t.contribute(id, 10 * ONE);
        assertEq(t.campaign(id).raised, 0);
    }

    function test_AUTH5_theCreatorCannotContributeThroughAnAuthorizationEither() public {
        (address creatorAddr, uint256 creatorPk) = (creator, uint256(0));
        // make the creator an address we hold a key for: re-create the campaign as `alice`
        creatorAddr = alice;
        creatorPk = alicePk;
        token.mint(alice, 1_000 * ONE);
        vm.startPrank(alice);
        token.approve(address(t), type(uint256).max);
        uint256 id = t.createCampaign(G, 7 days, (G * 500) / 10_000, keccak256("alice text"));
        vm.stopPrank();
        Tributary.Report memory r = reportFor(id, 2);
        t.submitReport(id, r, sign(r));

        Tributary.Authorization memory a = authorizationFor(
            token,
            t,
            creatorPk,
            creatorAddr,
            id,
            10 * ONE,
            bytes32(uint256(1)),
            0,
            block.timestamp + 1 hours
        );
        vm.expectRevert(Tributary.CreatorCannotContribute.selector);
        t.contributeWithAuthorization(id, 10 * ONE, a);
    }

    // ------------------------------------------------------------------ ACC-6: strict receipt of contributions
    function test_ACC6_aFeeOnTransferTokenRevertsAndLeavesNoTrace() public {
        uint256 id = openCampaign(G);
        token.setFeeBps(100);
        vm.prank(alice);
        vm.expectRevert(Tributary.UnexpectedTransferAmount.selector);
        t.contribute(id, 10 * ONE);
        Tributary.Campaign memory c = t.campaign(id);
        assertEq(c.raised, 0);
        assertEq(c.locked, 0);
        assertEq(c.backerCount, 0);
        assertEq(t.contributions(id, alice), 0);
    }

    function test_ACC6_aFalseReturnAndALyingTokenBothRevert() public {
        uint256 id = openCampaign(G);
        token.setReturnFalse(true);
        vm.prank(alice);
        vm.expectRevert(Tributary.TokenTransferFailed.selector);
        t.contribute(id, 10 * ONE);
        token.setReturnFalse(false);
        token.setLying(true);
        vm.prank(alice);
        vm.expectRevert(Tributary.UnexpectedTransferAmount.selector);
        t.contribute(id, 10 * ONE);
        assertEq(t.campaign(id).raised, 0);
    }

    function test_ACC6_theAuthorizationPathChecksTheReceiptToo() public {
        uint256 id = openCampaign(G);
        token.setFeeBps(100);
        Tributary.Authorization memory a = _auth(id, 10 * ONE, bytes32(uint256(7)));
        vm.expectRevert(Tributary.UnexpectedTransferAmount.selector);
        t.contributeWithAuthorization(id, 10 * ONE, a);
        assertEq(t.campaign(id).raised, 0);
    }

    // ------------------------------------------------------------------ ACC-5: donations
    function test_ACC5_donatedTokensAreNeverCreditedToAnyone() public {
        uint256 id = openCampaign(G);
        token.mint(address(t), 777 * ONE); // a direct donation
        _contribute(alice, id, 10 * ONE);
        Tributary.Campaign memory c = t.campaign(id);
        assertEq(c.raised, 10 * ONE);
        assertEq(c.locked, 10 * ONE);
        assertEq(t.owed(alice), 0);
        assertEq(t.totalOwed(), 0);
        assertEq(t.contributions(id, alice), 10 * ONE, "recorded from the delta, not the balance");
    }

    function testFuzz_ACC1_ACC5_solvencyHoldsForAnyContributionsAndDonations(
        uint256 a1,
        uint256 a2,
        uint256 donation
    ) public {
        uint256 id = openCampaign(G);
        a1 = bound(a1, t.minContribution(), G / 2);
        a2 = bound(a2, t.minContribution(), G / 2);
        donation = bound(donation, 0, 1_000_000 * ONE);
        token.mint(address(t), donation);
        _contribute(alice, id, a1);
        _contribute(bob, id, a2);
        Tributary.Campaign memory c = t.campaign(id);
        assertEq(c.raised, a1 + a2);
        assertGe(token.balanceOf(address(t)), t.totalOwed() + c.locked + c.bond);
    }

    // ------------------------------------------------------------------ AUTH-7 / THR-15: the authorization path
    function test_AUTH7_anAuthorizationContributesAndCreditsTheSigner() public {
        uint256 id = openCampaign(G);
        Tributary.Authorization memory a = _auth(id, 50 * ONE, bytes32(uint256(1)));
        uint256 aliceBefore = token.balanceOf(alice);
        vm.prank(makeAddr("relayer")); // anyone may relay
        t.contributeWithAuthorization(id, 50 * ONE, a);
        assertEq(t.contributions(id, alice), 50 * ONE, "credited to the signer, not the relayer");
        assertEq(token.balanceOf(alice), aliceBefore - 50 * ONE);
        assertEq(t.campaign(id).backerCount, 1);
        assertEq(t.campaign(id).raised, 50 * ONE);
    }

    function test_AUTH7_THR15_aSignedAuthorizationCannotBeRedirectedToAnotherCampaign() public {
        uint256 id1 = openCampaign(G);
        uint256 id2 = openCampaign(G);
        Tributary.Authorization memory a = _auth(id1, 50 * ONE, bytes32(uint256(1)));

        vm.expectRevert(Tributary.TokenTransferFailed.selector); // the token rejects the mismatched nonce
        t.contributeWithAuthorization(id2, 50 * ONE, a);
        assertEq(t.campaign(id2).raised, 0);
        assertEq(token.balanceOf(alice), 10_000 * ONE, "nothing moved");

        t.contributeWithAuthorization(id1, 50 * ONE, a); // it still works where it was meant to
        assertEq(t.campaign(id1).raised, 50 * ONE);
    }

    function test_AUTH7_THR15_anAttackerCannotUseTheAuthorizationDirectlyOnTheToken() public {
        uint256 id = openCampaign(G);
        Tributary.Authorization memory a = _auth(id, 50 * ONE, bytes32(uint256(1)));
        bytes32 nonce = keccak256(abi.encode(id, a.salt));
        address attacker = makeAddr("attacker");

        // wrong caller: only the payee (the Tributary contract) may submit a receive authorization
        vm.prank(attacker);
        vm.expectRevert(bytes("caller must be the payee"));
        token.receiveWithAuthorization(
            alice, address(t), 50 * ONE, a.validAfter, a.validBefore, nonce, a.v, a.r, a.s
        );

        // naming himself as payee breaks the signature
        vm.prank(attacker);
        vm.expectRevert(bytes("invalid signature"));
        token.receiveWithAuthorization(
            alice, attacker, 50 * ONE, a.validAfter, a.validBefore, nonce, a.v, a.r, a.s
        );
        assertEq(token.balanceOf(attacker), 0);
    }

    function test_AUTH7_anAuthorizationCannotBeReplayed() public {
        uint256 id = openCampaign(G);
        Tributary.Authorization memory a = _auth(id, 50 * ONE, bytes32(uint256(1)));
        t.contributeWithAuthorization(id, 50 * ONE, a);
        vm.expectRevert(Tributary.TokenTransferFailed.selector);
        t.contributeWithAuthorization(id, 50 * ONE, a);
        assertEq(t.campaign(id).raised, 50 * ONE);
    }

    function test_AUTH7_theAmountMustMatchWhatWasSigned() public {
        uint256 id = openCampaign(G);
        Tributary.Authorization memory a = _auth(id, 50 * ONE, bytes32(uint256(1)));
        vm.expectRevert(Tributary.TokenTransferFailed.selector);
        t.contributeWithAuthorization(id, 60 * ONE, a);
        assertEq(t.campaign(id).raised, 0);
    }

    function test_AUTH7_expiredAndNotYetValidAuthorizationsRevert() public {
        uint256 id = openCampaign(G);
        Tributary.Authorization memory expired = authorizationFor(
            token, t, alicePk, alice, id, 10 * ONE, bytes32(uint256(2)), 0, block.timestamp + 10
        );
        vm.warp(block.timestamp + 10);
        vm.expectRevert(Tributary.TokenTransferFailed.selector);
        t.contributeWithAuthorization(id, 10 * ONE, expired);

        Tributary.Authorization memory early = authorizationFor(
            token,
            t,
            alicePk,
            alice,
            id,
            10 * ONE,
            bytes32(uint256(3)),
            block.timestamp + 100,
            block.timestamp + 1 hours
        );
        vm.expectRevert(Tributary.TokenTransferFailed.selector);
        t.contributeWithAuthorization(id, 10 * ONE, early);
        assertEq(t.campaign(id).raised, 0);
    }

    function test_AUTH7_aSignatureFromTheWrongKeyIsRejected() public {
        uint256 id = openCampaign(G);
        (, uint256 otherPk) = makeAddrAndKey("other");
        Tributary.Authorization memory a = authorizationFor(
            token,
            t,
            otherPk,
            alice,
            id,
            10 * ONE,
            bytes32(uint256(4)),
            0,
            block.timestamp + 1 hours
        );
        vm.expectRevert(Tributary.TokenTransferFailed.selector);
        t.contributeWithAuthorization(id, 10 * ONE, a);
    }

    function test_AUTH7_theAuthorizationPathEnforcesTheSameRules() public {
        uint256 id = openCampaign(G);
        uint256 belowMin = t.minContribution() - 1;
        Tributary.Authorization memory small = _auth(id, belowMin, bytes32(uint256(5)));
        vm.expectRevert(Tributary.AmountBelowMinimum.selector);
        t.contributeWithAuthorization(id, belowMin, small);

        Tributary.Authorization memory big = _auth(id, G + 1, bytes32(uint256(6)));
        vm.expectRevert(Tributary.GoalExceeded.selector);
        t.contributeWithAuthorization(id, G + 1, big);

        uint64 deadline = t.campaign(id).deadline;
        vm.warp(deadline);
        Tributary.Authorization memory late = authorizationFor(
            token, t, alicePk, alice, id, 10 * ONE, bytes32(uint256(8)), 0, deadline + 1 hours
        );
        vm.expectRevert(Tributary.FundingClosed.selector);
        t.contributeWithAuthorization(id, 10 * ONE, late);
    }

    // ------------------------------------------------------------------ finalize
    function test_SAFE1_finalizeActivatesAFullCampaignEvenBeforeTheDeadline() public {
        uint256 id = openCampaign(G);
        _contribute(alice, id, 600 * ONE);
        _contribute(bob, id, 400 * ONE);
        vm.expectEmit(true, false, false, true, address(t));
        emit Tributary.CampaignFinalized(id, Tributary.State.Active, G);
        t.finalize(id);
        Tributary.Campaign memory c = t.campaign(id);
        assertEq(uint8(c.state), uint8(Tributary.State.Active));
        assertEq(c.liveShares, G);
        assertEq(c.locked, G);
        assertEq(c.lastProgressAt, block.timestamp);
        assertLt(block.timestamp, c.deadline);
    }

    function test_SAFE6_finalizeFailsAShortCampaignExactlyAtTheDeadline() public {
        uint256 id = openCampaign(G);
        _contribute(alice, id, 300 * ONE);
        uint64 deadline = t.campaign(id).deadline;

        vm.expectRevert(Tributary.FundingStillOpen.selector);
        t.finalize(id);
        vm.warp(deadline - 1);
        vm.expectRevert(Tributary.FundingStillOpen.selector);
        t.finalize(id);

        vm.warp(deadline);
        t.finalize(id);
        Tributary.Campaign memory c = t.campaign(id);
        assertEq(uint8(c.state), uint8(Tributary.State.Failed));
        assertEq(
            c.liveShares,
            300 * ONE,
            "failed campaigns keep the backers' shares so they can be refunded"
        );
        assertEq(c.locked, 300 * ONE);
    }

    function test_SAFE6_aFullCampaignIsActiveNotFailedAfterTheDeadline() public {
        uint256 id = openCampaign(G);
        _contribute(alice, id, G);
        vm.warp(t.campaign(id).deadline + 5 days);
        t.finalize(id);
        assertEq(uint8(t.campaign(id).state), uint8(Tributary.State.Active));
    }

    function test_SAFE1_aCampaignWithNoContributionsFailsWithZeroRaised() public {
        uint256 id = openCampaign(G);
        vm.warp(t.campaign(id).deadline);
        t.finalize(id);
        assertEq(uint8(t.campaign(id).state), uint8(Tributary.State.Failed));
        assertEq(t.campaign(id).raised, 0);
    }

    function test_SAFE1_finalizeCannotRunTwiceOrOnTheWrongState() public {
        vm.expectRevert(Tributary.UnknownCampaign.selector);
        t.finalize(1);
        uint256 pending = create(G, (G * 500) / 10_000);
        vm.expectRevert(Tributary.WrongState.selector);
        t.finalize(pending);

        uint256 id = openCampaign(G);
        _contribute(alice, id, G);
        t.finalize(id);
        vm.expectRevert(Tributary.WrongState.selector);
        t.finalize(id);
    }

    function test_SAFE1_anyoneCanFinalize() public {
        uint256 id = openCampaign(G);
        _contribute(alice, id, G);
        vm.prank(makeAddr("stranger"));
        t.finalize(id);
        assertEq(uint8(t.campaign(id).state), uint8(Tributary.State.Active));
    }

    // ------------------------------------------------------------------ withdraw and the ledger
    function _credit(address who, uint256 amount) internal {
        token.mint(address(t), amount); // keep the contract solvent for the credited amount
        t.credit(who, amount);
    }

    function test_ACC1_withdrawPaysTheFullBalanceToAnyDestinationAndZeroesTheLedger() public {
        _credit(alice, 80 * ONE);
        address dest = makeAddr("dest");
        vm.expectEmit(true, true, false, true, address(t));
        emit Tributary.Withdrawn(alice, dest, 80 * ONE);
        vm.prank(alice);
        t.withdraw(dest);
        assertEq(token.balanceOf(dest), 80 * ONE);
        assertEq(t.owed(alice), 0);
        assertEq(t.totalOwed(), 0);
    }

    function test_ACC1_withdrawNeedsAnOwedBalanceAndARealDestination() public {
        vm.prank(alice);
        vm.expectRevert(Tributary.NothingOwed.selector);
        t.withdraw(alice);
        _credit(alice, 1 * ONE);
        vm.prank(alice);
        vm.expectRevert(Tributary.ZeroAddress.selector);
        t.withdraw(address(0));
        assertEq(t.owed(alice), 1 * ONE, "a failed withdrawal keeps the balance");
    }

    function test_ACC1_totalOwedTracksTheLedgerExactly() public {
        _credit(alice, 30 * ONE);
        _credit(bob, 20 * ONE);
        _credit(alice, 5 * ONE);
        assertEq(t.totalOwed(), t.owed(alice) + t.owed(bob));
        vm.prank(alice);
        t.withdraw(alice);
        assertEq(t.totalOwed(), 20 * ONE);
        assertEq(t.owed(bob), 20 * ONE);
    }

    function test_AUTH6_withdrawPaysOnlyTheCallersOwnBalance() public {
        _credit(alice, 30 * ONE);
        _credit(bob, 20 * ONE);
        uint256 bobBefore = token.balanceOf(bob);
        vm.prank(alice);
        t.withdraw(alice);
        assertEq(t.owed(bob), 20 * ONE, "bob's ledger is untouched");
        assertEq(token.balanceOf(bob), bobBefore);
        vm.prank(makeAddr("stranger"));
        vm.expectRevert(Tributary.NothingOwed.selector);
        t.withdraw(makeAddr("stranger"));
    }

    function test_ACC7_theLedgerIsZeroedBeforeTheTokenIsCalled() public {
        HookToken h = _useHookToken();
        _credit(alice, 80 * ONE);
        h.observe(alice);
        h.arm(address(t), abi.encodeCall(t.finalize, (999))); // any harmless call; we only observe the ledger
        vm.prank(alice);
        t.withdraw(alice);
        assertTrue(h.hookFired());
        assertEq(
            h.observedOwed(), 0, "owed must already be zero while the token transfer is running"
        );
    }

    function test_ACC7_THR10_aReentrantWithdrawIsBlockedAndPaysExactlyOnce() public {
        HookToken h = _useHookToken();
        _credit(alice, 80 * ONE);
        _credit(bob, 500 * ONE); // other people's money the attacker would love to reach
        h.arm(address(t), abi.encodeCall(t.withdraw, (alice)));
        uint256 aliceBefore = token.balanceOf(alice);
        vm.prank(alice);
        t.withdraw(alice);
        assertFalse(h.hookSucceeded());
        assertEq(bytes4(h.hookResult()), Tributary.Reentrancy.selector);
        assertEq(token.balanceOf(alice), aliceBefore + 80 * ONE, "paid once");
        assertEq(t.owed(bob), 500 * ONE);
    }

    function test_THR10_everyStateChangingFunctionIsLockedDuringATokenCall() public {
        bytes[11] memory attacks;
        for (uint256 i = 0; i < 11; i++) {
            HookToken h = _useHookToken();
            uint256 id = openCampaign(G);
            Tributary.Report memory r = reportFor(id, 2);
            attacks[0] = abi.encodeCall(t.finalize, (id));
            attacks[1] = abi.encodeCall(t.contribute, (id, 10 * ONE));
            attacks[2] = abi.encodeCall(t.withdraw, (alice));
            attacks[3] = abi.encodeCall(t.createCampaign, (G, 7 days, G, bytes32(uint256(1))));
            attacks[4] = abi.encodeCall(t.submitReport, (id, r, sign(r)));
            attacks[5] = abi.encodeCall(t.openWithoutReport, (id));
            attacks[6] = abi.encodeCall(t.exit, (id));
            attacks[7] = abi.encodeCall(t.requestRelease, (id));
            attacks[8] = abi.encodeCall(t.claimTranche, (id));
            attacks[9] = abi.encodeCall(t.markAbandoned, (id));
            attacks[10] = abi.encodeCall(t.reclaimBond, (id));
            h.arm(address(t), attacks[i]);
            // contribute the full goal so that finalize would genuinely succeed if it were not locked
            vm.prank(alice);
            t.contribute(id, G);
            assertTrue(h.hookFired(), "the hook must have run");
            assertFalse(h.hookSucceeded(), "a nested call must never succeed");
            assertEq(
                bytes4(h.hookResult()),
                Tributary.Reentrancy.selector,
                "and it must be the lock that stops it"
            );
            assertEq(uint8(t.campaign(id).state), uint8(Tributary.State.Open));
        }
    }


    function test_THR10_reentrantEIP3009ContributionIsBlocked() public {
        HookToken h = _useHookToken();
        uint256 id = openCampaign(G);
        Tributary.Authorization memory outer = _auth(id, 100 * ONE, bytes32(uint256(101)));
        Tributary.Authorization memory inner = _auth(id, 10 * ONE, bytes32(uint256(102)));
        uint256 aliceBefore = token.balanceOf(alice);

        h.arm(
            address(t),
            abi.encodeCall(t.contributeWithAuthorization, (id, 10 * ONE, inner))
        );
        vm.prank(makeAddr("relayer"));
        t.contributeWithAuthorization(id, 100 * ONE, outer);

        assertTrue(h.hookFired(), "the receiveWithAuthorization hook must run");
        assertFalse(h.hookSucceeded(), "nested EIP-3009 contribution must be blocked");
        assertEq(bytes4(h.hookResult()), Tributary.Reentrancy.selector);
        assertEq(t.campaign(id).raised, 100 * ONE, "only the outer contribution is recorded");
        assertEq(t.contributions(id, alice), 100 * ONE);
        assertEq(token.balanceOf(alice), aliceBefore - 100 * ONE);
    }

    function test_AUTH3_THR11_aBlockedDestinationOnlyBlocksThatCall() public {
        _credit(alice, 40 * ONE);
        _credit(bob, 60 * ONE);
        address blocked = makeAddr("blocked");
        token.setBlacklisted(blocked, true);

        vm.prank(alice);
        vm.expectRevert(Tributary.TokenTransferFailed.selector);
        t.withdraw(blocked);
        assertEq(t.owed(alice), 40 * ONE, "the failed call restored the ledger");

        vm.prank(alice);
        t.withdraw(makeAddr("clean")); // alice just chooses another destination
        assertEq(token.balanceOf(makeAddr("clean")), 40 * ONE);

        vm.prank(bob); // and bob was never affected
        t.withdraw(bob);
        assertEq(t.owed(bob), 0);
    }

    function test_AUTH3_aBlockedAccountCannotStopOthersFromWithdrawing() public {
        _credit(alice, 40 * ONE);
        _credit(bob, 60 * ONE);
        token.setBlacklisted(alice, true); // the issuer blocks alice
        vm.prank(alice);
        vm.expectRevert(Tributary.TokenTransferFailed.selector);
        t.withdraw(alice);
        vm.prank(bob);
        t.withdraw(bob);
        assertEq(token.balanceOf(bob) >= 60 * ONE, true);
        assertEq(t.owed(alice), 40 * ONE, "alice's claim is preserved");
    }

    function test_AUTH3_aPausedTokenBlocksPayoutsButKeepsEveryBalanceIntact() public {
        _credit(alice, 40 * ONE);
        token.setPaused(true);
        vm.prank(alice);
        vm.expectRevert(Tributary.TokenTransferFailed.selector);
        t.withdraw(alice);
        assertEq(t.owed(alice), 40 * ONE);
        token.setPaused(false);
        vm.prank(alice);
        t.withdraw(alice);
        assertEq(t.owed(alice), 0);
    }


    function test_ACC8_recipientFeeOnWithdrawalRevertsAndPreservesLedger() public {
        _credit(alice, 100 * ONE);
        uint256 aliceBefore = token.balanceOf(alice);
        uint256 contractBefore = token.balanceOf(address(t));
        token.setFeeBps(100);

        vm.prank(alice);
        vm.expectRevert(Tributary.UnexpectedTransferAmount.selector);
        t.withdraw(alice);

        assertEq(t.owed(alice), 100 * ONE, "owed balance survives the reverted transfer");
        assertEq(t.totalOwed(), 100 * ONE);
        assertEq(token.balanceOf(alice), aliceBefore, "recipient did not receive a short payment");
        assertEq(token.balanceOf(address(t)), contractBefore, "contract transfer was rolled back");
    }

    function test_ACC6_anOutgoingTransferThatTakesMoreThanTheAmountReverts() public {
        _credit(alice, 100 * ONE);
        token.mint(address(t), 50 * ONE); // enough balance that the token can burn extra without running dry
        token.setSenderExtraBps(500); // the token burns 5% extra from the contract on every transfer
        vm.prank(alice);
        vm.expectRevert(Tributary.UnexpectedTransferAmount.selector);
        t.withdraw(alice);
        assertEq(t.owed(alice), 100 * ONE);
        assertEq(t.totalOwed(), 100 * ONE);
    }

    function testFuzz_ACC1_withdrawalsAlwaysLeaveTheContractSolvent(
        uint256 a,
        uint256 b,
        bool aFirst
    ) public {
        a = bound(a, 1, 1_000_000 * ONE);
        b = bound(b, 1, 1_000_000 * ONE);
        _credit(alice, a);
        _credit(bob, b);
        if (aFirst) {
            vm.prank(alice);
            t.withdraw(alice);
        } else {
            vm.prank(bob);
            t.withdraw(bob);
        }
        assertGe(token.balanceOf(address(t)), t.totalOwed());
        assertEq(t.totalOwed(), t.owed(alice) + t.owed(bob));
    }
}
