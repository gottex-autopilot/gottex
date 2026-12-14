// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {GottexOrders} from "../contracts/GottexOrders.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {MockFeed} from "./mocks/MockFeed.sol";
import {MockRouter} from "./mocks/MockRouter.sol";
import {TestBase} from "./TestBase.sol";

contract GottexOrdersTest is TestBase {
    MockERC20 usdg;
    MockERC20 nvda;
    MockFeed feed;
    MockRouter router;
    GottexOrders gottex;

    address alice = address(0xA11CE);
    address keeper = address(0xBEEF);
    uint256 constant PRICE = 128_14000000; // $128.14, 8 dec
    uint64 expiry;

    function setUp() public {
        vm.warp(1_800_000_000);
        usdg = new MockERC20("USDG", 6);
        nvda = new MockERC20("NVDA", 18);
        feed = new MockFeed(int256(PRICE));
        router = new MockRouter(PRICE);
        GottexOrders.Asset[] memory assets = new GottexOrders.Asset[](1);
        assets[0] = GottexOrders.Asset(address(nvda), address(feed), 500);
        gottex = new GottexOrders(address(usdg), address(router), assets);
        expiry = uint64(block.timestamp + 365 days);
        usdg.mint(alice, 1_000_000e6);
        vm.prank(alice);
        usdg.approve(address(gottex), type(uint256).max);
    }

    function _dca(uint256 perExec, uint256 budget, uint64 interval) internal returns (uint256 id) {
        vm.prank(alice);
        id = gottex.createOrder(0, GottexOrders.Kind.DCA, perExec, budget, interval, 0, 100, expiry);
    }

    function test_CreateEscrowsBudget() public {
        uint256 id = _dca(100e6, 1000e6, 1 days);
        assertEq(usdg.balanceOf(address(gottex)), 1000e6, "escrow");
        (,,,, uint256 budget,,,,,, bool open) = gottex.orders(id);
        assertEq(budget, 1000e6, "budget");
        assertTrue(open, "open");
    }

    function test_DcaExecutePaysOwnerAndKeeper() public {
        uint256 id = _dca(100e6, 1000e6, 1 days);
        vm.prank(keeper);
        uint256 out = gottex.execute(id);
        uint256 expected = (100e6 * 1e20) / PRICE;
        assertEq(out, expected, "tokens out");
        assertEq(nvda.balanceOf(alice), expected, "owner receives stock");
        assertEq(usdg.balanceOf(keeper), 0.3e6, "keeper incentive 30bps");
        (,,,, uint256 budget,, uint64 nextExec,,,,) = gottex.orders(id);
        assertEq(budget, 1000e6 - 100.3e6, "budget after");
        assertEq(nextExec, uint64(block.timestamp + 1 days), "next slot");
    }

    function test_DcaNotDueReverts() public {
        uint256 id = _dca(100e6, 1000e6, 1 days);
        gottex.execute(id);
        vm.expectRevert(GottexOrders.NotDue.selector);
        gottex.execute(id);
    }

    function test_DcaCompletesAndRefundsDust() public {
        // Budget covers 2 executions + incentive + 5 USDG dust.
        uint256 id = _dca(100e6, 205.6e6, 1 hours);
        gottex.execute(id);
        vm.warp(block.timestamp + 1 hours);
        feed.set(int256(PRICE), block.timestamp);
        uint256 aliceBefore = usdg.balanceOf(alice);
        gottex.execute(id);
        (,,,, uint256 budget,,,,,, bool open) = gottex.orders(id);
        assertTrue(!open, "closed");
        assertEq(budget, 0, "zero budget");
        assertEq(usdg.balanceOf(alice) - aliceBefore, 5e6, "dust refunded");
    }

    function test_LimitExecutesAtOrBelowLimit() public {
        vm.prank(alice);
        uint256 id = gottex.createOrder(0, GottexOrders.Kind.Limit, 500e6, 600e6, 0, PRICE, 100, expiry);
        gottex.execute(id);
        assertTrue(nvda.balanceOf(alice) > 0, "filled");
        (,,,,,,,,,, bool open) = gottex.orders(id);
        assertTrue(!open, "limit completes in one fill");
    }

    function test_LimitNotMetReverts() public {
        vm.prank(alice);
        uint256 id = gottex.createOrder(0, GottexOrders.Kind.Limit, 500e6, 600e6, 0, PRICE - 1, 100, expiry);
        vm.expectRevert(GottexOrders.LimitNotMet.selector);
        gottex.execute(id);
    }

    function test_StaleFeedReverts() public {
        uint256 id = _dca(100e6, 1000e6, 1 days);
        vm.warp(block.timestamp + 27 hours); // weekend-stale
        vm.expectRevert(GottexOrders.StaleFeed.selector);
        gottex.execute(id);
    }

    function test_FreshFeedAfterWeekendExecutes() public {
        uint256 id = _dca(100e6, 1000e6, 1 days);
        vm.warp(block.timestamp + 64 hours); // Fri close -> Mon open
        feed.set(int256(PRICE), block.timestamp);
        gottex.execute(id);
        assertTrue(nvda.balanceOf(alice) > 0, "executed Monday");
    }

    function test_SlippageGuardRevertsOnPoolDrift() public {
        uint256 id = _dca(100e6, 1000e6, 1 days);
        router.setPrice(PRICE * 2); // pool twice oracle: beyond 1% bound
        vm.expectRevert();
        gottex.execute(id);
        (,,,, uint256 budget,,,,,, bool open) = gottex.orders(id);
        assertEq(budget, 1000e6, "budget untouched");
        assertTrue(open, "still open");
    }

    function test_CancelRefundsOwnerAnyTime() public {
        uint256 id = _dca(100e6, 1000e6, 1 days);
        gottex.execute(id);
        uint256 before = usdg.balanceOf(alice);
        vm.prank(alice);
        gottex.cancelOrder(id);
        assertEq(usdg.balanceOf(alice) - before, 899.7e6, "full remaining refund");
        assertEq(usdg.balanceOf(address(gottex)), 0, "contract empty");
    }

    function test_ExpiredCannotExecuteButCanCancel() public {
        vm.prank(alice);
        uint256 id = gottex.createOrder(
            0, GottexOrders.Kind.DCA, 100e6, 1000e6, 1 days, 0, 100, uint64(block.timestamp + 1 hours)
        );
        vm.warp(block.timestamp + 2 hours);
        feed.set(int256(PRICE), block.timestamp);
        vm.expectRevert(GottexOrders.Expired.selector);
        gottex.execute(id);
        vm.prank(alice);
        gottex.cancelOrder(id);
        assertEq(usdg.balanceOf(address(gottex)), 0, "refunded after expiry");
    }

    function test_CreateValidation() public {
        vm.startPrank(alice);
        vm.expectRevert(GottexOrders.BadAsset.selector);
        gottex.createOrder(1, GottexOrders.Kind.DCA, 100e6, 1000e6, 1 days, 0, 100, expiry);
        vm.expectRevert(GottexOrders.BadAmount.selector);
        gottex.createOrder(0, GottexOrders.Kind.DCA, 0.5e6, 1000e6, 1 days, 0, 100, expiry);
        vm.expectRevert(GottexOrders.BadAmount.selector);
        gottex.createOrder(0, GottexOrders.Kind.DCA, 100e6, 100e6, 1 days, 0, 100, expiry); // no incentive room
        vm.expectRevert(GottexOrders.BadInterval.selector);
        gottex.createOrder(0, GottexOrders.Kind.DCA, 100e6, 1000e6, 59 minutes, 0, 100, expiry);
        vm.expectRevert(GottexOrders.BadSlippage.selector);
        gottex.createOrder(0, GottexOrders.Kind.DCA, 100e6, 1000e6, 1 days, 0, 1001, expiry);
        vm.expectRevert(GottexOrders.BadLimitPrice.selector);
        gottex.createOrder(0, GottexOrders.Kind.Limit, 100e6, 1000e6, 0, 0, 100, expiry);
        vm.expectRevert(GottexOrders.BadExpiry.selector);
        gottex.createOrder(0, GottexOrders.Kind.DCA, 100e6, 1000e6, 1 days, 0, 100, uint64(block.timestamp));
        vm.stopPrank();
    }

    function test_OverdueOrderDoesNotBurst() public {
        uint256 id = _dca(100e6, 1000e6, 1 days);
        vm.warp(block.timestamp + 10 days);
        feed.set(int256(PRICE), block.timestamp);
        gottex.execute(id);
        vm.expectRevert(GottexOrders.NotDue.selector);
        gottex.execute(id);
    }
}
