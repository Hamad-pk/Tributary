// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// @dev Minimal token surface. Only what Tributary calls.
interface IERC20Min {
    function balanceOf(address account) external view returns (uint256);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
    function transfer(address to, uint256 amount) external returns (bool);
}

/// @dev EIP-3009. Only the payee (`to`) may submit a receive authorization, so it cannot be front-run.
interface IERC3009 {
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

/// @title Tributary
/// @notice Crowdfunding in tUSD8 with risk-tiered, exit-protected release.
/// @dev Increments so far: C1 (parameters, baseline tier, createCampaign with bond), C2 (auditor report,
///      fallback opening), C3 (contributions, finalize, owed ledger, withdraw), C4 (exits and refunds) and
///      C5 (tranche release) and C6 (abandonment, bond return and distribution). See docs/SPEC.md, docs/TIER-POLICY.md, docs/AUDITOR-SPEC.md and docs/function-cards/.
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

    /// @dev EIP-712 typed data signed by the auditor. See docs/AUDITOR-SPEC.md section 3 (frozen).
    struct Report {
        uint256 campaignId;
        bytes32 contentHash;
        uint8 tier;
        uint256 flags;
        uint256 policyVersion;
        uint64 issuedAt;
        uint64 expiry;
    }

    /// @dev A backer's signed EIP-3009 authorization. The token nonce is derived as
    ///      keccak256(abi.encode(campaignId, salt)), which binds the signature to one campaign (D-5).
    struct Authorization {
        address from;
        uint256 validAfter;
        uint256 validBefore;
        bytes32 salt;
        uint8 v;
        bytes32 r;
        bytes32 s;
    }

    struct Campaign {
        address creator;
        State state;
        Tier baselineTier;
        /// Final tier. Before the campaign is Open this equals the baseline, the lowest the final tier can be.
        Tier tier;
        bool reportAccepted;
        uint64 createdAt;
        uint64 reportDeadline;
        uint64 duration;
        uint64 openedAt;
        uint64 deadline; // funding deadline, set when the campaign opens
        uint256 goal;
        uint256 bond;
        bytes32 contentHash;
        uint256 flags; // informational risk flags from the accepted report
        uint256 raised; // total contributed
        uint256 locked; // tokens currently held for backers of this campaign
        uint256 liveShares; // contributions of backers who have not exited (set at finalize)
        uint32 backerCount; // distinct contributors
        uint64 lastProgressAt; // finalize time; later increments move it
        uint8 tranchesClaimed; // tranche releases paid to the creator so far
        bool releasePending; // the creator has requested a release and is waiting out the challenge window
        uint64 claimableAt; // when the pending release may be claimed
        uint32 exitCount; // backers who have exited
        uint256 bondHeld; // bond tokens still held for this campaign (returned or distributed, never both)
        uint256 liveSharesAtAbandon; // backers' shares when the campaign was abandoned (fixes the bond split)
        bool bondSettled; // true once the bond was returned to the creator or put up for distribution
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

    uint64 internal constant MAX_REPORT_VALIDITY = 1 days; // P-12

    bytes32 private constant EIP712_DOMAIN_TYPEHASH = keccak256(
        "EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"
    );
    bytes32 private constant NAME_HASH = keccak256("Tributary");
    bytes32 private constant VERSION_HASH = keccak256("1");
    bytes32 private constant REPORT_TYPEHASH = keccak256(
        "Report(uint256 campaignId,bytes32 contentHash,uint8 tier,uint256 flags,uint256 policyVersion,uint64 issuedAt,uint64 expiry)"
    );
    // secp256k1 curve order / 2: signatures with a larger s are malleable and rejected.
    uint256 private constant HALF_ORDER =
        0x7FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF5D576E7357A4501DDFE92F46681B20A0;

    // Floors that no deployment can go below (SAFE-8, decision D-6).
    uint64 internal constant FLOOR_WINDOW = 30;
    uint64 internal constant FLOOR_DURATION = 60;
    uint64 internal constant FLOOR_IDLE = 120;

