// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {ISwapRouter02} from "../../contracts/interfaces/ISwapRouter02.sol";
import {MockERC20} from "./MockERC20.sol";

/// @notice Simulates a Uniswap V3 pool at a settable price (8 decimals,
///         USD per token). Pulls tokenIn, mints tokenOut to recipient.
///         Enforces amountOutMinimum like the real router.
contract MockRouter {
    uint256 public price8; // USD per tokenOut, 8 decimals
    bool public reenter; // attack hook
    address public reenterTarget;
    bytes public reenterData;

    constructor(uint256 price8_) {
        price8 = price8_;
    }

    function factory() external pure returns (address) {
        return address(0xFACC);
    }

    function setPrice(uint256 price8_) external {
        price8 = price8_;
    }

    function setReenter(address target, bytes calldata data) external {
        reenter = true;
        reenterTarget = target;
        reenterData = data;
    }

    function exactInputSingle(ISwapRouter02.ExactInputSingleParams calldata p)
        external
        payable
        returns (uint256 amountOut)
    {
        if (reenter) {
            reenter = false;
            (bool ok,) = reenterTarget.call(reenterData);
            require(!ok, "reentry should fail");
        }
        require(MockERC20(p.tokenIn).transferFrom(msg.sender, address(this), p.amountIn), "pull");
        amountOut = (p.amountIn * 1e20) / price8;
        require(amountOut >= p.amountOutMinimum, "Too little received");
        MockERC20(p.tokenOut).mint(p.recipient, amountOut);
    }
}
