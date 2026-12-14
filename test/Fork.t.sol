// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "../contracts/interfaces/IERC20.sol";
import {IAggregatorV3} from "../contracts/interfaces/IAggregatorV3.sol";
import {ISwapRouter02} from "../contracts/interfaces/ISwapRouter02.sol";
import {TestBase} from "./TestBase.sol";

/// @notice Opt-in fork checks against Robinhood Chain mainnet.
///         Run: GOTTEX_FORK_RPC=https://rpc.mainnet.chain.robinhood.com forge test --match-contract Fork
///         Without the env var every test here is a no-op pass.
contract GottexForkTest is TestBase {
    bool internal forked;

    function setUp() public {
        string memory rpc = vm.envOr("GOTTEX_FORK_RPC", "");
        if (bytes(rpc).length > 0) {
            vm.createSelectFork(rpc);
            forked = true;
        }
    }

    function test_ForkCanonicalTokens() public {
        if (!forked) return;
        address[7] memory tokens = [
            0xd0601CE157Db5bdC3162BbaC2a2C8aF5320D9EEC, // NVDA
            0xaF3D76f1834A1d425780943C99Ea8A608f8a93f9, // AAPL
            0xe93237C50D904957Cf27E7B1133b510C669c2e74, // MSFT
            0x12f190a9F9d7D37a250758b26824B97CE941bF54, // AMZN
            0x2e0847E8910a9732eB3fb1bb4b70a580ADAD4FE3, // GOOGL
            0xc0D6457C16Cc70d6790Dd43521C899C87ce02f35, // META
            0x322F0929c4625eD5bAd873c95208D54E1c003b2d // TSLA
        ];
        for (uint256 i = 0; i < 7; i++) {
            assertEq(IERC20(tokens[i]).decimals(), 18, "stock decimals");
            assertTrue(bytes(IERC20(tokens[i]).symbol()).length > 0, "symbol");
        }
        assertEq(IERC20(0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168).decimals(), 6, "USDG decimals");
    }

    function test_ForkFeedsAndRouter() public {
        if (!forked) return;
        address[7] memory feeds = [
            0x379EC4f7C378F34a1B47E4F3cbeBCbAC3E8E9F15,
            0x6B22A786bAa607d76728168703a39Ea9C99f2cD0,
            0x45C3C877C15E6BA2EBB19eA114Ea508d14C1Af2E,
            0xD5a1508ceD74c084eBf3cBe853e2C968fB2a651C,
            0xF6f373a037c30F0e5010d854385cA89185AE638b,
            0x7C38C00C30BEe9378381E7B6135d7283356D71b1,
            0x4A1166a659A55625345e9515b32adECea5547C38
        ];
        for (uint256 i = 0; i < 7; i++) {
            assertEq(IAggregatorV3(feeds[i]).decimals(), 8, "feed decimals");
            (, int256 answer,, uint256 updatedAt,) = IAggregatorV3(feeds[i]).latestRoundData();
            assertTrue(answer > 0, "feed answer positive");
            assertTrue(updatedAt > 0, "feed updated");
        }
        address factory = ISwapRouter02(0xCaf681a66D020601342297493863E78C959E5cb2).factory();
        assertTrue(factory == 0x1f7d7550B1b028f7571E69A784071F0205FD2EfA, "router factory");
    }
}
