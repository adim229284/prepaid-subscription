// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title PrepaidSubscription
/// @notice Sells prepaid blocks of service time and tracks per-account expiry.
/// @dev Prices are quoted in wei per period. Payments stay in the contract
///      until the owner withdraws them; credited time is never refunded.
interface ISubscriptionLedger {
    /// @notice True while `account` holds unexpired prepaid time.
    function active(address account) external view returns (bool);

    /// @notice Unix timestamp at which `account`'s prepaid time lapses.
    function expiresAt(address account) external view returns (uint64);
}

/// @notice Pure arithmetic shared by {PrepaidSubscription}.
library PlanMath {
    /// @notice Whole periods a payment buys at `unitPrice` wei per period.
    /// @dev Returns zero when the payment cannot cover a single period.
    function periodsFor(uint256 amount, uint256 unitPrice) internal pure returns (uint256) {
        if (unitPrice == 0) {
            return 0;
        }
        return amount / unitPrice;
    }

    /// @notice Extends `from` by `periods` blocks of `periodSeconds`.
    /// @dev Reverts instead of wrapping past the uint64 timestamp horizon.
    function extend(uint64 from, uint256 periods, uint64 periodSeconds) internal pure returns (uint64) {
        uint256 total = uint256(from) + periods * uint256(periodSeconds);
        require(total <= type(uint64).max, "horizon overflow");
        return uint64(total);
    }
}

