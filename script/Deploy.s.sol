// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";
import {Tributary, IERC20Min} from "../src/Tributary.sol";

interface ITUSD8Deployment {
    function decimals() external view returns (uint8);
}

/// @notice Deploys a demo-configured Tributary instance to Aevum Testnet (chain 44005).
/// @dev Uses the Foundry CLI signer selected with --account/--sender. No private key is read
///      from .env. The deployer is also the auditor address; no report signer service is shipped.
contract DeployScript is Script {
    uint256 internal constant AVEUM_TESTNET_CHAIN_ID = 44_005;
    uint256 internal constant ONE_TUSD8 = 1e6;

    function run() external returns (Tributary deployed) {
        require(block.chainid == AVEUM_TESTNET_CHAIN_ID, "wrong chain: expected Aevum testnet");

        address tokenAddress = vm.envAddress("TUSD8_ADDRESS");
        address deployer = vm.envAddress("DEPLOYER_ADDRESS");

        require(deployer != address(0), "DEPLOYER_ADDRESS is zero");
        require(tokenAddress.code.length != 0, "tUSD8 address has no code");
        require(ITUSD8Deployment(tokenAddress).decimals() == 6, "tUSD8 must have 6 decimals");

        Tributary.Params memory p = _demoParams();

        vm.startBroadcast();
        deployed = new Tributary(IERC20Min(tokenAddress), deployer, p);
        vm.stopBroadcast();

        console2.log("Tributary deployed:", address(deployed));
        console2.log("tUSD8:", tokenAddress);
        console2.log("Auditor (deployer):", deployer);
        console2.log("Report window (seconds):", p.reportWindow);
        console2.log(
            "Challenge windows (seconds):", p.challengeLow, p.challengeMedium, p.challengeHigh
        );
        console2.log("Minimum goal (tUSD8 base units):", p.minGoal);
    }

    /// @dev Demo timings use the contract's enforced floors. All token amounts use 6 decimals.
    function _demoParams() internal pure returns (Tributary.Params memory p) {
        p = Tributary.Params({
            reportWindow: 30,
            minDuration: 60,
            maxDuration: 60 days,
            idleLimit: 120,
            challengeLow: 30,
            challengeMedium: 30,
            challengeHigh: 30,
            minGoal: 500_000, // 0.5 tUSD8
            maxGoal: 100_000 * ONE_TUSD8,
            minContribution: 10_000, // 0.01 tUSD8
            historyMinRaised: 500_000, // 0.5 tUSD8
            historyMinBackers: 2
        });
    }
}
