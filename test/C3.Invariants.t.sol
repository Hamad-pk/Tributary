// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Base} from "./Base.t.sol";
import {Tributary} from "../src/Tributary.sol";
import {FundingHandler} from "./handlers/FundingHandler.sol";

/// Invariants for C3 (funding and the ledger). The handler mixes valid actions, failing calls, boundary time
/// jumps and direct token donations. See docs/INVARIANTS.md.
contract C3InvariantTest is Base {
    FundingHandler internal handler;

    function setUp() public override {
        super.setUp();
        handler = new FundingHandler(t, token, auditorPk);
        targetContract(address(handler));
        bytes4[] memory selectors = new bytes4[](11);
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
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    // Solvency: the token balance always covers what is owed, locked and held as bonds. (ACC-1)
    function invariant_ACC1_theContractIsAlwaysSolvent() public view {
        uint256 liabilities = t.totalOwed();
        uint256 n = t.campaignCount();
        for (uint256 i = 1; i <= n; i++) {
            Tributary.Campaign memory c = t.campaign(i);
            liabilities += c.locked + c.bond;
        }
        assertGe(token.balanceOf(address(t)), liabilities, "ACC-1: insolvent");
    }

    // Conservation: every token in the contract is explained. Donations are never credited. (ACC-5, ACC-1)
    function invariant_ACC5_everyTokenIsAccountedForAndDonationsNeverCount() public view {
        uint256 held = t.totalOwed();
        uint256 n = t.campaignCount();
        for (uint256 i = 1; i <= n; i++) {
            Tributary.Campaign memory c = t.campaign(i);
            held += c.locked + c.bond;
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
                c.raised - handler.ghostExitPaid(i),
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
            bool finalized = c.state == Tributary.State.Active || c.state == Tributary.State.Failed;
            assertEq(
                c.liveShares, finalized ? c.raised - _exitedSum(i) : 0, "SAFE-1: live shares wrong"
            );
            if (c.state == Tributary.State.Active) {
                assertEq(c.raised, c.goal, "Active means the goal was met");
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
    function invariant_ACC4_exitsPayExactlyTheExitedContributionsOnce() public view {
        uint256 n = t.campaignCount();
        for (uint256 i = 1; i <= n; i++) {
            assertEq(
                handler.ghostExitPaid(i),
                _exitedSum(i),
                "ACC-4: exits paid more or less than the exited stakes"
            );
        }
    }

    // Any backer with a live stake in a Failed or Active campaign can always exit. Each probe runs on a snapshot
    // that is rolled back, so the sequence is not disturbed. (SAFE-5)
    function invariant_SAFE5_everyLiveBackerCanAlwaysExit() public {
        uint256 n = t.campaignCount();
        for (uint256 i = 1; i <= n; i++) {
            Tributary.State st = t.campaign(i).state;
            if (st != Tributary.State.Failed && st != Tributary.State.Active) continue;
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
        for (uint256 i = 0; i < 11; i++) {
            assertEq(handler.succeeded(i), 1, "an action could not run from a cold start");
        }
        handler.assertNotVacuous();
    }
}
