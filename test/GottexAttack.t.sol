// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {GottexOrders} from "../contracts/GottexOrders.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {MockFeed} from "./mocks/MockFeed.sol";
import {MockRouter} from "./mocks/MockRouter.sol";
import {TestBase} from "./TestBase.sol";

contract GottexAttackTest is TestBase {
    MockERC20 usdg;
    MockERC20 nvda;
    MockFeed feed;
    MockRouter router;
    GottexOrders gottex;
    address alice = address(0xA11CE);
    address mallory = address(0xBAD);
    uint256 constant PRICE = 128_14000000;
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

    function _order() internal returns (uint256) {
        vm.prank(alice);
        return gottex.createOrder(0, GottexOrders.Kind.DCA, 100e6, 1000e6, 1 days, 0, 100, expiry);
    }

    function test_StrangerCannotCancel() public {
        uint256 id = _order();
        vm.prank(mallory);
        vm.expectRevert(GottexOrders.NotOwner.selector);
        gottex.cancelOrder(id);
    }

    function test_ExecutorCannotRedirectOutput() public {
        uint256 id = _order();
        vm.prank(mallory);
        gottex.execute(id);
        assertEq(nvda.balanceOf(mallory), 0, "executor gets no stock");
        assertTrue(nvda.balanceOf(alice) > 0, "owner gets stock");
        assertEq(usdg.balanceOf(mallory), 0.3e6, "only fixed incentive");
    }

    function test_ReentrantRouterBlocked() public {
        uint256 id = _order();
        router.setReenter(address(gottex), abi.encodeWithSelector(GottexOrders.execute.selector, id));
        gottex.execute(id); // mock asserts reentry failed
        (,,,, uint256 budget,,,,,,) = gottex.orders(id);
        assertEq(budget, 899.7e6, "executed exactly once");
    }

    function test_ReentrantCancelBlocked() public {
        uint256 id = _order();
        router.setReenter(address(gottex), abi.encodeWithSelector(GottexOrders.cancelOrder.selector, id));
        gottex.execute(id);
        (,,,,,,,,,, bool open) = gottex.orders(id);
        assertTrue(open, "not cancelled mid-execution");
    }

    function test_FeeOnTransferDepositReverts() public {
        usdg.setFeeOnTransfer(true);
        vm.prank(alice);
        vm.expectRevert(GottexOrders.DepositMismatch.selector);
        gottex.createOrder(0, GottexOrders.Kind.DCA, 100e6, 1000e6, 1 days, 0, 100, expiry);
    }

    function test_DoubleCancelReverts() public {
        uint256 id = _order();
        vm.prank(alice);
        gottex.cancelOrder(id);
        vm.prank(alice);
        vm.expectRevert(GottexOrders.OrderClosed.selector);
        gottex.cancelOrder(id);
    }

    function test_ExecuteClosedOrderReverts() public {
        uint256 id = _order();
        vm.prank(alice);
        gottex.cancelOrder(id);
        vm.expectRevert(GottexOrders.OrderClosed.selector);
        gottex.execute(id);
    }

    function test_NegativeFeedPriceReverts() public {
        uint256 id = _order();
        feed.set(-1, block.timestamp);
        vm.expectRevert(GottexOrders.BadFeedPrice.selector);
        gottex.execute(id);
    }

    function test_ZeroFeedPriceReverts() public {
        uint256 id = _order();
        feed.set(0, block.timestamp);
        vm.expectRevert(GottexOrders.BadFeedPrice.selector);
        gottex.execute(id);
    }

    function test_NoAdminSurface() public {
        // No owner/pause/upgrade functions exist; calls to plausible
        // selectors must fail.
        (bool ok1,) = address(gottex).call(abi.encodeWithSignature("owner()"));
        (bool ok2,) = address(gottex).call(abi.encodeWithSignature("pause()"));
        (bool ok3,) = address(gottex).call(abi.encodeWithSignature("sweep(address)", mallory));
        assertTrue(!ok1 && !ok2 && !ok3, "no admin functions");
    }
}
