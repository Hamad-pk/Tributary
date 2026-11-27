// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {Tributary, IERC20Min} from "../src/Tributary.sol";
import {MockTUSD8} from "./mocks/MockTUSD8.sol";

/// @dev Exposes internals for tests only. Lives in test/, so it never ships.
contract TributaryHarness is Tributary {
    constructor(IERC20Min token_, Params memory p) Tributary(token_, p) {}

    function setHistory(address c, uint32 completed, uint32 abandoned, uint256 largest) external {
        _history[c] = History(completed, abandoned, largest);
    }

    function exposedBaseline(uint32 c, uint32 a, uint256 m, uint256 g, uint256 b)
        external
        pure
        returns (Tier)
    {
        return _baseline(c, a, m, g, b);
    }
}

abstract contract Base is Test {
    uint256 internal constant ONE = 1e6; // 1 tUSD8 in base units

    MockTUSD8 internal token;
    TributaryHarness internal t;
    address internal creator = makeAddr("creator");

    function setUp() public virtual {
        token = new MockTUSD8();
        t = new TributaryHarness(IERC20Min(address(token)), productionParams());
        token.mint(creator, 10_000_000 * ONE);
        vm.prank(creator);
        token.approve(address(t), type(uint256).max);
    }

    /// Production-like values from SPEC section 4.
    function productionParams() internal pure returns (Tributary.Params memory p) {
        p = Tributary.Params({
            reportWindow: 1 days,
            minDuration: 1 days,
            maxDuration: 60 days,
            idleLimit: 30 days,
            challengeLow: 2 days,
            challengeMedium: 4 days,
            challengeHigh: 7 days,
            minGoal: 1 * ONE,
            maxGoal: 100_000 * ONE,
            minContribution: 10_000,
            historyMinRaised: 5 * ONE,
            historyMinBackers: 3
        });
    }

    /// Every parameter exactly at its floor: the smallest deployment the contract accepts (SAFE-8).
    function floorParams() internal pure returns (Tributary.Params memory p) {
        p = Tributary.Params({
            reportWindow: 30,
            minDuration: 60,
            maxDuration: 60,
            idleLimit: 120,
            challengeLow: 30,
            challengeMedium: 30,
            challengeHigh: 30,
            minGoal: 100_000,
            maxGoal: 100_000,
            minContribution: 1,
            historyMinRaised: 100_000,
            historyMinBackers: 2
        });
    }

    function create(uint256 goal, uint256 bond) internal returns (uint256 id) {
        vm.prank(creator);
        id = t.createCampaign(goal, 7 days, bond, keccak256("campaign text"));
    }
}
