// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title IOnChainETFRouter
 * @notice OnChain ETF Router 合约接口 - MVP版本（ExactOutput模式）
 */
interface IOnChainETFRouter {
    event MintedWithUSDC(address indexed user, uint256 usdcSpent, uint256 shares);
    event SwappedFromETF(address indexed user, uint256 shares, address indexed tokenOut, uint256 amountOut);
    event TokenRecovered(address indexed token, address indexed to, uint256 amount);
    event ParameterUpdated(string indexed paramName, uint256 newValue);
    event Paused();
    event Unpaused();

    error InsufficientOutput();
    error SwapFailed();

    function previewMint(uint256 sharesToMint) external view returns (address[] memory assets, uint256[] memory amounts);

    function quoteMintCost(uint256 sharesToMint, bytes[] calldata swapPaths)
        external
        view
        returns (uint256 estimatedUsdcCost);

    function quoteRedeemOutput(uint256 sharesToRedeem, address tokenOut, bytes[] calldata swapPaths)
        external
        view
        returns (uint256 estimatedOutput);

    function mintExactShares(
        uint256 sharesToMint,
        uint256 maxUsdcIn,
        bytes[] calldata swapPaths,
        uint256[] calldata maxUsdcPerSwap,
        uint256 deadline
    ) external returns (uint256 usdcSpent, uint256 usdcRefund);

    function redeemToToken(
        uint256 sharesToRedeem,
        address tokenOut,
        uint256 minAmountOut,
        bytes[] calldata swapPaths,
        uint256[] calldata minSwapOuts,
        uint256 deadline
    ) external returns (uint256 amountOut);

    function pause() external;
    function unpause() external;
    function recoverToken(address token, uint256 amount, address to) external;
}