    // Product ceilings aligned with SPEC P-7 to P-9.
    uint64 internal constant MAX_REPORT_WINDOW = 1 days;
    uint64 internal constant MAX_CAMPAIGN_DURATION = 60 days;
    uint64 internal constant MAX_IDLE_LIMIT = 30 days;
    uint64 internal constant MAX_CHALLENGE_WINDOW = 7 days;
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

    /// The only key whose reports are accepted (rotation is increment C7).
    address public auditor;

    uint256 private immutable _cachedChainId;
    bytes32 private immutable _cachedDomainSeparator;

    uint256 public campaignCount;
    mapping(uint256 id => Campaign) internal _campaigns;
    mapping(address creator => History) internal _history;
    mapping(uint256 id => mapping(address backer => uint256)) public contributions;
    /// Payouts credited to an account and not yet withdrawn (pull ledger, D-2).
    mapping(address account => uint256) public owed;
    uint256 public totalOwed;
    /// True once a backer has taken their exit from a campaign. Contributions stay on record.
    mapping(uint256 id => mapping(address backer => bool)) public exited;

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

    event CampaignOpened(
        uint256 indexed id,
        Tier tier,
        Tier baselineTier,
        bool reportAccepted,
        uint8 reportTier,
        uint256 flags,
        uint64 fundingDeadline
    );

    event Contributed(uint256 indexed id, address indexed backer, uint256 amount, uint256 raised);
    event CampaignFinalized(uint256 indexed id, State state, uint256 raised);
    event Withdrawn(address indexed account, address indexed to, uint256 amount);
    event Exited(uint256 indexed id, address indexed backer, uint256 shares, uint256 payout);
    event ReleaseRequested(uint256 indexed id, uint256 trancheNumber, uint64 claimableAt);
    event TrancheClaimed(uint256 indexed id, uint256 trancheNumber, uint256 amount, bool completed);
    event CampaignAbandoned(uint256 indexed id, uint256 liveShares, uint256 bondPool);
    event BondShareCredited(uint256 indexed id, address indexed backer, uint256 amount);
    event BondReclaimed(uint256 indexed id, uint256 amount);

    error Reentrancy();
    error FundingClosed();
    error FundingStillOpen();
    error CreatorCannotContribute();
    error AmountBelowMinimum();
    error GoalExceeded();
    error ZeroAddress();
    error NothingOwed();
    error NotABacker();
    error AlreadyExited();
    error NotCreator();
    error ReleaseAlreadyPending();
    error NoReleasePending();
    error ReleaseWindowOpen();
    error NothingToRelease();
    error NotIdleLongEnough();
    error NoBackersLeft();
    error BondNotReclaimable();
    error BondAlreadySettled();
    error ZeroAuditor();
    error UnknownCampaign();
    error WrongState();
    error ReportWindowClosed();
    error ReportWindowOpen();
    error ReportCampaignMismatch();
    error ReportContentMismatch();
    error ReportPolicyMismatch();
    error InvalidTier();
    error InvalidReportTimes();
    error ReportValidityTooLong();
    error ReportExpired();
    error BadSignature();
    error InvalidSigner();
    error TokenHasNoCode();
    error ParameterBelowFloor(bytes32 name);
    error ParameterAboveCeiling(bytes32 name);
    error TimestampOutOfRange();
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