/// @notice Period-based prepaid subscription ledger with admin-managed plans.
/// @dev Plan identifiers start at 1, so a zero id always means "no plan".
contract PrepaidSubscription is ISubscriptionLedger {
    /// @notice Static description of a purchasable plan.
    struct Plan {
        string name;
        uint64 periodSeconds;
        uint96 priceWei;
        bool enabled;
        uint64 createdAt;
    }

    /// @notice Flattened plan record returned by {planInfo}.
    struct PlanView {
        uint256 id;
        string name;
        uint64 periodSeconds;
        uint96 priceWei;
        bool enabled;
    }

    /// @notice Shortest period accepted by {createPlan} (one hour).
    uint64 public constant MIN_PERIOD = 1 hours;
    /// @notice Longest period accepted by {createPlan} (one year).
    uint64 public constant MAX_PERIOD = 365 days;
    /// @notice Maximum plan name length in bytes.
    uint256 public constant MAX_NAME_BYTES = 48;

    address public immutable owner;
    bool public paused;
    uint256 public nextPlanId = 1;
    uint256 public collectedWei;

    mapping(uint256 => Plan) private _plans;
    mapping(address => uint64) private _expiry;
    mapping(address => uint256) private _planOf;
    mapping(address => uint256) private _periodsBought;

    event PlanCreated(uint256 indexed planId, string name, uint64 periodSeconds, uint96 priceWei);
    event PlanUpdated(uint256 indexed planId, uint64 periodSeconds, uint96 priceWei, bool enabled);
    event SubscriptionExtended(
        address indexed account, uint256 indexed planId, uint256 periods, uint64 expiry, uint256 paidWei
    );
    event Granted(address indexed account, uint256 periods, uint64 expiry);
    event PausedChanged(bool paused);
    event Withdrawal(address indexed to, uint256 amountWei);

    error NotOwner(address caller);
    error ContractPaused();
    error UnknownPlan(uint256 planId);
    error PlanDisabled(uint256 planId);
    error InvalidPlan(string reason);
    error InvalidPayment(uint256 sentWei, uint256 priceWei);
    error ZeroAddress();
    error InsufficientBalance(uint256 requested, uint256 available);

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner(msg.sender);
        _;
    }

    modifier whenLive() {
        if (paused) revert ContractPaused();
        _;
    }

    constructor() {
        owner = msg.sender;
    }

    /// @notice Creates a purchasable plan.
    /// @param name Human readable label, 1 to 48 bytes.
    /// @param periodSeconds Length of one prepaid block.
    /// @param priceWei Price of one block, in wei.
    /// @return planId Identifier assigned to the new plan.
    function createPlan(string calldata name, uint64 periodSeconds, uint96 priceWei)
        external
        onlyOwner
        returns (uint256 planId)
    {
        _checkPlan(name, periodSeconds, priceWei);
        planId = nextPlanId++;
        _plans[planId] = Plan({
            name: name,
            periodSeconds: periodSeconds,
            priceWei: priceWei,
            enabled: true,
            createdAt: uint64(block.timestamp)
        });
        emit PlanCreated(planId, name, periodSeconds, priceWei);
    }

    /// @notice Rewrites price, period length or availability of a plan.
    /// @dev Existing credits keep the period length they were bought under.
    function updatePlan(uint256 planId, uint64 periodSeconds, uint96 priceWei, bool enabled) external onlyOwner {
        Plan storage plan = _plans[planId];
        if (plan.createdAt == 0) revert UnknownPlan(planId);
        _checkPlan(plan.name, periodSeconds, priceWei);
        plan.periodSeconds = periodSeconds;
        plan.priceWei = priceWei;
        plan.enabled = enabled;
        emit PlanUpdated(planId, periodSeconds, priceWei, enabled);
    }

    /// @notice Buys whole prepaid periods of `planId` for the caller.
    /// @dev The payment must be an exact multiple of the plan price.
    function subscribe(uint256 planId) external payable whenLive returns (uint64 newExpiry) {
        Plan storage plan = _plans[planId];
        if (plan.createdAt == 0) revert UnknownPlan(planId);
        if (!plan.enabled) revert PlanDisabled(planId);
        uint256 periods = PlanMath.periodsFor(msg.value, plan.priceWei);
        if (periods == 0) revert InvalidPayment(msg.value, plan.priceWei);
        if (msg.value != periods * plan.priceWei) revert InvalidPayment(msg.value, plan.priceWei);
        newExpiry = _credit(msg.sender, planId, plan.periodSeconds, periods);
        collectedWei += msg.value;
        emit SubscriptionExtended(msg.sender, planId, periods, newExpiry, msg.value);
    }

    /// @notice Credits periods to `account` without taking payment.
    /// @dev Reuses the account's current plan, or `MIN_PERIOD` when none exists.
    function grant(address account, uint256 periods) external onlyOwner returns (uint64 newExpiry) {
        if (account == address(0)) revert ZeroAddress();
        if (periods == 0) revert InvalidPlan("zero periods");
        uint256 planId = _planOf[account];
        uint64 periodSeconds = planId == 0 ? MIN_PERIOD : _plans[planId].periodSeconds;
        newExpiry = _credit(account, planId, periodSeconds, periods);
        emit Granted(account, periods, newExpiry);
    }

    /// @inheritdoc ISubscriptionLedger
    function active(address account) external view returns (bool) {
        return _expiry[account] > block.timestamp;
    }

    /// @inheritdoc ISubscriptionLedger
    function expiresAt(address account) external view returns (uint64) {
        return _expiry[account];
    }

    /// @notice Whole periods left for `account` under its current plan.
    function periodsRemaining(address account) external view returns (uint256) {
        uint64 expiry = _expiry[account];
        if (expiry <= block.timestamp) {
            return 0;
        }
        uint256 planId = _planOf[account];
        uint64 periodSeconds = planId == 0 ? MIN_PERIOD : _plans[planId].periodSeconds;
        return (uint256(expiry) - block.timestamp) / periodSeconds;
    }

    /// @notice Batch helper returning one active flag per input address.
    function batchActive(address[] calldata accounts) external view returns (bool[] memory flags) {
        flags = new bool[](accounts.length);
        for (uint256 i = 0; i < accounts.length; i++) {
            flags[i] = _expiry[accounts[i]] > block.timestamp;
        }
    }

    /// @notice Flattened plan metadata; unknown ids return a zeroed record.
    function planInfo(uint256 planId) external view returns (PlanView memory info) {
        Plan storage plan = _plans[planId];
        info = PlanView({
            id: planId,
            name: plan.name,
            periodSeconds: plan.periodSeconds,
            priceWei: plan.priceWei,
            enabled: plan.enabled
        });
    }

    /// @notice Number of plans created so far.
    function planCount() external view returns (uint256) {
        return nextPlanId - 1;
    }

    /// @notice Compact account record: plan id, expiry and lifetime periods.
    function subscriptionOf(address account)
        external
        view
        returns (uint256 planId, uint64 expiry, uint256 periodsBought)
    {
        return (_planOf[account], _expiry[account], _periodsBought[account]);
    }

    /// @notice Blocks or unblocks new purchases without touching existing credits.
    function setPaused(bool next) external onlyOwner {
        paused = next;
        emit PausedChanged(next);
    }

    /// @notice Moves collected payments out of the contract.
    function withdraw(address payable to, uint256 amountWei) external onlyOwner {
        if (to == address(0)) revert ZeroAddress();
        uint256 available = address(this).balance;
        if (amountWei > available) revert InsufficientBalance(amountWei, available);
        collectedWei = collectedWei > amountWei ? collectedWei - amountWei : 0;
        emit Withdrawal(to, amountWei);
        (bool ok, ) = to.call{value: amountWei}("");
        require(ok, "transfer failed");
    }

    /// @dev Shared validation for plan creation and updates.
    function _checkPlan(string memory name, uint64 periodSeconds, uint96 priceWei) private pure {
        uint256 nameLen = bytes(name).length;
        if (nameLen == 0 || nameLen > MAX_NAME_BYTES) revert InvalidPlan("name length");
        if (periodSeconds < MIN_PERIOD || periodSeconds > MAX_PERIOD) revert InvalidPlan("period bounds");
        if (priceWei == 0) revert InvalidPlan("price is zero");
    }

    /// @dev Writes the expiry horizon and the per-account counters.
    function _credit(address account, uint256 planId, uint64 periodSeconds, uint256 periods)
        private
        returns (uint64 newExpiry)
    {
        uint64 current = _expiry[account];
        uint64 base = current > block.timestamp ? current : uint64(block.timestamp);
        newExpiry = PlanMath.extend(base, periods, periodSeconds);
        _expiry[account] = newExpiry;
        _planOf[account] = planId;
        _periodsBought[account] += periods;
    }
}
