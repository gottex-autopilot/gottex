// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {GottexOrders} from "../contracts/GottexOrders.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {MockFeed} from "./mocks/MockFeed.sol";
import {MockRouter} from "./mocks/MockRouter.sol";
import {TestBase} from "./TestBase.sol";

contract GottexFuzzTest is TestBase {
    MockERC20 usdg;
    MockERC20 nvda;
    MockFeed feed;
    MockRouter router;
    GottexOrders gottex;
    address alice = address(0xA11CE);
    address keeper = address(0xBEEF);

    function setUp() public {
        vm.warp(1_800_000_000);
        usdg = new MockERC20("USDG", 6);
        nvda = new MockERC20("NVDA", 18);
        feed = new MockFeed(128_14000000);
        router = new MockRouter(128_14000000);
        GottexOrders.Asset[] memory assets = new GottexOrders.Asset[](1);
        assets[0] = GottexOrders.Asset(address(nvda), address(feed), 500);
        gottex = new GottexOrders(address(usdg), address(router), assets);
        usdg.mint(alice, 100_000_000e6);
        vm.prank(alice);
        usdg.approve(address(gottex), type(uint256).max);
    }

    /// Conservation: escrowed = spent + incentives + refunds + remaining,
    /// for any order size and number of executions.
    function testFuzz_Conservation(uint256 perExec, uint256 execs) public {
        perExec = bound(perExec, 1e6, 10_000e6);
        execs = bound(execs, 1, 20);
        uint256 incentive = (perExec * 30) / 10_000;
        uint256 budget = (perExec + incentive) * execs + 12345; // dust
        uint64 expiry = uint64(block.timestamp + 365 days);
        vm.prank(alice);
        uint256 id = gottex.createOrder(0, GottexOrders.Kind.DCA, perExec, budget, 1 hours, 0, 500, expiry);

        uint256 aliceUsdgBefore = usdg.balanceOf(alice);
        for (uint256 i = 0; i < execs; i++) {
            vm.prank(keeper);
            gottex.execute(id);
            vm.warp(block.timestamp + 1 hours);
            feed.set(128_14000000, block.timestamp);
        }
        // Order completed on last execution; dust refunded.
        assertEq(usdg.balanceOf(address(gottex)), 0, "contract holds nothing");
        assertEq(usdg.balanceOf(keeper), incentive * execs, "incentives exact");
        assertEq(usdg.balanceOf(alice) - aliceUsdgBefore, 12345, "dust refunded exact");
        assertTrue(nvda.balanceOf(alice) > 0, "stock delivered");
    }

    /// Fill never worse than oracle minus slippage bound, any pool price
    /// within bound fills, beyond bound reverts with budget intact.
    function testFuzz_SlippageBound(uint256 poolPrice, uint16 slip) public {
        slip = uint16(bound(slip, 0, 1000));
        poolPrice = bound(poolPrice, 64_00000000, 256_00000000); // $64..$256
        router.setPrice(poolPrice);
        uint64 expiry = uint64(block.timestamp + 365 days);
        vm.prank(alice);
        uint256 id = gottex.createOrder(0, GottexOrders.Kind.DCA, 100e6, 1000e6, 1 days, 0, slip, expiry);
        uint256 expected = (uint256(100e6) * 1e20) / 128_14000000;
        uint256 minOut = (expected * (10_000 - slip)) / 10_000;
        uint256 poolOut = (uint256(100e6) * 1e20) / poolPrice;
        if (poolOut >= minOut) {
            uint256 out = gottex.execute(id);
            assertTrue(out >= minOut, "fill within bound");
        } else {
            vm.expectRevert();
            gottex.execute(id);
            (,,,, uint256 budget,,,,,,) = gottex.orders(id);
            assertEq(budget, 1000e6, "budget intact after revert");
        }
    }

    /// Cancel always returns the full remaining budget, any time.
    function testFuzz_CancelAlwaysRefunds(uint256 budget, uint256 wait) public {
        budget = bound(budget, 101e6, 50_000e6);
        wait = bound(wait, 0, 400 days);
        uint64 expiry = uint64(block.timestamp + 365 days);
        vm.prank(alice);
        uint256 id = gottex.createOrder(0, GottexOrders.Kind.DCA, 100e6, budget, 1 days, 0, 100, expiry);
        vm.warp(block.timestamp + wait);
        uint256 before = usdg.balanceOf(alice);
        vm.prank(alice);
        gottex.cancelOrder(id);
        assertEq(usdg.balanceOf(alice) - before, budget, "full refund");
    }
}