    constructor(IERC20Min token_, address auditor_, Params memory p) {
        if (address(token_).code.length == 0) revert TokenHasNoCode();
        if (auditor_ == address(0)) revert ZeroAuditor();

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

        // Upper bounds keep deployment windows practical and prevent excessive deadlines.
        if (p.reportWindow > MAX_REPORT_WINDOW) revert ParameterAboveCeiling("reportWindow");
        if (p.minDuration > MAX_CAMPAIGN_DURATION) {
            revert ParameterAboveCeiling("minDuration");
        }
        if (p.maxDuration > MAX_CAMPAIGN_DURATION) {
            revert ParameterAboveCeiling("maxDuration");
        }
        if (p.idleLimit > MAX_IDLE_LIMIT) revert ParameterAboveCeiling("idleLimit");
        if (p.challengeLow > MAX_CHALLENGE_WINDOW) {
            revert ParameterAboveCeiling("challengeLow");
        }
        if (p.challengeMedium > MAX_CHALLENGE_WINDOW) {
            revert ParameterAboveCeiling("challengeMedium");
        }
        if (p.challengeHigh > MAX_CHALLENGE_WINDOW) {
            revert ParameterAboveCeiling("challengeHigh");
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
        // A creator who requests promptly must be able to claim before anyone can abandon them.
        if (p.idleLimit <= p.challengeHigh) revert InvalidParameterRange("idleLimit");

        token = token_;
        auditor = auditor_;
        _cachedChainId = block.chainid;
        _cachedDomainSeparator = _buildDomainSeparator();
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
        uint64 deadline = _timestampAfter(reportWindow);

        id = ++campaignCount;
        _campaigns[id] = Campaign({
            creator: msg.sender,
            state: State.PendingReport,
            baselineTier: base,
            tier: base,
            reportAccepted: false,
            createdAt: _timestamp64(),
            reportDeadline: deadline,
            duration: duration,
            openedAt: 0,
            deadline: 0,
            goal: goal,
            bond: bond,
            contentHash: contentHash,
            flags: 0,
            raised: 0,
            locked: 0,
            liveShares: 0,
            backerCount: 0,
            lastProgressAt: 0,
            tranchesClaimed: 0,
            releasePending: false,
            claimableAt: 0,
            exitCount: 0,
            bondHeld: bond,
            liveSharesAtAbandon: 0,
            bondSettled: false
        });

        _pull(msg.sender, bond);

        emit CampaignCreated(id, msg.sender, goal, duration, bond, contentHash, base, deadline);
    }

    /*//////////////////////////////////////////////////////////////
                         C2: REPORT AND OPENING
    //////////////////////////////////////////////////////////////*/

    /// @notice Open a campaign with the auditor's signed report. Anyone may submit it (creator, relayer).
    /// @dev Final tier is max(baseline, report): a report can raise risk, never lower it (TIER-2). The
    ///      report must match this campaign, its content hash and the policy version, must be unexpired,
    ///      and must be signed by the current auditor (AUTH-1). One report per campaign, only while PendingReport.
    function submitReport(uint256 id, Report calldata report, bytes calldata signature)
        external
        nonReentrant
    {
        Campaign storage c = _pending(id);
        if (block.timestamp > c.reportDeadline) revert ReportWindowClosed();
        if (report.campaignId != id) revert ReportCampaignMismatch();
        if (report.contentHash != c.contentHash) revert ReportContentMismatch();
        if (report.policyVersion != POLICY_VERSION) revert ReportPolicyMismatch();
        if (report.tier > uint8(Tier.High)) revert InvalidTier();
        if (report.expiry < report.issuedAt) revert InvalidReportTimes();
        if (report.expiry - report.issuedAt > MAX_REPORT_VALIDITY) revert ReportValidityTooLong();
        if (block.timestamp > report.expiry) revert ReportExpired();

        if (_recover(reportDigest(report), signature) != auditor) revert InvalidSigner();

        Tier reportTier = Tier(report.tier);
        Tier finalTier = reportTier > c.baselineTier ? reportTier : c.baselineTier;
        c.reportAccepted = true;
        c.flags = report.flags;
        _open(id, c, finalTier, report.tier);
    }

    /// @notice Fallback when no report arrived in time: opens the campaign as High (TIER-3).
    /// @dev Only after the report window has fully elapsed, so exactly one of this and submitReport can run at any instant.
    function openWithoutReport(uint256 id) external nonReentrant {
        Campaign storage c = _pending(id);
        if (block.timestamp <= c.reportDeadline) revert ReportWindowOpen();
        _open(id, c, Tier.High, 0);
    }

    /// @notice The EIP-712 digest the auditor must sign for a report (see docs/vectors/report-v1.json).
    function reportDigest(Report calldata report) public view returns (bytes32) {
        return _digest(domainSeparator(), report);
    }

    function domainSeparator() public view returns (bytes32) {
        return block.chainid == _cachedChainId ? _cachedDomainSeparator : _buildDomainSeparator();
    }

    /*//////////////////////////////////////////////////////////////
                       C3: FUNDING, FINALIZE, LEDGER
    //////////////////////////////////////////////////////////////*/

    /// @notice Contribute tokens to an Open campaign (approve first). The creator cannot contribute.
    function contribute(uint256 id, uint256 amount) external nonReentrant {
        Campaign storage c = _contributable(id, msg.sender, amount);
        _record(id, c, msg.sender, amount);
        _pull(msg.sender, amount);
    }

    /// @notice One-transaction contribution with the backer's EIP-3009 signature. Anyone may relay it.
    /// @dev The token nonce must equal keccak256(abi.encode(id, salt)), so the signature cannot be moved to
    ///      another campaign. The token itself only lets this contract (the payee) submit it.
    function contributeWithAuthorization(uint256 id, uint256 amount, Authorization calldata a)
        external
        nonReentrant
    {
        Campaign storage c = _contributable(id, a.from, amount);
        _record(id, c, a.from, amount);
        _receiveWithAuthorization(id, amount, a);
    }

    /// @notice Close funding: Active if the goal is met, Failed if the deadline passed short of it.
    function finalize(uint256 id) external nonReentrant {
        Campaign storage c = _campaigns[id];
        if (c.state == State.None) revert UnknownCampaign();
        if (c.state != State.Open) revert WrongState();
        if (c.raised == c.goal) {
            c.state = State.Active;
        } else if (block.timestamp >= c.deadline) {
            c.state = State.Failed;
        } else {
            revert FundingStillOpen();
        }
        c.liveShares = c.raised;
        c.lastProgressAt = _timestamp64();
        emit CampaignFinalized(id, c.state, c.raised);
    }

    /// @notice Pay out everything credited to the caller, to any address the caller chooses.
    /// @dev The balance is zeroed before the token is called (ACC-7). If the token refuses this
    ///      destination, only this call fails; choose another `to` and retry (AUTH-3).
    function withdraw(address to) external nonReentrant {
        if (to == address(0)) revert ZeroAddress();
        uint256 amount = owed[msg.sender];
        if (amount == 0) revert NothingOwed();
        owed[msg.sender] = 0;
        totalOwed -= amount;
        _push(to, amount);
        emit Withdrawn(msg.sender, to, amount);
    }

    /*//////////////////////////////////////////////////////////////
                           C4: EXITS AND REFUNDS
    //////////////////////////////////////////////////////////////*/

    /// @notice Leave a Failed, Active or Abandoned campaign and take your share of what is still locked.
    /// @dev Payout = contribution * (10000 - released bps) / 10000, rounded down. A failed campaign has released
    ///      nothing, so the refund is 100%. The last backer out also takes the rounding dust. In an Abandoned
    ///      campaign each backer also receives a share of the creator's bond, proportional to their stake when the
    ///      campaign was abandoned. Everything is credited to the pull ledger; no token moves here (D-2).
    ///      One exit per backer (ACC-4).
    function exit(uint256 id) external nonReentrant {
        Campaign storage c = _campaigns[id];
        if (c.state == State.None) revert UnknownCampaign();
        if (!_exitable(c.state)) revert WrongState();
        uint256 shares = contributions[id][msg.sender];
        if (shares == 0) revert NotABacker();
        if (exited[id][msg.sender]) revert AlreadyExited();

        uint256 payout;
        if (shares == c.liveShares) {
            payout = c.locked;
        } else {
            payout = (shares * (BPS - _released(c))) / BPS;
        }
        uint256 bondShare;
        if (c.state == State.Abandoned) {
            if (shares == c.liveShares) {
                bondShare = c.bondHeld;
            } else {
                bondShare = (shares * c.bond) / c.liveSharesAtAbandon;
            }
        }

        exited[id][msg.sender] = true;
        c.liveShares -= shares;
        c.exitCount += 1;
        c.locked -= payout;
        c.bondHeld -= bondShare;
        _credit(msg.sender, payout + bondShare);
        emit Exited(id, msg.sender, shares, payout);
        if (bondShare > 0) emit BondShareCredited(id, msg.sender, bondShare);
    }

    /*//////////////////////////////////////////////////////////////
                             C5: TRANCHE RELEASE
    //////////////////////////////////////////////////////////////*/

    /// @notice Creator asks for the next tranche. Backers now have the tier's challenge window to exit.
    function requestRelease(uint256 id) external nonReentrant {
        Campaign storage c = _creatorCampaign(id);
        if (c.releasePending) revert ReleaseAlreadyPending();
        c.releasePending = true;
        c.claimableAt = _timestampAfter(challengeWindow(c.tier));
        c.lastProgressAt = _timestamp64();
        emit ReleaseRequested(id, uint256(c.tranchesClaimed) + 1, c.claimableAt);
    }

    /// @notice Creator collects the requested tranche once the challenge window has passed.
    /// @dev The amount is computed now, from the backers who are still in, so exits during the window shrink it.
    ///      It is credited to the pull ledger. The last tranche sweeps whatever is still locked and completes the
    ///      campaign (and may credit the creator's history).
    function claimTranche(uint256 id) external nonReentrant {
        Campaign storage c = _creatorCampaign(id);
        if (!c.releasePending) revert NoReleasePending();
        if (block.timestamp < c.claimableAt) revert ReleaseWindowOpen();

        uint256 amount = _nextAmount(c);
        c.locked -= amount;
        c.tranchesClaimed += 1;
        c.releasePending = false;
        c.claimableAt = 0;
        c.lastProgressAt = _timestamp64();
        _credit(c.creator, amount);

        bool completed = c.tranchesClaimed == schedule(c.tier).length;
        if (completed) {
            c.state = State.Completed;
            _creditHistory(c);
        }
        emit TrancheClaimed(id, c.tranchesClaimed, amount, completed);
    }

    /// @notice What the creator would receive if the next tranche were claimed right now.
    function nextRelease(uint256 id) external view returns (uint256) {
        return _nextAmount(_campaigns[id]);
    }

    /*//////////////////////////////////////////////////////////////
                         C6: ABANDONMENT AND THE BOND
    //////////////////////////////////////////////////////////////*/

    /// @notice Anyone can declare an Active campaign abandoned once its creator has been idle for too long.
    /// @dev "Idle" means no finalize, request or claim for more than `idleLimit`. The bond then goes to the backers
    ///      still in (they collect their shares when they exit), the creator's record shows an abandonment, and
    ///      the bond can never be returned to the creator (SAFE-4).
    function markAbandoned(uint256 id) external nonReentrant {
        Campaign storage c = _campaigns[id];
        if (c.state == State.None) revert UnknownCampaign();
        if (c.state != State.Active) revert WrongState();
        if (block.timestamp <= uint256(c.lastProgressAt) + idleLimit) revert NotIdleLongEnough();
        if (c.liveShares == 0) revert NoBackersLeft();

        c.state = State.Abandoned;
        c.liveSharesAtAbandon = c.liveShares;
        c.bondSettled = true;
        c.releasePending = false;
        c.claimableAt = 0;
        _history[c.creator].abandoned += 1;
        emit CampaignAbandoned(id, c.liveShares, c.bondHeld);
    }

    /// @notice The creator takes their bond back when the campaign completed, failed, or no backer is left.
    /// @dev Never possible for an Abandoned campaign, and only once: a bond is returned or distributed, never both.
    function reclaimBond(uint256 id) external nonReentrant {
        Campaign storage c = _campaigns[id];
        if (c.state == State.None) revert UnknownCampaign();
        if (c.creator != msg.sender) revert NotCreator();
        bool noBackersLeft = c.state == State.Active && c.liveShares == 0;
        bool reclaimable = c.state == State.Completed || c.state == State.Failed || noBackersLeft;
        if (!reclaimable) revert BondNotReclaimable();
        if (c.bondSettled) revert BondAlreadySettled();

        c.bondSettled = true;
        uint256 amount = c.bondHeld;
        c.bondHeld = 0;
        _credit(c.creator, amount);
        emit BondReclaimed(id, amount);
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

    function _pending(uint256 id) private view returns (Campaign storage c) {
        c = _campaigns[id];
        if (c.state == State.None) revert UnknownCampaign();
        if (c.state != State.PendingReport) revert WrongState();
    }

    function _open(uint256 id, Campaign storage c, Tier finalTier, uint8 reportTier) private {
        c.tier = finalTier;
        c.state = State.Open;
        c.openedAt = _timestamp64();
        c.deadline = _timestampAfter(c.duration);
        emit CampaignOpened(
            id, finalTier, c.baselineTier, c.reportAccepted, reportTier, c.flags, c.deadline
        );
    }

    function _buildDomainSeparator() private view returns (bytes32) {
        return keccak256(
            abi.encode(
                EIP712_DOMAIN_TYPEHASH, NAME_HASH, VERSION_HASH, block.chainid, address(this)
            )
        );
    }

    function _digest(bytes32 domainSep, Report memory r) internal pure returns (bytes32) {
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

    /// @dev Strict recovery: 65 bytes, v of 27 or 28, low s, and never the zero address.
    function _recover(bytes32 digest, bytes calldata sig) private pure returns (address signer) {
        if (sig.length != 65) revert BadSignature();
        bytes32 r = bytes32(sig[0:32]);
        bytes32 s = bytes32(sig[32:64]);
        uint8 v = uint8(sig[64]);
        if (uint256(s) > HALF_ORDER || (v != 27 && v != 28)) revert BadSignature();
        signer = ecrecover(digest, v, r, s);
        if (signer == address(0)) revert BadSignature();
    }

    /// @dev Shared guard for the creator's release functions: an Active campaign, its creator, and backers left.
    function _creatorCampaign(uint256 id) private view returns (Campaign storage c) {
        c = _campaigns[id];
        if (c.state == State.None) revert UnknownCampaign();
        if (c.state != State.Active) revert WrongState();
        if (msg.sender != c.creator) revert NotCreator();
        if (c.liveShares == 0) revert NothingToRelease();
    }

    /// @dev Next tranche: liveShares * (next cumulative - previous cumulative) / 10000, rounded down. The last
    ///      tranche takes everything still locked, so no dust is stranded.
    function _nextAmount(Campaign storage c) private view returns (uint256) {
        uint16[] memory sch = schedule(c.tier);
        uint8 k = c.tranchesClaimed;
        if (k >= sch.length) return 0;
        if (k == sch.length - 1) return c.locked;
        uint256 previous = k == 0 ? 0 : sch[k - 1];
        return (c.liveShares * (sch[k] - previous)) / BPS;
    }

    /// @dev History credit (TIER-6): at completion, enough backers must still be in with enough stake. Backers
    ///      who exited do not count, so opening a campaign and walking away earns nothing.
    function _creditHistory(Campaign storage c) private {
        if (c.backerCount - c.exitCount >= historyMinBackers && c.liveShares >= historyMinRaised) {
            History storage h = _history[c.creator];
            h.completed += 1;
            if (c.goal > h.largestCompletedGoal) h.largestCompletedGoal = c.goal;
        }
    }

    function _exitable(State st) private pure returns (bool) {
        return st == State.Failed || st == State.Active || st == State.Abandoned;
    }

    /// @dev Cumulative basis points of each backer's contribution already released to the creator.
    function _released(Campaign storage c) private view returns (uint256) {
        uint8 k = c.tranchesClaimed;
        if (k == 0) return 0;
        return schedule(c.tier)[k - 1];
    }

    /// @dev Credit a payout to the pull ledger. Only later increments (exit, claim, bond) call this.
    function _credit(address to, uint256 amount) internal {
        owed[to] += amount;
        totalOwed += amount;
    }

    /// @dev Checks shared by both contribution paths. Boundaries are exact (SAFE-6).
    function _contributable(uint256 id, address backer, uint256 amount)
        private
        view
        returns (Campaign storage c)
    {
        c = _campaigns[id];
        if (c.state == State.None) revert UnknownCampaign();
        if (c.state != State.Open) revert WrongState();
        if (block.timestamp >= c.deadline) revert FundingClosed();
        if (backer == address(0)) revert ZeroAddress();
        if (backer == c.creator) revert CreatorCannotContribute();
        if (amount < minContribution) revert AmountBelowMinimum();
        if (c.raised + amount > c.goal) revert GoalExceeded();
    }

    function _record(uint256 id, Campaign storage c, address backer, uint256 amount) private {
        if (contributions[id][backer] == 0) c.backerCount += 1;
        contributions[id][backer] += amount;
        c.raised += amount;
        c.locked += amount;
        emit Contributed(id, backer, amount, c.raised);
    }

    function _balance() private view returns (uint256) {
        return token.balanceOf(address(this));
    }

    /// @dev Never narrow a chain timestamp or store a deadline that does not fit in uint64.
    function _timestamp64() private view returns (uint64) {
        if (block.timestamp > type(uint64).max) revert TimestampOutOfRange();
        return uint64(block.timestamp);
    }

    function _timestampAfter(uint64 delaySeconds) private view returns (uint64) {
        uint256 maxTimestamp = type(uint64).max;
        uint256 delay = uint256(delaySeconds);
        if (block.timestamp > maxTimestamp - delay) revert TimestampOutOfRange();
        return uint64(block.timestamp + delay);
    }

    /// @dev Pull tokens in; the exact amount must arrive (ACC-6).
    function _pull(address from, uint256 amount) internal {
        uint256 balanceBefore = _balance();
        _callToken(abi.encodeCall(IERC20Min.transferFrom, (from, address(this), amount)));
        _requireReceived(balanceBefore, amount);
    }

    function _receiveWithAuthorization(uint256 id, uint256 amount, Authorization calldata a)
        private
    {
        uint256 balanceBefore = _balance();
        bytes32 nonce = keccak256(abi.encode(id, a.salt));
        (bool ok,) = address(token)
            .call(
                abi.encodeCall(
                    IERC3009.receiveWithAuthorization,
                    (
                        a.from,
                        address(this),
                        amount,
                        a.validAfter,
                        a.validBefore,
                        nonce,
                        a.v,
                        a.r,
                        a.s
                    )
                )
            );
        if (!ok) revert TokenTransferFailed();
        _requireReceived(balanceBefore, amount);
    }

    /// @dev Push tokens out; both the contract debit and recipient credit must be exact.
    function _push(address to, uint256 amount) private {
        uint256 balanceBefore = _balance();
        uint256 recipientBefore = token.balanceOf(to);
        _callToken(abi.encodeCall(IERC20Min.transfer, (to, amount)));
        uint256 balanceAfter = _balance();
        uint256 recipientAfter = token.balanceOf(to);

        bool exactDebit = balanceBefore >= balanceAfter && balanceBefore - balanceAfter == amount;
        bool exactReceipt =
            recipientAfter >= recipientBefore && recipientAfter - recipientBefore == amount;
        if (!exactDebit || !exactReceipt) revert UnexpectedTransferAmount();
    }

    function _requireReceived(uint256 balanceBefore, uint256 amount) private view {
        uint256 balanceAfter = _balance();
        bool exact = balanceAfter >= balanceBefore && balanceAfter - balanceBefore == amount;
        if (!exact) revert UnexpectedTransferAmount();
    }

    /// @dev Low-level call so tokens that return nothing still work; false or a malformed return reverts.
    function _callToken(bytes memory data) private {
        (bool ok, bytes memory ret) = address(token).call(data);
        bool badReturn = ret.length != 0 && (ret.length != 32 || !abi.decode(ret, (bool)));
        if (!ok || badReturn) revert TokenTransferFailed();
    }
}
