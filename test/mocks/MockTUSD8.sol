// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Tributary} from "../../src/Tributary.sol";

/// @dev Test double for tUSD8 with failure switches. Never deployed. Behaviour mirrors what our spike verified
///      on the real token: EIP-2612-style domain (name, version "2"), EIP-3009 receiveWithAuthorization that
///      only the payee may call, blacklist and pause switches.
contract MockTUSD8 {
    string public constant name = "Mock tUSD8";
    string public constant version = "2";
    uint8 public constant decimals = 6;

    bytes32 public constant RECEIVE_WITH_AUTHORIZATION_TYPEHASH = keccak256(
        "ReceiveWithAuthorization(address from,address to,uint256 value,uint256 validAfter,uint256 validBefore,bytes32 nonce)"
    );

    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    mapping(address => mapping(bytes32 => bool)) public authorizationState;
    mapping(address => bool) public blacklisted;

    uint256 public feeBps; // fee withheld from the receiver on incoming transfers
    uint256 public senderExtraBps; // extra amount burnt from the sender on transfer (outgoing misbehaviour)
    bool public returnFalse; // transferFrom returns false and moves nothing
    bool public lying; // transferFrom returns true and moves nothing
    bool public paused;

    function DOMAIN_SEPARATOR() public view returns (bytes32) {
        return keccak256(
            abi.encode(
                keccak256(
                    "EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"
                ),
                keccak256(bytes(name)),
                keccak256(bytes(version)),
                block.chainid,
                address(this)
            )
        );
    }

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

    function setSenderExtraBps(uint256 v) external {
        senderExtraBps = v;
    }

    function setReturnFalse(bool v) external {
        returnFalse = v;
    }

    function setLying(bool v) external {
        lying = v;
    }

    function setPaused(bool v) external {
        paused = v;
    }

    function setBlacklisted(address a, bool v) external {
        blacklisted[a] = v;
    }

    function transferFrom(address from, address to, uint256 amount) public virtual returns (bool) {
        if (returnFalse) return false;
        if (lying) return true;
        _checkOpen(from, to);
        require(!blacklisted[msg.sender], "blacklisted");
        uint256 allowed = allowance[from][msg.sender];
        require(allowed >= amount, "allowance");
        if (allowed != type(uint256).max) allowance[from][msg.sender] = allowed - amount;
        _move(from, to, amount);
        return true;
    }

    function transfer(address to, uint256 amount) public virtual returns (bool) {
        _checkOpen(msg.sender, to);
        _move(msg.sender, to, amount);
        return true;
    }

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
    ) public virtual {
        require(to == msg.sender, "caller must be the payee");
        require(block.timestamp > validAfter, "authorization not yet valid");
        require(block.timestamp < validBefore, "authorization expired");
        require(!authorizationState[from][nonce], "authorization used");
        bytes32 structHash = keccak256(
            abi.encode(
                RECEIVE_WITH_AUTHORIZATION_TYPEHASH, from, to, value, validAfter, validBefore, nonce
            )
        );
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", DOMAIN_SEPARATOR(), structHash));
        address signer = ecrecover(digest, v, r, s);
        require(signer != address(0) && signer == from, "invalid signature");
        _checkOpen(from, to);
        authorizationState[from][nonce] = true;
        _move(from, to, value);
    }

    function _checkOpen(address from, address to) internal view {
        require(!paused, "paused");
        require(!blacklisted[from] && !blacklisted[to], "blacklisted");
    }

    function _move(address from, address to, uint256 amount) internal {
        uint256 extra = (amount * senderExtraBps) / 10_000;
        require(balanceOf[from] >= amount + extra, "balance");
        balanceOf[from] -= amount + extra;
        balanceOf[to] += amount - (amount * feeBps) / 10_000;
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

/// @dev Generic attacker: when armed, calls any function of any contract in the middle of a token call
///      (transfer, transferFrom or receiveWithAuthorization) and records the result.
contract HookToken is MockTUSD8 {
    address public hookTarget;
    bytes public hookData;
    bool public hookFired;
    bool public hookSucceeded;
    bytes public hookResult;
    uint256 public observedOwed; // value of target.owed(observeAccount) seen at the moment of the hook
    address public observeAccount;

    function arm(address target, bytes calldata data) external {
        hookTarget = target;
        hookData = data;
        hookFired = false;
    }

    function observe(address account) external {
        observeAccount = account;
    }

    function _hook() internal {
        if (hookTarget != address(0) && !hookFired) {
            hookFired = true;
            (bool ok, bytes memory ret) = hookTarget.call(hookData);
            hookSucceeded = ok;
            hookResult = ret;
            if (observeAccount != address(0)) {
                observedOwed = Tributary(hookTarget).owed(observeAccount);
            }
        }
    }

    function transferFrom(address from, address to, uint256 amount) public override returns (bool) {
        _hook();
        return super.transferFrom(from, to, amount);
    }

    function transfer(address to, uint256 amount) public override returns (bool) {
        _hook();
        return super.transfer(to, amount);
    }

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
    ) public override {
        _hook();
        super.receiveWithAuthorization(from, to, value, validAfter, validBefore, nonce, v, r, s);
    }
}
