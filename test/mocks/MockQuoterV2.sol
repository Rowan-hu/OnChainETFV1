// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import "../../src/interfaces/IQuoterV2.sol";
import "../utils/Bytes.sol";

contract MockQuoterV2 is IQuoterV2 {
    using Bytes for bytes;

    mapping(address => mapping(address => uint256)) public priceRatios;

    function setPriceRatio(address tokenIn, address tokenOut, uint256 ratio) external {
        require(ratio > 0, "Invalid ratio");
        priceRatios[tokenIn][tokenOut] = ratio;
    }

    function quoteExactInputSingle(QuoteExactInputSingleParams memory params)
        external
        view
        override
        returns (uint256 amountOut, uint160 sqrtPriceX96After, uint32 initializedTicksCrossed, uint256 gasEstimate)
    {
        uint256 ratio = priceRatios[params.tokenIn][params.tokenOut];
        require(ratio > 0, "Price ratio not set");

        uint256 tokenInDecimals = _getDecimals(params.tokenIn);
        uint256 tokenOutDecimals = _getDecimals(params.tokenOut);

        amountOut = params.amountIn * ratio / 10000;
        amountOut = _adjustDecimals(amountOut, tokenInDecimals, tokenOutDecimals);

        sqrtPriceX96After = 0;
        initializedTicksCrossed = 0;
        gasEstimate = 100000;
    }

    function quoteExactInput(bytes memory path, uint256 amountIn)
        external
        view
        override
        returns (
            uint256 amountOut,
            uint160[] memory sqrtPriceX96AfterList,
            uint32[] memory initializedTicksCrossedList,
            uint256 gasEstimate
        )
    {
        (address tokenIn, address tokenOut) = _decodePath(path);

        uint256 ratio = priceRatios[tokenIn][tokenOut];
        require(ratio > 0, "Price ratio not set");

        uint256 tokenInDecimals = _getDecimals(tokenIn);
        uint256 tokenOutDecimals = _getDecimals(tokenOut);

        amountOut = amountIn * ratio / 10000;
        amountOut = _adjustDecimals(amountOut, tokenInDecimals, tokenOutDecimals);

        uint256 numHops = _getHopCount(path);
        sqrtPriceX96AfterList = new uint160[](numHops);
        initializedTicksCrossedList = new uint32[](numHops);
        gasEstimate = 100000 * numHops;
    }

    function quoteExactOutputSingle(QuoteExactOutputSingleParams memory params)
        external
        view
        override
        returns (uint256 amountIn, uint160 sqrtPriceX96After, uint32 initializedTicksCrossed, uint256 gasEstimate)
    {
        uint256 ratio = priceRatios[params.tokenIn][params.tokenOut];
        require(ratio > 0, "Price ratio not set");

        uint256 tokenInDecimals = _getDecimals(params.tokenIn);
        uint256 tokenOutDecimals = _getDecimals(params.tokenOut);

        amountIn = params.amount * 10000 / ratio;
        amountIn = _adjustDecimals(amountIn, tokenOutDecimals, tokenInDecimals);

        sqrtPriceX96After = 0;
        initializedTicksCrossed = 0;
        gasEstimate = 100000;
    }

    function quoteExactOutput(bytes memory path, uint256 amountOut)
        external
        view
        override
        returns (
            uint256 amountIn,
            uint160[] memory sqrtPriceX96AfterList,
            uint32[] memory initializedTicksCrossedList,
            uint256 gasEstimate
        )
    {
        (address tokenOut, address tokenIn) = _decodePath(path);

        uint256 ratio = priceRatios[tokenIn][tokenOut];
        require(ratio > 0, "Price ratio not set");

        uint256 tokenInDecimals = _getDecimals(tokenIn);
        uint256 tokenOutDecimals = _getDecimals(tokenOut);

        amountIn = amountOut * 10000 / ratio;
        amountIn = _adjustDecimals(amountIn, tokenOutDecimals, tokenInDecimals);

        uint256 numHops = _getHopCount(path);
        sqrtPriceX96AfterList = new uint160[](numHops);
        initializedTicksCrossedList = new uint32[](numHops);
        gasEstimate = 100000 * numHops;
    }

    function _decodePath(bytes memory path) internal pure returns (address tokenA, address tokenB) {
        require(path.length >= 43, "Invalid path length");

        tokenA = path.toAddress(0);
        tokenB = path.toAddress(path.length - 20);
    }

    function _getHopCount(bytes memory path) internal pure returns (uint256) {
        require(path.length >= 43, "Invalid path length");
        require((path.length - 20) % 23 == 0, "Invalid path format");

        return (path.length - 20) / 23;
    }

    function _getDecimals(address token) internal view returns (uint256) {
        (bool success, bytes memory data) = token.staticcall(abi.encodeWithSignature("decimals()"));

        if (success && data.length >= 32) {
            return abi.decode(data, (uint256));
        }

        return 18;
    }

    function _adjustDecimals(uint256 amount, uint256 fromDecimals, uint256 toDecimals) internal pure returns (uint256) {
        if (fromDecimals == toDecimals) {
            return amount;
        } else if (fromDecimals < toDecimals) {
            return amount * (10 ** (toDecimals - fromDecimals));
        } else {
            return amount / (10 ** (fromDecimals - toDecimals));
        }
    }
}

