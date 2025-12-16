// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

contract Constants {
    uint8 public constant WETH_DECIMALS = 18;

    uint8 public constant USDC_DECIMALS = 6;

    uint8 public constant WBTC_DECIMALS = 8;

    uint256 public constant LARGE_AMOUNT = 1_000_000e6;

    uint256 public constant MEDIUM_AMOUNT = 10_000e6;

    uint256 public constant SMALL_AMOUNT = 100e6;

    uint256 public constant MIN_AMOUNT = 1e6;

    uint256 public constant TEST_ETH_AMOUNT = 10 ether;

    uint256 public constant ONE_DAY = 86400;

    uint256 public constant ONE_WEEK = 604800;

    uint256 public constant ONE_MONTH = 2592000;

    uint256 public constant ONE_YEAR = 31536000;

    uint256 public constant ONE_HOUR = 3600;

    uint256 public constant ONE_MINUTE = 60;

    uint256 public constant BPS_DENOMINATOR = 10000;

    uint256 public constant MANAGEMENT_FEE_BPS = 50;

    uint256 public constant REDEMPTION_FEE_BPS = 10;

    uint24 public constant UNISWAP_FEE_LOWEST = 100;

    uint24 public constant UNISWAP_FEE_LOW = 500;

    uint24 public constant UNISWAP_FEE_MEDIUM = 3000;

    uint24 public constant UNISWAP_FEE_HIGH = 10000;

    uint256 public constant WEIGHT_DENOMINATOR = 10000;

    function getDefaultWeights() public pure returns (uint256[] memory) {
        uint256[] memory weights = new uint256[](3);
        weights[0] = 4000;
        weights[1] = 4000;
        weights[2] = 2000;
        return weights;
    }

    function getEqualWeights() public pure returns (uint256[] memory) {
        uint256[] memory weights = new uint256[](3);
        weights[0] = 3333;
        weights[1] = 3333;
        weights[2] = 3334;
        return weights;
    }

    uint256 public constant REBALANCE_THRESHOLD_BPS = 500;

    uint256 public constant MAX_REBALANCE_LOSS_BPS = 100;

    uint256 public constant MIN_REBALANCE_INTERVAL = ONE_DAY;

    uint8 public constant PRICE_DECIMALS = 8;

    uint256 public constant MAX_PRICE_AGE = ONE_DAY;

    int256 public constant TEST_ETH_PRICE = 2000e8;

    int256 public constant TEST_BTC_PRICE = 40000e8;

    int256 public constant TEST_USDC_PRICE = 1e8;

    uint256 public constant SHARES_TOLERANCE_BPS = 10;

    uint256 public constant AMOUNT_TOLERANCE_BPS = 1;

    uint256 public constant APPROX_TOLERANCE = 1;

    uint256 public constant DEFAULT_SLIPPAGE_BPS = 100;

    uint256 public constant HIGH_SLIPPAGE_BPS = 500;

    uint256 public constant LOW_SLIPPAGE_BPS = 50;

    uint256 public constant MIN_REDEEM_SHARES = 0.01 ether;

    uint256 public constant MIN_MINT_AMOUNT = 1e6;

    uint256 public constant GAS_PRICE = 50 gwei;

    uint256 public constant GAS_LIMIT = 10_000_000;

    address public constant ZERO_ADDRESS = address(0);

    address public constant DEAD_ADDRESS = address(0xdead);
}
