// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Base} from "./Base.t.sol";
import {Tributary} from "../src/Tributary.sol";
import {FundingHandler} from "./handlers/FundingHandler.sol";

/// Invariants for C3 (funding and the ledger). The handler mixes valid actions, failing calls, boundary time
/// jumps and direct token donations. See docs/INVARIANTS.md.
contract C3InvariantTest is Base {
    uint256 internal constant BPS = 10_000;
    FundingHandler internal handler;

    function setUp() public override {
        super.setUp();
        handler = new FundingHandler(t, token, auditorPk);
        targetContract(address(handler));
        bytes4[] memory selectors = new bytes4[](15);
        selectors[0] = handler.create.selector;
        selectors[1] = handler.openWithReport.selector;
        selectors[2] = handler.openWithoutReport.selector;
        selectors[3] = handler.contribute.selector;
        selectors[4] = handler.contributeWithAuthorization.selector;
        selectors[5] = handler.finalize.selector;
        selectors[6] = handler.withdraw.selector;
        selectors[7] = handler.donate.selector;
        selectors[8] = handler.warpTime.selector;
        selectors[9] = handler.invalidCall.selector;
        selectors[10] = handler.exitBacker.selector;
        selectors[11] = handler.releaseRequest.selector;
        selectors[12] = handler.releaseClaim.selector;
        selectors[13] = handler.abandonCampaign.selector;
        selectors[14] = handler.reclaimBondAction.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    // Solvency: the token balance always covers what is owed, locked and held as bonds. (ACC-1)
    function invariant_ACC1_theContractIsAlwaysSolvent() public view {
        uint256 liabilities = t.totalOwed();
        uint256 n = t.campaignCount();
        for (uint256 i = 1; i <= n; i++) {
            Tributary.Campaign memory c = t.campaign(i);
            liabilities += c.locked + c.bondHeld;
        }
        assertGe(token.balanceOf(address(t)), liabilities, "ACC-1: insolvent");
    }

    // Conservation: every token in the contract is explained. Donations are never credited. (ACC-5, ACC-1)
    function invariant_ACC5_everyTokenIsAccountedForAndDonationsNeverCount() public view {
        uint256 held = t.totalOwed();
        uint256 n = t.campaignCount();
        for (uint256 i = 1; i <= n; i++) {
            Tributary.Campaign memory c = t.campaign(i);
            held += c.locked + c.bondHeld;
            assertEq(
                c.raised, handler.ghostRaised(i), "ACC-5: raised differs from the independent tally"
            );
        }
        assertEq(
            token.balanceOf(address(t)), held + handler.ghostDonated(), "ACC-5: unexplained tokens"
        );
    }

    // The ledger's total equals the sum of the individual balances. (ACC-1, AUTH-6)
    function invariant_ACC1_totalOwedEqualsTheSumOfBalances() public view {
        uint256 sum;
        for (uint256 i = 0; i < handler.actorCount(); i++) {
            sum += t.owed(handler.actorAt(i));
        }
        assertEq(sum, t.totalOwed(), "ledger total drifted");
    }

    // Contribution rules hold in every reachable state. (SAFE-10)
    function invariant_SAFE10_raisedNeverExceedsTheGoalAndEqualsTheContributions() public view {
        uint256 n = t.campaignCount();
        for (uint256 i = 1; i <= n; i++) {
            Tributary.Campaign memory c = t.campaign(i);
            assertLe(c.raised, c.goal, "SAFE-10: over the goal");
            uint256 sum;
            uint32 contributors;
            for (uint256 b = 0; b < handler.backerCountTotal(); b++) {
                uint256 amount = t.contributions(i, handler.backers(b));
                sum += amount;
                if (amount > 0) contributors++;
            }
            assertEq(sum, c.raised, "SAFE-10: contributions do not add up");
            assertEq(contributors, c.backerCount, "SAFE-10: backer count wrong");
            assertEq(
                c.locked,
                c.raised - handler.ghostExitPaid(i) - handler.ghostCreatorPaid(i),
                "locked = raised minus what exits took"
            );
        }
    }

    // A creator never holds a contribution in their own campaign. (AUTH-5)
    function invariant_AUTH5_creatorsNeverFundTheirOwnCampaigns() public view {
        uint256 n = t.campaignCount();
        for (uint256 i = 1; i <= n; i++) {
            Tributary.Campaign memory c = t.campaign(i);
            assertEq(
                t.contributions(i, c.creator), 0, "AUTH-5: a creator funded their own campaign"
            );
        }
    }

    // States move only along the lifecycle, and finalize freezes the shares. (SAFE-1, SAFE-2)
    function invariant_SAFE1_onlyLegalTransitionsAndConsistentFinalState() public view {
        assertFalse(handler.illegalTransition(), "SAFE-1: an illegal state transition happened");
        uint256 n = t.campaignCount();
        for (uint256 i = 1; i <= n; i++) {
            Tributary.Campaign memory c = t.campaign(i);
            bool finalized = c.state == Tributary.State.Active || c.state == Tributary.State.Failed
                || c.state == Tributary.State.Completed || c.state == Tributary.State.Abandoned;
            assertEq(
                c.liveShares, finalized ? c.raised - _exitedSum(i) : 0, "SAFE-1: live shares wrong"
            );
            if (c.state == Tributary.State.Active) {
                assertEq(c.raised, c.goal, "Active means the goal was met");
                assertLt(
                    c.tranchesClaimed, t.schedule(c.tier).length, "Active means tranches are left"
                );
            }
            if (finalized && c.liveShares == 0) {
                assertEq(c.locked, 0, "everyone has left, so no refund dust may stay locked");
                if (c.state == Tributary.State.Abandoned) {
                    assertEq(c.bondHeld, 0, "and no bond may stay locked");
                }
            }
            if (c.state == Tributary.State.Abandoned) {
                assertEq(c.raised, c.goal, "Abandoned means the goal was met");
                assertTrue(
                    c.bondSettled, "an abandoned campaign's bond is committed to the backers"
                );
                assertGe(
                    c.liveSharesAtAbandon, c.liveShares, "shares can only fall after abandonment"
                );
                assertFalse(c.releasePending, "abandonment cancels a pending release");
                assertLt(
                    c.tranchesClaimed,
                    t.schedule(c.tier).length,
                    "abandoned campaigns are unfinished"
                );
            }
            if (c.state == Tributary.State.Completed) {
                assertEq(c.raised, c.goal, "Completed means the goal was met");
                assertEq(
                    c.tranchesClaimed,
                    t.schedule(c.tier).length,
                    "Completed means every tranche was claimed"
                );
                assertEq(c.locked, 0, "Completed means nothing is left locked");
            }
            if (c.state == Tributary.State.Failed) {
                assertLt(c.raised, c.goal, "Failed means the goal was missed");
            }
            if (c.state == Tributary.State.PendingReport) {
                assertEq(c.raised, 0, "no money before a campaign opens");
                assertGe(uint8(c.tier), uint8(c.baselineTier));
            } else if (c.state != Tributary.State.None) {
                assertGe(uint8(c.tier), uint8(c.baselineTier), "SAFE-2: tier below the baseline");
            }
        }
    }

    // Exits pay exactly what the exiting backers put in (nothing has been released yet in this suite), and no
    // backer is ever paid twice. (ACC-3, ACC-4)
    function invariant_ACC4_exitsNeverPayMoreThanTheExitedStakesAndOnlyOnce() public view {
        uint256 n = t.campaignCount();
        for (uint256 i = 1; i <= n; i++) {
            uint256 stakes = _exitedSum(i);
            if (t.campaign(i).tranchesClaimed == 0) {
                assertEq(
                    handler.ghostExitPaid(i),
                    stakes,
                    "ACC-4: before any release, exits repay exactly the stakes"
                );
            } else {
                // after releases each exit pays less than the stake; only the last exiter's dust can add to it
                assertLe(
                    handler.ghostExitPaid(i),
                    stakes + handler.ghostOps(i),
                    "ACC-4: exits paid more than the stakes"
                );
            }
        }
    }

    // Any backer with a live stake in a Failed or Active campaign can always exit. Each probe runs on a snapshot
    // that is rolled back, so the sequence is not disturbed. (SAFE-5)
    function invariant_SAFE5_everyLiveBackerCanAlwaysExit() public {
        uint256 n = t.campaignCount();
        for (uint256 i = 1; i <= n; i++) {
            Tributary.State st = t.campaign(i).state;
            bool exitable = st == Tributary.State.Failed || st == Tributary.State.Active
                || st == Tributary.State.Abandoned;
            if (!exitable) continue;
            for (uint256 b = 0; b < handler.backerCountTotal(); b++) {
                address backer = handler.backers(b);
                if (t.contributions(i, backer) == 0 || t.exited(i, backer)) continue;
                uint256 snap = vm.snapshotState();
                vm.prank(backer);
                try t.exit(i) {}
                catch {
                    fail("SAFE-5: a live backer could not exit");
                }
                vm.revertToState(snap);
            }
        }
    }

    function _exitedSum(uint256 id) internal view returns (uint256 sum) {
        for (uint256 b = 0; b < handler.backerCountTotal(); b++) {
            address backer = handler.backers(b);
            if (t.exited(id, backer)) sum += t.contributions(id, backer);
        }
    }

    // What is locked always covers what the backers still in are owed, with at most one unit of dust per
    // operation, however exits and releases interleave. (ACC-2)
    function invariant_ACC2_lockedAlwaysCoversWhatTheBackersStillInAreOwed() public view {
        uint256 n = t.campaignCount();
        for (uint256 i = 1; i <= n; i++) {
            Tributary.Campaign memory c = t.campaign(i);
            if (c.state != Tributary.State.Active && c.state != Tributary.State.Abandoned) {
                continue;
            }
            uint256 owedToLive = c.liveShares * (BPS - _cum(c));
            assertGe(c.locked * BPS, owedToLive, "ACC-2: under-locked");
            assertLe(
                c.locked * BPS - owedToLive, (handler.ghostOps(i) + 1) * BPS, "ACC-2: too much dust"
            );
        }
    }

    // The creator is never paid more than the schedule allows (plus dust), and the first release never exceeds
    // 40% of what was raised. (SAFE-3, TIER-5)
    function invariant_SAFE3_theCreatorNeverReceivesMoreThanTheScheduleAllows() public view {
        uint256 n = t.campaignCount();
        for (uint256 i = 1; i <= n; i++) {
            Tributary.Campaign memory c = t.campaign(i);
            assertLe(
                handler.ghostCreatorPaid(i) * BPS,
                c.raised * _cum(c) + (handler.ghostOps(i) + 1) * BPS,
                "SAFE-3: creator overpaid"
            );
            assertLe(
                handler.ghostFirstClaim(i) * BPS, c.raised * 4000, "TIER-5: first release above 40%"
            );
        }
    }

    // Only the creator can ever request or claim. (AUTH-2)
    function invariant_AUTH2_onlyTheCreatorEverReleases() public view {
        assertFalse(
            handler.unauthorizedRelease(), "AUTH-2: someone else requested or claimed a release"
        );
    }

    // A creator's history is exactly the completed campaigns that kept enough backers and stake to the end. (TIER-6)
    function invariant_TIER6_historyMatchesTheCompletedCampaignsThatQualify() public view {
        uint256 n = t.campaignCount();
        for (uint256 ci = 0; ci < handler.creatorCountTotal(); ci++) {
            address who = handler.creators(ci);
            uint32 expected;
            uint32 expectedAbandoned;
            uint256 largest;
            for (uint256 i = 1; i <= n; i++) {
                Tributary.Campaign memory c = t.campaign(i);
                bool qualifies = c.backerCount - c.exitCount >= t.historyMinBackers()
                    && c.liveShares >= t.historyMinRaised();
                if (c.creator == who && c.state == Tributary.State.Abandoned) expectedAbandoned++;
                if (c.creator == who && c.state == Tributary.State.Completed && qualifies) {
                    expected++;
                    if (c.goal > largest) largest = c.goal;
                }
            }
            Tributary.History memory h = t.history(who);
            assertEq(h.completed, expected, "TIER-6: wrong completed count");
            assertEq(h.largestCompletedGoal, largest, "TIER-6: wrong largest goal");
            assertEq(h.abandoned, expectedAbandoned, "TIER-6: wrong abandoned count");
        }
    }

    // A bond is returned to the creator or distributed to backers, never both, and every unit of it is accounted
    // for. (SAFE-4)
    function invariant_SAFE4_aBondIsReturnedOrDistributedNeverBoth() public view {
        uint256 n = t.campaignCount();
        for (uint256 i = 1; i <= n; i++) {
            Tributary.Campaign memory c = t.campaign(i);
            uint256 returned = handler.ghostBondReturned(i);
            uint256 shares = handler.ghostBondShares(i);
            assertEq(
                c.bondHeld + returned + shares,
                c.bond,
                "SAFE-4: the bond is not fully accounted for"
            );
            assertTrue(
                returned == 0 || shares == 0, "SAFE-4: a bond was both returned and distributed"
            );
            if (c.state == Tributary.State.Abandoned) {
                assertEq(returned, 0, "SAFE-4: abandoned bond returned");
            }
            if (returned > 0) {
                assertTrue(c.bondSettled);
                assertEq(c.bondHeld, 0);
                assertTrue(c.state != Tributary.State.Abandoned);
            }
            if (!c.bondSettled) assertEq(c.bondHeld, c.bond, "an unsettled bond is untouched");
        }
    }

    // Nothing is created or lost anywhere: for every campaign, what is still held plus everything credited out
    // equals what was put in. (ACC-3)
    function invariant_ACC3_everyTokenPutInIsHeldOrCreditedExactlyOnce() public view {
        uint256 n = t.campaignCount();
        for (uint256 i = 1; i <= n; i++) {
            Tributary.Campaign memory c = t.campaign(i);
            uint256 out = handler.ghostExitPaid(i) + handler.ghostCreatorPaid(i)
                + handler.ghostBondReturned(i) + handler.ghostBondShares(i);
            assertEq(
                c.locked + c.bondHeld + out, c.raised + c.bond, "ACC-3: tokens were created or lost"
            );
        }
    }

    // Abandonment and bond reclaims happen only when their rules say so. (SAFE-6, SAFE-4, AUTH-2)
    function invariant_SAFE6_noAbandonmentOrBondReclaimOutsideItsRules() public view {
        assertFalse(handler.illegalAbandon(), "a campaign was abandoned outside the rules");
        assertFalse(handler.illegalReclaim(), "a bond was reclaimed outside the rules");
    }

    function _cum(Tributary.Campaign memory c) internal view returns (uint256) {
        return c.tranchesClaimed == 0 ? 0 : t.schedule(c.tier)[c.tranchesClaimed - 1];
    }

    // The suite must not pass by doing nothing: an action that was selected must have really run.
    function afterInvariant() public view {
        handler.assertNotVacuous();
    }

    /// Every action can succeed from a cold start, so an action cannot be silently unreachable.
    function test_INV_everyHandlerActionIsReachable() public {
        handler.create(1);
        handler.openWithReport(2, 2);
        handler.openWithoutReport(3);
        handler.contribute(4, 0, 5);
        handler.contributeWithAuthorization(6, 1, 7);
        handler.finalize(8);
        handler.withdraw(9, 10);
        handler.donate(11);
        handler.warpTime(12);
        handler.invalidCall(13, 14, address(0xBAD));
        handler.exitBacker(15, 16);
        handler.releaseRequest(17);
        handler.releaseClaim(18);
        handler.abandonCampaign(19);
        handler.reclaimBondAction(20);
        for (uint256 i = 0; i < 15; i++) {
            assertEq(handler.succeeded(i), 1, "an action could not run from a cold start");
        }
        handler.assertNotVacuous();
    }
}
