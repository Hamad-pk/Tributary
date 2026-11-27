// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Tributary} from "../../src/Tributary.sol";

/// @dev Test double for tUSD8 with failure switches. Never deployed.
contract MockTUSD8 {
    string public constant name = "Mock tUSD8";
    uint8 public constant decimals = 6;

    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    uint256 public feeBps; // fee withheld from the receiver on transferFrom
    bool public returnFalse; // transferFrom returns false and moves nothing
    bool public lying; // transferFrom returns true and moves nothing

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        return true;
    }

    function setFeeBps(uint256 v) external {
        feeBps = v;
    }

    function setReturnFalse(bool v) external {
        returnFalse = v;
    }

    function setLying(bool v) external {
        lying = v;
    }

    function transferFrom(address from, address to, uint256 amount) public virtual returns (bool) {
        if (returnFalse) return false;
        if (lying) return true;
        uint256 allowed = allowance[from][msg.sender];
        require(allowed >= amount, "allowance");
        if (allowed != type(uint256).max) allowance[from][msg.sender] = allowed - amount;
        require(balanceOf[from] >= amount, "balance");
        balanceOf[from] -= amount;
        balanceOf[to] += amount - (amount * feeBps) / 10_000;
        return true;
    }
}

/// @dev A token whose transferFrom returns nothing at all (some real tokens behave like this).
contract NoReturnToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
    }

    function approve(address spender, uint256 amount) external {
        allowance[msg.sender][spender] = amount;
    }

    function transferFrom(address from, address to, uint256 amount) external {
        require(allowance[from][msg.sender] >= amount, "allowance");
        allowance[from][msg.sender] -= amount;
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
    }
}

/// @dev Tries to re-enter createCampaign from inside transferFrom, once, and records why it failed.
contract ReentrantToken is MockTUSD8 {
    Tributary public target;
    bool public reentered;
    bytes public innerRevert;

    function arm(Tributary t) external {
        target = t;
    }

    function transferFrom(address from, address to, uint256 amount) public override returns (bool) {
        if (address(target) != address(0)) {
            Tributary t = target;
            target = Tributary(address(0));
            try t.createCampaign(1e6, 1 days, 1e6, bytes32(uint256(1))) {
                reentered = true;
            } catch (bytes memory r) {
                innerRevert = r;
            }
        }
        return super.transferFrom(from, to, amount);
    }
}
