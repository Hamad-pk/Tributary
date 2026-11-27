// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {Tributary, IERC20Min} from "../src/Tributary.sol";
import {MockTUSD8} from "./mocks/MockTUSD8.sol";

/// @dev Exposes internals for tests only. Lives in test/, so it never ships.
contract TributaryHarness is Tributary {
    constructor(IERC20Min token_, address auditor_, Params memory p)
        Tributary(token_, auditor_, p)
    {}

    function setHistory(address c, uint32 completed, uint32 abandoned, uint256 largest) external {
        _history[c] = History(completed, abandoned, largest);
    }

    function exposedDigest(bytes32 domainSep, Report memory r) external pure returns (bytes32) {
        return _digest(domainSep, r);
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
    address internal auditor;
    uint256 internal auditorPk;

    function setUp() public virtual {
        (auditor, auditorPk) = makeAddrAndKey("auditor");
        token = new MockTUSD8();
        t = new TributaryHarness(IERC20Min(address(token)), auditor, productionParams());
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

    // ------------------------------------------------------------------ report helpers (independent of the contract)
    bytes32 internal constant DOMAIN_TYPEHASH = keccak256(
        "EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"
    );
    bytes32 internal constant REPORT_TYPEHASH = keccak256(
        "Report(uint256 campaignId,bytes32 contentHash,uint8 tier,uint256 flags,uint256 policyVersion,uint64 issuedAt,uint64 expiry)"
    );

    function domainSepFor(address verifyingContract) internal view returns (bytes32) {
        return keccak256(
            abi.encode(
                DOMAIN_TYPEHASH,
                keccak256("Tributary"),
                keccak256("1"),
                block.chainid,
                verifyingContract
            )
        );
    }

    function digestFor(bytes32 domainSep, Tributary.Report memory r)
        internal
        pure
        returns (bytes32)
    {
        bytes32 structHash = keccak256(
            abi.encode(
                REPORT_TYPEHASH,
                r.campaignId,
                r.contentHash,
                r.tier,
                r.flags,
                r.policyVersion,
                r.issuedAt,
                r.expiry
            )
        );
        return keccak256(abi.encodePacked("\x19\x01", domainSep, structHash));
    }

    /// A well-formed report for campaign `id`, valid for one hour from now.
    function reportFor(uint256 id, uint8 tier) internal view returns (Tributary.Report memory r) {
        r = Tributary.Report({
            campaignId: id,
            contentHash: t.campaign(id).contentHash,
            tier: tier,
            flags: 0,
            policyVersion: 1,
            issuedAt: uint64(block.timestamp),
            expiry: uint64(block.timestamp + 1 hours)
        });
    }

    function signWith(uint256 pk, bytes32 domainSep, Tributary.Report memory r)
        internal
        pure
        returns (bytes memory)
    {
        (uint8 v, bytes32 rr, bytes32 ss) = vm.sign(pk, digestFor(domainSep, r));
        return abi.encodePacked(rr, ss, v);
    }

    function sign(Tributary.Report memory r) internal view returns (bytes memory) {
        return signWith(auditorPk, domainSepFor(address(t)), r);
    }

    /// Create a campaign whose baseline tier is `base` (0 Low, 1 Medium, 2 High) by seeding creator history.
    function createWithBaseline(uint8 base) internal returns (uint256 id) {
        uint256 goal = 1_000 * ONE;
        if (base == 0) t.setHistory(creator, 2, 0, goal);
        else if (base == 1) t.setHistory(creator, 1, 0, goal);
        else t.setHistory(creator, 0, 0, 0);
        id = create(goal, (goal * 500) / 10_000);
        assertEq(uint8(t.campaign(id).baselineTier), base, "test setup: unexpected baseline");
    }
}
