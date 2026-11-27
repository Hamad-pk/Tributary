// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// @dev Minimal token surface. Only what Tributary calls.
interface IERC20Min {
    function balanceOf(address account) external view returns (uint256);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
}

/// @title Tributary
/// @notice Crowdfunding in tUSD8 with risk-tiered, exit-protected release.
/// @dev Increment C1: parameters, baseline tier policy, createCampaign with a creator bond.
///      See docs/SPEC.md, docs/TIER-POLICY.md and docs/function-cards/C1.md.
///      Shanghai-only: no transient storage, no MCOPY. No proxy, no pause, no owner over funds.
contract Tributary {
    /*//////////////////////////////////////////////////////////////
                                 TYPES
    //////////////////////////////////////////////////////////////*/

    /// @dev Risk order: Low < Medium < High. The numeric values are part of the signed report format.
    enum Tier {
        Low,
        Medium,
        High
    }

    enum State {
        None,
        PendingReport,
        Open,
        Failed,
        Active,
        Completed,
        Abandoned
    }

    struct Params {
        uint64 reportWindow;
        uint64 minDuration;
        uint64 maxDuration;
        uint64 idleLimit;
        uint64 challengeLow;
        uint64 challengeMedium;
        uint64 challengeHigh;
        uint256 minGoal;
        uint256 maxGoal;
        uint256 minContribution;
        uint256 historyMinRaised;
        uint32 historyMinBackers;
    }

    struct Campaign {
        address creator;
        State state;
        Tier baselineTier;
        uint64 createdAt;
        uint64 reportDeadline;
        uint64 duration;
        uint256 goal;
        uint256 bond;
        bytes32 contentHash;
    }

    struct History {
        uint32 completed;
        uint32 abandoned;
        uint256 largestCompletedGoal;
    }

    /*//////////////////////////////////////////////////////////////
                               CONSTANTS
    //////////////////////////////////////////////////////////////*/

    uint256 public constant POLICY_VERSION = 1;
    uint256 internal constant BPS = 10_000;
    uint256 internal constant MIN_BOND_BPS = 500; // 5% of goal
    uint256 internal constant BOND_IMPROVE_BPS = 2000; // 20% of goal improves the baseline one tier
    uint256 internal constant GROWTH_LIMIT_FACTOR = 3; // goal above 3x largest completed worsens one tier
    uint256 internal constant FIRST_RELEASE_CAP_BPS = 4000; // 40% cap on the first release (TIER-5)

    // Floors that no deployment can go below (SAFE-8, decision D-6).
    uint64 internal constant FLOOR_WINDOW = 30;
    uint64 internal constant FLOOR_DURATION = 60;
    uint64 internal constant FLOOR_IDLE = 120;
    uint256 internal constant FLOOR_GOAL = 100_000; // 0.1 tUSD8
    uint256 internal constant FLOOR_HISTORY_RAISED = 100_000; // 0.1 tUSD8
    uint32 internal constant FLOOR_HISTORY_BACKERS = 2;
    uint256 internal constant FLOOR_MIN_CONTRIBUTION = 1;

    /*//////////////////////////////////////////////////////////////
                                 STATE
    //////////////////////////////////////////////////////////////*/

    IERC20Min public immutable token;

    uint64 public immutable reportWindow;
    uint64 public immutable minDuration;
    uint64 public immutable maxDuration;
    uint64 public immutable idleLimit;
    uint64 public immutable challengeLow;
    uint64 public immutable challengeMedium;
    uint64 public immutable challengeHigh;
    uint256 public immutable minGoal;
    uint256 public immutable maxGoal;
    uint256 public immutable minContribution;
    uint256 public immutable historyMinRaised;
    uint32 public immutable historyMinBackers;

    uint256 public campaignCount;
    mapping(uint256 id => Campaign) internal _campaigns;
    mapping(address creator => History) internal _history;

    uint256 private _locked = 1;

    /*//////////////////////////////////////////////////////////////
                              EVENTS / ERRORS
    //////////////////////////////////////////////////////////////*/

    event CampaignCreated(
        uint256 indexed id,
        address indexed creator,
        uint256 goal,
        uint64 duration,
        uint256 bond,
        bytes32 contentHash,
        Tier baselineTier,
        uint64 reportDeadline
    );

    error Reentrancy();
    error TokenHasNoCode();
    error ParameterBelowFloor(bytes32 name);
    error InvalidParameterRange(bytes32 name);
    error GoalOutOfBounds();
    error DurationOutOfBounds();
    error EmptyContentHash();
    error BondTooLow();
    error BondAboveGoal();
    error TokenTransferFailed();
    error UnexpectedTransferAmount();

    /*//////////////////////////////////////////////////////////////
                              CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/

    constructor(IERC20Min token_, Params memory p) {
        if (address(token_).code.length == 0) revert TokenHasNoCode();

        // Floors first (SAFE-8): no window or threshold can be set below them.
        if (p.reportWindow < FLOOR_WINDOW) revert ParameterBelowFloor("reportWindow");
        if (p.challengeLow < FLOOR_WINDOW) revert ParameterBelowFloor("challengeLow");
        if (p.challengeMedium < FLOOR_WINDOW) revert ParameterBelowFloor("challengeMedium");
        if (p.challengeHigh < FLOOR_WINDOW) revert ParameterBelowFloor("challengeHigh");
        if (p.minDuration < FLOOR_DURATION) revert ParameterBelowFloor("minDuration");
        if (p.idleLimit < FLOOR_IDLE) revert ParameterBelowFloor("idleLimit");
        if (p.minGoal < FLOOR_GOAL) revert ParameterBelowFloor("minGoal");
        if (p.minContribution < FLOOR_MIN_CONTRIBUTION) {
            revert ParameterBelowFloor("minContribution");
        }
        if (p.historyMinRaised < FLOOR_HISTORY_RAISED) {
            revert ParameterBelowFloor("historyMinRaised");
        }
        if (p.historyMinBackers < FLOOR_HISTORY_BACKERS) {
            revert ParameterBelowFloor("historyMinBackers");
        }

        // Relations between parameters.
        if (p.maxDuration < p.minDuration) revert InvalidParameterRange("maxDuration");
        if (p.maxGoal < p.minGoal || p.maxGoal > type(uint128).max) {
            revert InvalidParameterRange("maxGoal");
        }
        if (p.minContribution > p.minGoal) revert InvalidParameterRange("minContribution");
        // Riskier tiers never get a shorter challenge window than safer ones.
        if (p.challengeMedium < p.challengeLow || p.challengeHigh < p.challengeMedium) {
            revert InvalidParameterRange("challengeWindows");
        }

        token = token_;
        reportWindow = p.reportWindow;
        minDuration = p.minDuration;
        maxDuration = p.maxDuration;
        idleLimit = p.idleLimit;
        challengeLow = p.challengeLow;
        challengeMedium = p.challengeMedium;
        challengeHigh = p.challengeHigh;
        minGoal = p.minGoal;
        maxGoal = p.maxGoal;
        minContribution = p.minContribution;
        historyMinRaised = p.historyMinRaised;
        historyMinBackers = p.historyMinBackers;
    }

    modifier nonReentrant() {
        if (_locked != 1) revert Reentrancy();
        _locked = 2;
        _;
        _locked = 1;
    }

    /*//////////////////////////////////////////////////////////////
                               C1: CREATE
    //////////////////////////////////////////////////////////////*/

    /// @notice Open a campaign by posting a bond. Anyone may create; the creator cannot later contribute to it.
    /// @param goal Funding goal in token units (6 decimals).
    /// @param duration Funding period in seconds, counted from the moment the campaign opens.
    /// @param bond Bond in token units; must be at least 5% and at most 100% of the goal.
    /// @param contentHash keccak256 of the canonical campaign text (see AUDITOR-SPEC section 2).
    function createCampaign(uint256 goal, uint64 duration, uint256 bond, bytes32 contentHash)
        external
        nonReentrant
        returns (uint256 id)
    {
        if (goal < minGoal || goal > maxGoal) revert GoalOutOfBounds();
        if (duration < minDuration || duration > maxDuration) revert DurationOutOfBounds();
        if (contentHash == bytes32(0)) revert EmptyContentHash();
        if (bond > goal) revert BondAboveGoal();
        if (bond * BPS < goal * MIN_BOND_BPS) revert BondTooLow();

        Tier base = baselineTier(msg.sender, goal, bond);
        uint64 deadline = uint64(block.timestamp) + reportWindow;

        id = ++campaignCount;
        _campaigns[id] = Campaign({
            creator: msg.sender,
            state: State.PendingReport,
            baselineTier: base,
            createdAt: uint64(block.timestamp),
            reportDeadline: deadline,
            duration: duration,
            goal: goal,
            bond: bond,
            contentHash: contentHash
        });

        _pull(msg.sender, bond);

        emit CampaignCreated(id, msg.sender, goal, duration, bond, contentHash, base, deadline);
    }

    /*//////////////////////////////////////////////////////////////
                                  VIEWS
    //////////////////////////////////////////////////////////////*/

    /// @notice Deterministic baseline tier for a creator, goal and bond (TIER-1).
    function baselineTier(address creator, uint256 goal, uint256 bond) public view returns (Tier) {
        History memory h = _history[creator];
        return _baseline(h.completed, h.abandoned, h.largestCompletedGoal, goal, bond);
    }

    function campaign(uint256 id) external view returns (Campaign memory) {
        return _campaigns[id];
    }

    function history(address creator) external view returns (History memory) {
        return _history[creator];
    }

    /// @notice Cumulative release schedule in basis points of each backer's contribution (TIER-5).
    function schedule(Tier tier) public pure returns (uint16[] memory s) {
        if (tier == Tier.Low) {
            s = new uint16[](3);
            s[0] = 4000;
            s[1] = 7000;
            s[2] = 10_000;
        } else if (tier == Tier.Medium) {
            s = new uint16[](4);
            s[0] = 2500;
            s[1] = 5000;
            s[2] = 7500;
            s[3] = 10_000;
        } else {
            s = new uint16[](5);
            s[0] = 2000;
            s[1] = 4000;
            s[2] = 6000;
            s[3] = 8000;
            s[4] = 10_000;
        }
    }

    function challengeWindow(Tier tier) public view returns (uint64) {
        if (tier == Tier.Low) return challengeLow;
        if (tier == Tier.Medium) return challengeMedium;
        return challengeHigh;
    }

    /*//////////////////////////////////////////////////////////////
                                 INTERNALS
    //////////////////////////////////////////////////////////////*/

    /// @dev Baseline policy, TIER-POLICY version 1. Pure so it can be tested exhaustively.
    ///      Ratios use cross-multiplication so no rounding can change a tier.
    function _baseline(
        uint32 completed,
        uint32 abandoned,
        uint256 largest,
        uint256 goal,
        uint256 bond
    ) internal pure returns (Tier t) {
        if (abandoned >= 1) return Tier.High;

        if (completed >= 2) t = Tier.Low;
        else if (completed == 1) t = Tier.Medium;
        else t = Tier.High;

        if (bond * BPS >= goal * BOND_IMPROVE_BPS) t = _improve(t);
        if (completed >= 1 && goal > GROWTH_LIMIT_FACTOR * largest) t = _worsen(t);
    }

    function _improve(Tier t) private pure returns (Tier) {
        return t == Tier.High ? Tier.Medium : Tier.Low;
    }

    function _worsen(Tier t) private pure returns (Tier) {
        return t == Tier.Low ? Tier.Medium : Tier.High;
    }

    /// @dev Pull tokens in and require the exact amount to arrive (ACC-6). Handles tokens that return
    ///      nothing, and reverts for tokens that return false or move a different amount.
    function _pull(address from, uint256 amount) internal {
        uint256 balanceBefore = token.balanceOf(address(this));
        (bool ok, bytes memory ret) = address(token)
            .call(abi.encodeCall(IERC20Min.transferFrom, (from, address(this), amount)));
        if (!ok || (ret.length != 0 && (ret.length != 32 || !abi.decode(ret, (bool))))) {
            revert TokenTransferFailed();
        }
        uint256 balanceAfter = token.balanceOf(address(this));
        if (balanceAfter < balanceBefore || balanceAfter - balanceBefore != amount) {
            revert UnexpectedTransferAmount();
        }
    }
}
