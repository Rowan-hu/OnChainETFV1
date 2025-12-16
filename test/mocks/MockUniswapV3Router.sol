// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "../../src/interfaces/IUniswapV3Router.sol";
import "../utils/Bytes.sol";

contract MockUniswapV3Router is ISwapRouter {
    using SafeERC20 for IERC20;
    using Bytes for bytes;

    mapping(address => mapping(address => uint256)) public priceRatios;

    address public immutable WETH9;

    constructor(address _weth9) {
        WETH9 = _weth9;
    }

    function setPriceRatio(address tokenIn, address tokenOut, uint256 ratio) external {
        require(ratio > 0, "Invalid ratio");
        priceRatios[tokenIn][tokenOut] = ratio;
    }

    function exactInputSingle(ExactInputSingleParams calldata params)
        external
        payable
        override
        returns (uint256 amountOut)
    {
        uint256 ratio = priceRatios[params.tokenIn][params.tokenOut];
        require(ratio > 0, "Price ratio not set");

        uint256 tokenInDecimals = _getDecimals(params.tokenIn);
        uint256 tokenOutDecimals = _getDecimals(params.tokenOut);

        amountOut = params.amountIn * ratio / 10000;
        amountOut = _adjustDecimals(amountOut, tokenInDecimals, tokenOutDecimals);

        require(amountOut >= params.amountOutMinimum, "Too little received");

        IERC20(params.tokenIn).safeTransferFrom(msg.sender, address(this), params.amountIn);

        IERC20(params.tokenOut).safeTransfer(params.recipient, amountOut);
    }

    function exactInput(ExactInputParams calldata params) external payable override returns (uint256 amountOut) {
        (address tokenIn, address tokenOut) = _decodePath(params.path);

        uint256 ratio = priceRatios[tokenIn][tokenOut];
        require(ratio > 0, "Price ratio not set");

        uint256 tokenInDecimals = _getDecimals(tokenIn);
        uint256 tokenOutDecimals = _getDecimals(tokenOut);

        amountOut = params.amountIn * ratio / 10000;
        amountOut = _adjustDecimals(amountOut, tokenInDecimals, tokenOutDecimals);

        require(amountOut >= params.amountOutMinimum, "Too little received");

        IERC20(tokenIn).safeTransferFrom(msg.sender, address(this), params.amountIn);
        IERC20(tokenOut).safeTransfer(params.recipient, amountOut);
    }

    function exactOutputSingle(ExactOutputSingleParams calldata params)
        external
        payable
        override
        returns (uint256 amountIn)
    {
        uint256 ratio = priceRatios[params.tokenIn][params.tokenOut];
        require(ratio > 0, "Price ratio not set");

        uint256 tokenInDecimals = _getDecimals(params.tokenIn);
        uint256 tokenOutDecimals = _getDecimals(params.tokenOut);

        amountIn = params.amountOut * 10000 / ratio;
        amountIn = _adjustDecimals(amountIn, tokenOutDecimals, tokenInDecimals);

        require(amountIn <= params.amountInMaximum, "Too much requested");

        IERC20(params.tokenIn).safeTransferFrom(msg.sender, address(this), amountIn);
        IERC20(params.tokenOut).safeTransfer(params.recipient, params.amountOut);
    }

    function exactOutput(ExactOutputParams calldata params) external payable override returns (uint256 amountIn) {
        (address tokenOut, address tokenIn) = _decodePath(params.path);

        uint256 ratio = priceRatios[tokenIn][tokenOut];
        require(ratio > 0, "Price ratio not set");

        uint256 tokenInDecimals = _getDecimals(tokenIn);
        uint256 tokenOutDecimals = _getDecimals(tokenOut);

        amountIn = params.amountOut * 10000 / ratio;
        amountIn = _adjustDecimals(amountIn, tokenOutDecimals, tokenInDecimals);

        require(amountIn <= params.amountInMaximum, "Too much requested");

        IERC20(tokenIn).safeTransferFrom(msg.sender, address(this), amountIn);
        IERC20(tokenOut).safeTransfer(params.recipient, params.amountOut);
    }

    function _decodePath(bytes memory path) internal pure returns (address tokenA, address tokenB) {
        require(path.length >= 43, "Invalid path length");

        tokenA = path.toAddress(0);

        tokenB = path.toAddress(path.length - 20);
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

    receive() external payable {}
}
