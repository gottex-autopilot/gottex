// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "./interfaces/IERC20.sol";
import {IAggregatorV3} from "./interfaces/IAggregatorV3.sol";
import {ISwapRouter02} from "./interfaces/ISwapRouter02.sol";

/// @title GottexOrders — stock autopilot: DCA and limit orders for canonical
///        Robinhood stock tokens, paid in USDG, executed through Uniswap V3,
///        guarded by Chainlink feeds.
/// @notice No owner, no pause, no upgrade, no sweep. The asset list, USDG and
///         router are immutable. An order owner can cancel and withdraw the
///         remaining budget at any time; nobody else can touch it. Execution
///         is permissionless and pays the executor a fixed incentive from the
///         order budget. Stock tokens always go directly to the order owner.
/// @dev Unaudited. Escrowed budgets sit in this contract while orders are
///      open; that custody risk is documented in design.md.
contract GottexOrders {
    enum Kind {
        DCA,
        Limit
    }

    struct Asset {
        address token; // canonical stock token, 18 decimals
        address feed; // Chainlink feed, 8 decimals, price of ONE token
        uint24 poolFee; // Uniswap V3 fee tier of the USDG pool
    }

    struct Order {
        address owner;
        uint8 assetIdx;
        Kind kind;
        uint256 amountPerExec; // USDG (6 dec) spent per execution, incentive excluded
        uint256 budget; // remaining USDG escrowed
        uint64 interval; // DCA seconds between executions (0 for Limit)
        uint64 nextExec; // earliest next execution time
        uint64 expiry; // order cannot execute at/after this time
        uint256 limitPrice8; // Limit only: max oracle price, 8 decimals
        uint16 maxSlippageBps; // worst fill vs oracle the owner accepts
        bool open;
    }

    uint256 public constant EXECUTOR_BPS = 30; // 0.30% of executed amount
    uint256 public constant MAX_FEED_AGE = 26 hours;
    uint16 public constant MAX_SLIPPAGE_BPS = 1000; // 10% hard cap
    uint64 public constant MIN_INTERVAL = 1 hours;
    uint256 public constant MIN_AMOUNT_PER_EXEC = 1e6; // 1 USDG

    IERC20 public immutable usdg;
    ISwapRouter02 public immutable router;
    Asset[] public assets;

    Order[] public orders;
    uint256 private _lock = 1;

    event OrderCreated(
        uint256 indexed orderId, address indexed owner, uint8 assetIdx, Kind kind, uint256 amountPerExec, uint256 budget
    );
    event OrderExecuted(
        uint256 indexed orderId, address indexed executor, uint256 usdgSpent, uint256 incentive, uint256 tokensOut, uint256 oraclePrice8
    );
    event OrderCancelled(uint256 indexed orderId, uint256 refunded);
    event OrderCompleted(uint256 indexed orderId, uint256 refunded);

    error Reentrancy();
    error BadAsset();
    error BadAmount();
    error BadInterval();
    error BadExpiry();
    error BadSlippage();
    error BadLimitPrice();
    error DepositMismatch();
    error NotOwner();
    error OrderClosed();
    error NotDue();
    error Expired();
    error StaleFeed();
    error BadFeedPrice();
    error LimitNotMet();
    error TransferFailed();

    modifier nonReentrant() {
        if (_lock != 1) revert Reentrancy();
        _lock = 2;
        _;
        _lock = 1;
    }

    constructor(address usdg_, address router_, Asset[] memory assets_) {
        if (usdg_ == address(0) || router_ == address(0) || assets_.length == 0) revert BadAsset();
        usdg = IERC20(usdg_);
        router = ISwapRouter02(router_);
        for (uint256 i = 0; i < assets_.length; i++) {
            if (assets_[i].token == address(0) || assets_[i].feed == address(0)) revert BadAsset();
            assets.push(assets_[i]);
        }
    }

    function assetCount() external view returns (uint256) {
        return assets.length;
    }

    function orderCount() external view returns (uint256) {
        return orders.length;
    }

    /// @notice Create an order, escrowing `budget` USDG.
    /// @param kind DCA (repeat every interval) or Limit (once, at/below limit).
    /// @param amountPerExec USDG spent per execution, incentive excluded.
    /// @param budget Total USDG escrowed; must cover at least one execution
    ///        plus its incentive.
    /// @param interval DCA seconds between executions (>= 1 hour); 0 for Limit.
    /// @param limitPrice8 Limit only: maximum oracle price (8 decimals).
    /// @param maxSlippageBps Worst acceptable fill versus oracle (<= 1000).
    /// @param expiry Unix time after which the order can no longer execute.
    function createOrder(
        uint8 assetIdx,
        Kind kind,
        uint256 amountPerExec,
        uint256 budget,
        uint64 interval,
        uint256 limitPrice8,
        uint16 maxSlippageBps,
        uint64 expiry
    ) external nonReentrant returns (uint256 orderId) {
        if (assetIdx >= assets.length) revert BadAsset();
        if (amountPerExec < MIN_AMOUNT_PER_EXEC) revert BadAmount();
        if (budget < amountPerExec + _incentive(amountPerExec)) revert BadAmount();
        if (maxSlippageBps > MAX_SLIPPAGE_BPS) revert BadSlippage();
        if (expiry <= block.timestamp) revert BadExpiry();
        if (kind == Kind.DCA) {
            if (interval < MIN_INTERVAL) revert BadInterval();
        } else {
            if (limitPrice8 == 0) revert BadLimitPrice();
            interval = 0;
        }

        uint256 before = usdg.balanceOf(address(this));
        if (!usdg.transferFrom(msg.sender, address(this), budget)) revert TransferFailed();
        if (usdg.balanceOf(address(this)) - before != budget) revert DepositMismatch();

        orderId = orders.length;
        orders.push(
            Order({
                owner: msg.sender,
                assetIdx: assetIdx,
                kind: kind,
                amountPerExec: amountPerExec,
                budget: budget,
                interval: interval,
                nextExec: uint64(block.timestamp),
                expiry: expiry,
                limitPrice8: limitPrice8,
                maxSlippageBps: maxSlippageBps,
                open: true
            })
        );
        emit OrderCreated(orderId, msg.sender, assetIdx, kind, amountPerExec, budget);
    }

    /// @notice Cancel an open order and withdraw the remaining budget.
    ///         Owner only, any time, no conditions.
    function cancelOrder(uint256 orderId) external nonReentrant {
        Order storage o = orders[orderId];
        if (!o.open) revert OrderClosed();
        if (msg.sender != o.owner) revert NotOwner();
        uint256 refund = o.budget;
        o.budget = 0;
        o.open = false;
        if (refund > 0 && !usdg.transfer(o.owner, refund)) revert TransferFailed();
        emit OrderCancelled(orderId, refund);
    }

    /// @notice Execute one due execution of an order. Permissionless.
    /// @dev Reverts (order stays open) when not due, expired, feed stale,
    ///      limit unmet, or the pool cannot fill within the owner's
    ///      slippage bound versus the oracle.
    function execute(uint256 orderId) external nonReentrant returns (uint256 tokensOut) {
        Order storage o = orders[orderId];
        if (!o.open) revert OrderClosed();
        if (block.timestamp >= o.expiry) revert Expired();
        if (block.timestamp < o.nextExec) revert NotDue();

        uint256 spend = o.amountPerExec;
        uint256 incentive = _incentive(spend);
        if (o.budget < spend + incentive) revert BadAmount();

        Asset memory asset = assets[o.assetIdx];
        uint256 price8 = _freshPrice(asset.feed);
        if (o.kind == Kind.Limit && price8 > o.limitPrice8) revert LimitNotMet();

        // Minimum output from oracle: tokens(18dec) = usdg(6dec) * 1e20 / price8.
        uint256 expected = (spend * 1e20) / price8;
        uint256 minOut = (expected * (10_000 - o.maxSlippageBps)) / 10_000;
        if (minOut == 0) revert BadAmount();

        // Effects before interactions.
        o.budget -= spend + incentive;
        bool completes = o.kind == Kind.Limit || o.budget < spend + incentive;
        uint256 refund;
        if (completes) {
            refund = o.budget;
            o.budget = 0;
            o.open = false;
        } else {
            o.nextExec += o.interval;
            if (o.nextExec <= block.timestamp) {
                // Long-overdue order: one execution per call, next slot is
                // one interval from now — never a burst.
                o.nextExec = uint64(block.timestamp) + o.interval;
            }
        }

        if (!usdg.approve(address(router), spend)) revert TransferFailed();
        tokensOut = router.exactInputSingle(
            ISwapRouter02.ExactInputSingleParams({
                tokenIn: address(usdg),
                tokenOut: asset.token,
                fee: asset.poolFee,
                recipient: o.owner,
                amountIn: spend,
                amountOutMinimum: minOut,
                sqrtPriceLimitX96: 0
            })
        );
        if (!usdg.approve(address(router), 0)) revert TransferFailed();

        if (incentive > 0 && !usdg.transfer(msg.sender, incentive)) revert TransferFailed();
        if (refund > 0 && !usdg.transfer(o.owner, refund)) revert TransferFailed();

        emit OrderExecuted(orderId, msg.sender, spend, incentive, tokensOut, price8);
        if (completes) emit OrderCompleted(orderId, refund);
    }

    /// @notice Current oracle price for an asset, reverting if stale/invalid.
    function freshPrice(uint8 assetIdx) external view returns (uint256 price8) {
        if (assetIdx >= assets.length) revert BadAsset();
        return _freshPrice(assets[assetIdx].feed);
    }

    function _incentive(uint256 spend) internal pure returns (uint256) {
        return (spend * EXECUTOR_BPS) / 10_000;
    }

    function _freshPrice(address feed) internal view returns (uint256 price8) {
        (, int256 answer,, uint256 updatedAt,) = IAggregatorV3(feed).latestRoundData();
        if (answer <= 0) revert BadFeedPrice();
        if (updatedAt == 0 || block.timestamp - updatedAt > MAX_FEED_AGE) revert StaleFeed();
        price8 = uint256(answer);
    }
}
