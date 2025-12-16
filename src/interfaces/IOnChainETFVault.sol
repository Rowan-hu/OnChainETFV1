// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

interface IOnChainETFVault {
    event Minted(address indexed receiver, uint256 shares, uint256 nav);

    event Redeemed(address indexed caller, address indexed to, uint256 shares, uint256 fee, uint256[] amounts);

    event ManagementFeeAccrued(uint256 feeShares, uint256 timestamp);

    event Rebalanced(address indexed caller, uint256 valueBefore, uint256 valueAfter);

    event TargetWeightsUpdated(uint256[] newWeights);

    event ParameterUpdated(string indexed paramName, uint256 newValue);

    error InsufficientShares();
    error InvalidPrice();
    error RebalanceNotNeeded();
    error ExcessiveLoss();
    error ZeroAddress();
    error InvalidWeights();
    error NoDeposit();
    error ZeroBalance();
    error ZeroShares();

    function mint(address receiver) external returns (uint256 shares);

    function redeem(address to) external returns (uint256[] memory amounts);

    struct RebalancePath {
        uint256 assetIndex;
        bytes pathToIntermediate;
        bytes pathFromIntermediate;
        uint256 minToIntermediate;
        uint256 minFromIntermediate;
    }

    function rebalance(RebalancePath[] calldata paths) external;

    function getNAV() external view returns (uint256);

    function getTotalValue() external view returns (uint256);

    function getAssets() external view returns (address[] memory);

    function getTargetWeights() external view returns (uint256[] memory);

    function getReserves() external view returns (uint256[] memory);

    function initialAmountsPerShare(uint256 index) external view returns (uint256);

    function checkRebalance() external view returns (bool needed, uint256 maxDeviation, uint256 timeRemaining);

    function redemptionFeeBps() external view returns (uint256);
}
