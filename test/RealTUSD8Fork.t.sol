// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {Tributary, IERC20Min} from "../src/Tributary.sol";

interface ITUSD8Fork is IERC20Min {
    function approve(address spender, uint256 amount) external returns (bool);
    function DOMAIN_SEPARATOR() external view returns (bytes32);
    function decimals() external view returns (uint8);
    function receiveWithAuthorization(
        address from,
        address to,
        uint256 value,
        uint256 validAfter,
        uint256 validBefore,
        bytes32 nonce,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external;
}

/// @notice Integration tests against the real tUSD8 contract on a local Aevum fork.
/// @dev These tests impersonate a funded address only inside Foundry's forked EVM.
///      They do not submit transactions to Aevum and require no private key for the funder.
contract RealTUSD8ForkTest is Test {
    uint256 internal constant ONE = 1e6;
    uint256 internal constant FORK_FUND_AMOUNT = 3 * ONE;
    uint256 internal constant CHAIN_ID = 44_005;
    address internal constant TUSD8 = 0x456569838f1d43009A91ebA4263147Afd7233483;

    bytes32 internal constant EIP712_DOMAIN_TYPEHASH = keccak256(
        "EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"
    );
    bytes32 internal constant RECEIVE_WITH_AUTHORIZATION_TYPEHASH = keccak256(
        "ReceiveWithAuthorization(address from,address to,uint256 value,uint256 validAfter,uint256 validBefore,bytes32 nonce)"
    );

    ITUSD8Fork internal token;
    Tributary internal tributary;
    address internal funder;
    address internal creator;
    address internal backer;
    uint256 internal backerPk;
    address internal auditor;

    function setUp() public {
        // Keep ordinary CI deterministic; run this suite locally when both fork settings exist.
        if (!vm.envExists("RPC_URL") || !vm.envExists("FORK_FUNDER_ADDRESS")) {
            vm.skip(true);
            return;
        }

        string memory rpcUrl = vm.envString("RPC_URL");
        vm.createSelectFork(rpcUrl);

        assertEq(block.chainid, CHAIN_ID, "wrong fork chain");
        token = ITUSD8Fork(TUSD8);
        assertEq(token.decimals(), 6, "unexpected tUSD8 decimals");

        funder = vm.envAddress("FORK_FUNDER_ADDRESS");
        require(funder != address(0), "FORK_FUNDER_ADDRESS is zero");
        require(
            token.balanceOf(funder) >= FORK_FUND_AMOUNT,
            "funder needs at least 3 tUSD8 for fork tests"
        );

        creator = makeAddr("real-tusd8-creator");
        (backer, backerPk) = makeAddrAndKey("real-tusd8-backer");
        auditor = makeAddr("real-tusd8-auditor");

        // Foundry impersonates this public address only on the local fork.
        vm.prank(funder);
        require(token.transfer(backer, FORK_FUND_AMOUNT), "fork funding transfer failed");

        tributary = new Tributary(IERC20Min(address(token)), auditor, _params());
    }

    function test_realTUSD8_transferFromExitAndExactWithdrawalWork() public {
        uint256 goal = ONE;
        uint256 bond = goal * 500 / 10_000;
        uint256 id = _createAndOpenCampaign(goal, bond);

        vm.prank(backer);
        require(token.approve(address(tributary), goal), "backer approval failed");

        uint256 contractBalanceBefore = token.balanceOf(address(tributary));
        vm.prank(backer);
        tributary.contribute(id, goal);

        assertEq(tributary.campaign(id).raised, goal, "raised amount mismatch");
        assertEq(
            token.balanceOf(address(tributary)),
            contractBalanceBefore + goal,
            "real transferFrom did not deliver the exact amount"
        );

        tributary.finalize(id);
        vm.prank(backer);
        tributary.exit(id);
        assertEq(tributary.owed(backer), goal, "exit did not credit the backer");

        uint256 backerBalanceBeforeWithdraw = token.balanceOf(backer);
        vm.prank(backer);
        tributary.withdraw(backer);

        assertEq(
            token.balanceOf(backer),
            backerBalanceBeforeWithdraw + goal,
            "recipient did not receive the exact withdrawal"
        );
        assertEq(tributary.owed(backer), 0, "owed balance was not cleared");
    }

    function test_realTUSD8_receiveWithAuthorizationIsPayeeOnlyAndNonceCannotReplay() public {
        uint256 goal = 2 * ONE;
        uint256 bond = goal * 500 / 10_000;
        uint256 amount = ONE;
        uint256 id = _createAndOpenCampaign(goal, bond);
        bytes32 salt = keccak256("real tUSD8 payee-only integration test");
        Tributary.Authorization memory authorization = _authorization(id, amount, salt);

        bytes32 nonce = keccak256(abi.encode(id, salt));
        uint256 backerBalanceBefore = token.balanceOf(backer);
        uint256 contractBalanceBefore = token.balanceOf(address(tributary));

        // The exact same valid authorization must fail when an unrelated caller submits it
        // directly to tUSD8. This must not consume the authorization nonce.
        vm.expectRevert();
        vm.prank(makeAddr("unauthorized-relayer"));
        token.receiveWithAuthorization(
            backer,
            address(tributary),
            amount,
            authorization.validAfter,
            authorization.validBefore,
            nonce,
            authorization.v,
            authorization.r,
            authorization.s
        );

        assertEq(token.balanceOf(backer), backerBalanceBefore, "unauthorized call moved funds");
        assertEq(
            token.balanceOf(address(tributary)),
            contractBalanceBefore,
            "unauthorized call funded Tributary"
        );

        // A relayer may call Tributary; Tributary is then the token-level payee.
        vm.prank(makeAddr("permitted-outer-relayer"));
        tributary.contributeWithAuthorization(id, amount, authorization);

        assertEq(tributary.campaign(id).raised, amount, "authorization contribution not recorded");
        assertEq(tributary.contributions(id, backer), amount, "wrong backer credited");
        assertEq(
            token.balanceOf(address(tributary)),
            contractBalanceBefore + amount,
            "real tUSD8 did not deliver the exact authorization amount"
        );

        // Reusing the same authorization through Tributary must fail and roll back accounting.
        vm.expectRevert(Tributary.TokenTransferFailed.selector);
        vm.prank(makeAddr("replay-relayer"));
        tributary.contributeWithAuthorization(id, amount, authorization);

        assertEq(tributary.campaign(id).raised, amount, "replay changed raised");
        assertEq(tributary.contributions(id, backer), amount, "replay changed contribution");
        assertEq(
            token.balanceOf(address(tributary)),
            contractBalanceBefore + amount,
            "replay moved additional tokens"
        );
    }

    function _createAndOpenCampaign(uint256 goal, uint256 bond) internal returns (uint256 id) {
        vm.prank(backer);
        require(token.transfer(creator, bond), "could not fund creator bond");

        vm.prank(creator);
        require(token.approve(address(tributary), bond), "creator approval failed");

        vm.prank(creator);
        id = tributary.createCampaign(
            goal, 60, bond, keccak256(abi.encode("real tUSD8 fork campaign", goal, bond))
        );

        // Exercise the existing no-report fallback; no auditor key is needed for this fork test.
        vm.warp(tributary.campaign(id).reportDeadline + 1);
        tributary.openWithoutReport(id);
        assertEq(
            uint8(tributary.campaign(id).tier),
            uint8(Tributary.Tier.High),
            "no-report fallback did not open as High"
        );
    }

    function _authorization(uint256 id, uint256 amount, bytes32 salt)
        internal
        view
        returns (Tributary.Authorization memory authorization)
    {
        uint256 validAfter = block.timestamp == 0 ? 0 : block.timestamp - 1;
        uint256 validBefore = block.timestamp + 1 hours;
        bytes32 nonce = keccak256(abi.encode(id, salt));

        bytes32 structHash = keccak256(
            abi.encode(
                RECEIVE_WITH_AUTHORIZATION_TYPEHASH,
                backer,
                address(tributary),
                amount,
                validAfter,
                validBefore,
                nonce
            )
        );
        bytes32 digest =
            keccak256(abi.encodePacked("\x19\x01", token.DOMAIN_SEPARATOR(), structHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(backerPk, digest);

        authorization = Tributary.Authorization({
            from: backer,
            validAfter: validAfter,
            validBefore: validBefore,
            salt: salt,
            v: v,
            r: r,
            s: s
        });
    }

    function _params() internal pure returns (Tributary.Params memory p) {
        p = Tributary.Params({
            reportWindow: 30,
            minDuration: 60,
            maxDuration: 60,
            idleLimit: 120,
            challengeLow: 30,
            challengeMedium: 30,
            challengeHigh: 30,
            minGoal: 100_000,
            maxGoal: 100_000_000_000,
            minContribution: 10_000,
            historyMinRaised: 100_000,
            historyMinBackers: 2
        });
    }
}
