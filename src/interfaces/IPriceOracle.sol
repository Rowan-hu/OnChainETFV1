// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

interface IPriceOracle {
    event PriceFeedUpdated(address indexed asset, address indexed feed);
    event MaxPriceAgeUpdated(uint256 newMaxAge);

    error InvalidPrice();
    error ZeroAddress();
    error StalePrice();

    function getPrice(address asset) external view returns (uint256 price, uint8 decimals);

    function getPrices(address[] calldata assets)
        external
        view
        returns (uint256[] memory prices, uint8[] memory decimalsArray);

    function setPriceFeed(address asset, address feed) external;

    function setPriceFeeds(address[] calldata assets, address[] calldata feeds) external;

    function setMaxPriceAge(uint256 newMaxAge) external;

    function maxPriceAge() external view returns (uint256 maxAge);
}
