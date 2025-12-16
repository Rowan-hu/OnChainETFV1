// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./interfaces/IPriceOracle.sol";
import "./interfaces/IChainlinkAggregator.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title PriceOracle
 * @notice 价格预言机模块，支持 Chainlink
 * @dev 提供统一的价格查询接口，支持批量查询优化 Gas
 */
contract PriceOracle is IPriceOracle, Ownable {
    // @notice 资产 => Chainlink 预言机
    mapping(address => AggregatorV3Interface) public priceFeeds;

    // @notice 价格最大有效期
    uint256 public maxPriceAge = 15 minutes;

    constructor() Ownable(msg.sender) {}

    /**
     * @notice 获取资产价格（原生精度）
     * @param asset 资产地址
     * @return price 价格（预言机原生精度）
     * @return decimals 价格精度
     */
    function getPrice(address asset) public view returns (uint256 price, uint8 decimals) {
        AggregatorV3Interface feed = priceFeeds[asset];
        if (address(feed) == address(0)) revert InvalidPrice();

        (uint80 roundId, int256 answer,, uint256 updatedAt, uint80 answeredInRound) = feed.latestRoundData();

        if (answeredInRound < roundId) revert StalePrice();
        if (answer <= 0) revert InvalidPrice();
        if (block.timestamp - updatedAt > maxPriceAge) revert StalePrice();

        price = uint256(answer);
        decimals = feed.decimals();
    }

    /**
     * @notice 批量获取价格（Gas 优化）
     * @param assets 资产地址数组
     * @return prices 价格数组
     * @return decimalsArray 精度数组
     */
    function getPrices(address[] calldata assets)
        external
        view
        returns (uint256[] memory prices, uint8[] memory decimalsArray)
    {
        uint256 length = assets.length;
        prices = new uint256[](length);
        decimalsArray = new uint8[](length);

        for (uint256 i = 0; i < length; i++) {
            (prices[i], decimalsArray[i]) = getPrice(assets[i]);
        }
    }

    /**
     * @notice 设置价格预言机
     * @param asset 资产地址
     * @param feed 预言机地址
     */
    function setPriceFeed(address asset, address feed) external onlyOwner {
        if (asset == address(0) || feed == address(0)) revert ZeroAddress();
        priceFeeds[asset] = AggregatorV3Interface(feed);
        emit PriceFeedUpdated(asset, feed);
    }

    /**
     * @notice 批量设置价格预言机
     * @param assets 资产地址数组
     * @param feeds 预言机地址数组
     */
    function setPriceFeeds(address[] calldata assets, address[] calldata feeds) external onlyOwner {
        require(assets.length == feeds.length, "Length mismatch");
        for (uint256 i = 0; i < assets.length; i++) {
            if (assets[i] == address(0) || feeds[i] == address(0)) {
                revert ZeroAddress();
            }
            priceFeeds[assets[i]] = AggregatorV3Interface(feeds[i]);
            emit PriceFeedUpdated(assets[i], feeds[i]);
        }
    }

    /**
     * @notice 设置价格最大有效期
     * @param newMaxAge 新的最大有效期
     */
    function setMaxPriceAge(uint256 newMaxAge) external onlyOwner {
        require(newMaxAge > 0, "Invalid max age");
        maxPriceAge = newMaxAge;
        emit MaxPriceAgeUpdated(newMaxAge);
    }
}
