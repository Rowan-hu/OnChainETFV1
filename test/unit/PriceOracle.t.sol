// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import "forge-std/Test.sol";

import "../../src/PriceOracle.sol";

import "../mocks/MockChainlink.sol";
import "../mocks/MockERC20.sol";

import "../utils/TestHelper.sol";

contract PriceOracleTest is TestHelper {
    PriceOracle public oracle;

    MockChainlink public mockWethFeed;

    MockChainlink public mockUsdcFeed;

    MockChainlink public mockWbtcFeed;

    MockERC20 public weth;

    MockERC20 public usdc;

    MockERC20 public wbtc;

    address public alice;

    address public bob;

    function setUp() public {
        alice = createUser("alice");
        bob = createUser("bob");

        weth = new MockERC20("Wrapped Ether", "WETH", 18);
        usdc = new MockERC20("USD Coin", "USDC", 6);
        wbtc = new MockERC20("Wrapped Bitcoin", "WBTC", 8);

        mockWethFeed = new MockChainlink(8, 2000e8, "ETH/USD");
        mockUsdcFeed = new MockChainlink(8, 1e8, "USDC/USD");
        mockWbtcFeed = new MockChainlink(8, 40000e8, "BTC/USD");

        oracle = new PriceOracle();

        oracle.setPriceFeed(address(weth), address(mockWethFeed));
        oracle.setPriceFeed(address(usdc), address(mockUsdcFeed));
        oracle.setPriceFeed(address(wbtc), address(mockWbtcFeed));
    }

    function test_SetPriceFeed() public {
        MockERC20 newToken = new MockERC20("Test Token", "TEST", 18);

        MockChainlink newFeed = new MockChainlink(8, 100e8, "TEST/USD");

        oracle.setPriceFeed(address(newToken), address(newFeed));

        address setFeed = address(oracle.priceFeeds(address(newToken)));
        assertEq(setFeed, address(newFeed), "Price feed should be set correctly");

        (uint256 price, uint8 decimals) = oracle.getPrice(address(newToken));
        assertEq(price, 100e8, "Price should be 100e8");
        assertEq(decimals, 8, "Decimals should be 8");
    }

    function test_SetPriceFeeds_Batch() public {
        MockERC20 token1 = new MockERC20("Token 1", "TK1", 18);
        MockERC20 token2 = new MockERC20("Token 2", "TK2", 6);
        MockERC20 token3 = new MockERC20("Token 3", "TK3", 8);

        MockChainlink feed1 = new MockChainlink(8, 10e8, "TK1/USD");
        MockChainlink feed2 = new MockChainlink(8, 50e8, "TK2/USD");
        MockChainlink feed3 = new MockChainlink(8, 100e8, "TK3/USD");

        address[] memory assets = new address[](3);
        assets[0] = address(token1);
        assets[1] = address(token2);
        assets[2] = address(token3);

        address[] memory feeds = new address[](3);
        feeds[0] = address(feed1);
        feeds[1] = address(feed2);
        feeds[2] = address(feed3);

        oracle.setPriceFeeds(assets, feeds);

        {

            assertEq(
                address(oracle.priceFeeds(address(token1))), address(feed1), "Token1 price feed should be set correctly"
            );

            assertEq(
                address(oracle.priceFeeds(address(token2))), address(feed2), "Token2 price feed should be set correctly"
            );

            assertEq(
                address(oracle.priceFeeds(address(token3))), address(feed3), "Token3 price feed should be set correctly"
            );
        }

        {

            (uint256 price, uint8 decimals) = oracle.getPrice(address(token1));
            assertEq(price, 10e8, "Token1 price should be 10e8");
            assertEq(decimals, 8, "Token1 decimals should be 8");
        }

        {

            (uint256 price, uint8 decimals) = oracle.getPrice(address(token2));
            assertEq(price, 50e8, "Token2 price should be 50e8");
            assertEq(decimals, 8, "Token2 decimals should be 8");
        }

        {

            (uint256 price, uint8 decimals) = oracle.getPrice(address(token3));
            assertEq(price, 100e8, "Token3 price should be 100e8");
            assertEq(decimals, 8, "Token3 decimals should be 8");
        }
    }

    function test_GetPrice() public {
        {

            (uint256 price, uint8 decimals) = oracle.getPrice(address(weth));

            assertEq(price, 2000e8, "WETH price should be 2000e8");
            assertEq(decimals, 8, "WETH price decimals should be 8");
        }

        {

            (uint256 price, uint8 decimals) = oracle.getPrice(address(usdc));

            assertEq(price, 1e8, "USDC price should be 1e8");
            assertEq(decimals, 8, "USDC price decimals should be 8");
        }

        {

            (uint256 price, uint8 decimals) = oracle.getPrice(address(wbtc));

            assertEq(price, 40000e8, "WBTC price should be 40000e8");
            assertEq(decimals, 8, "WBTC price decimals should be 8");
        }
    }

    function test_GetPrices_Batch() public {
        address[] memory assets = new address[](3);
        assets[0] = address(weth);
        assets[1] = address(usdc);
        assets[2] = address(wbtc);

        (uint256[] memory prices, uint8[] memory decimalsArray) = oracle.getPrices(assets);

        assertEq(prices.length, 3, "Prices array length should be 3");
        assertEq(decimalsArray.length, 3, "Decimals array length should be 3");

        assertEq(prices[0], 2000e8, "WETH price should be 2000e8");
        assertEq(decimalsArray[0], 8, "WETH decimals should be 8");

        assertEq(prices[1], 1e8, "USDC price should be 1e8");
        assertEq(decimalsArray[1], 8, "USDC decimals should be 8");

        assertEq(prices[2], 40000e8, "WBTC price should be 40000e8");
        assertEq(decimalsArray[2], 8, "WBTC decimals should be 8");
    }

    function test_SetMaxPriceAge() public {
        uint256 oldMaxAge = oracle.maxPriceAge();
        assertEq(oldMaxAge, 15 minutes, "Initial maxPriceAge should be 15 minutes");

        uint256 newMaxAge = 30 minutes;

        vm.expectEmit(false, false, false, true);
        emit IPriceOracle.MaxPriceAgeUpdated(newMaxAge);

        oracle.setMaxPriceAge(newMaxAge);

        uint256 updatedMaxAge = oracle.maxPriceAge();
        assertEq(updatedMaxAge, newMaxAge, "MaxPriceAge should be updated to 30 minutes");

        vm.warp(1000000);

        uint256 updateTime = block.timestamp - 20 minutes;
        mockWethFeed.setAnswerWithTimestamp(2000e8, updateTime);

        (uint256 price, uint8 decimals) = oracle.getPrice(address(weth));
        assertEq(price, 2000e8, "Price should be retrieved successfully");
        assertEq(decimals, 8, "Decimals should be 8");

        updateTime = block.timestamp - 31 minutes;
        mockWethFeed.setAnswerWithTimestamp(2000e8, updateTime);

        vm.expectRevert(IPriceOracle.StalePrice.selector);
        oracle.getPrice(address(weth));
    }

    function test_GetPrice_DifferentDecimals() public {
        {

            MockERC20 token6 = new MockERC20("Token 6 Decimals", "TK6", 18);

            MockChainlink feed6 = new MockChainlink(6, 1e6, "TK6/USD");

            oracle.setPriceFeed(address(token6), address(feed6));

            (uint256 price, uint8 decimals) = oracle.getPrice(address(token6));

            assertEq(price, 1e6, "6-decimal price should be 1e6");
            assertEq(decimals, 6, "Decimals should be 6");
        }

        {

            MockERC20 token8 = new MockERC20("Token 8 Decimals", "TK8", 6);

            MockChainlink feed8 = new MockChainlink(8, 2e8, "TK8/USD");

            oracle.setPriceFeed(address(token8), address(feed8));

            (uint256 price, uint8 decimals) = oracle.getPrice(address(token8));

            assertEq(price, 2e8, "8-decimal price should be 2e8");
            assertEq(decimals, 8, "Decimals should be 8");
        }

        {

            MockERC20 token18 = new MockERC20("Token 18 Decimals", "TK18", 8);

            MockChainlink feed18 = new MockChainlink(18, 3e18, "TK18/USD");

            oracle.setPriceFeed(address(token18), address(feed18));

            (uint256 price, uint8 decimals) = oracle.getPrice(address(token18));

            assertEq(price, 3e18, "18-decimal price should be 3e18");
            assertEq(decimals, 18, "Decimals should be 18");
        }

        {

            MockERC20 mix1 = new MockERC20("Mix1", "M1", 18);
            MockERC20 mix2 = new MockERC20("Mix2", "M2", 6);
            MockERC20 mix3 = new MockERC20("Mix3", "M3", 8);

            MockChainlink mixFeed1 = new MockChainlink(6, 10e6, "M1/USD");
            MockChainlink mixFeed2 = new MockChainlink(8, 20e8, "M2/USD");
            MockChainlink mixFeed3 = new MockChainlink(18, 30e18, "M3/USD");

            oracle.setPriceFeed(address(mix1), address(mixFeed1));
            oracle.setPriceFeed(address(mix2), address(mixFeed2));
            oracle.setPriceFeed(address(mix3), address(mixFeed3));

            address[] memory mixedAssets = new address[](3);
            mixedAssets[0] = address(mix1);
            mixedAssets[1] = address(mix2);
            mixedAssets[2] = address(mix3);

            (uint256[] memory prices, uint8[] memory decimalsArray) = oracle.getPrices(mixedAssets);

            assertEq(prices[0], 10e6, "Mixed price[0] should be 10e6");
            assertEq(decimalsArray[0], 6, "Mixed decimals[0] should be 6");

            assertEq(prices[1], 20e8, "Mixed price[1] should be 20e8");
            assertEq(decimalsArray[1], 8, "Mixed decimals[1] should be 8");

            assertEq(prices[2], 30e18, "Mixed price[2] should be 30e18");
            assertEq(decimalsArray[2], 18, "Mixed decimals[2] should be 18");
        }
    }

    function test_GetPrice_EdgeCase_MinPrice() public {
        MockERC20 minPriceToken = new MockERC20("Min Price Token", "MIN", 18);

        MockChainlink minPriceFeed = new MockChainlink(8, 1, "MIN/USD");

        oracle.setPriceFeed(address(minPriceToken), address(minPriceFeed));

        (uint256 price, uint8 decimals) = oracle.getPrice(address(minPriceToken));

        assertEq(price, 1, "Min price should be 1 wei");
        assertEq(decimals, 8, "Decimals should be 8");

        (uint256 price2, uint8 decimals2) = oracle.getPrice(address(minPriceToken));
        assertEq(price2, 1, "Min price should still be 1 wei on second call");
        assertEq(decimals2, 8, "Decimals should still be 8 on second call");
    }

    function test_GetPrice_EdgeCase_MaxPrice() public {
        MockERC20 maxPriceToken = new MockERC20("Max Price Token", "MAX", 18);

        int256 maxPrice = type(int256).max;
        MockChainlink maxPriceFeed = new MockChainlink(8, maxPrice, "MAX/USD");

        oracle.setPriceFeed(address(maxPriceToken), address(maxPriceFeed));

        (uint256 price, uint8 decimals) = oracle.getPrice(address(maxPriceToken));

        assertEq(price, uint256(maxPrice), "Max price should be type(int256).max");
        assertEq(decimals, 8, "Decimals should be 8");

        assertEq(
            price,
            57896044618658097711785492504343953926634992332820282019728792003956564819967,
            "Price should equal int256 max value"
        );

        (uint256 price2, uint8 decimals2) = oracle.getPrice(address(maxPriceToken));
        assertEq(price2, uint256(maxPrice), "Max price should still be correct on second call");
        assertEq(decimals2, 8, "Decimals should still be 8 on second call");
    }

    function test_GetPrice_EdgeCase_JustBeforeExpiry() public {
        uint256 maxPriceAge = oracle.maxPriceAge();
        assertEq(maxPriceAge, 15 minutes, "Default maxPriceAge should be 15 minutes");

        uint256 currentTime = 1000000;
        vm.warp(currentTime);

        uint256 updateTime = currentTime - maxPriceAge + 1;

        mockWethFeed.setAnswerWithTimestamp(2000e8, updateTime);

        (uint256 price, uint8 decimals) = oracle.getPrice(address(weth));

        assertEq(price, 2000e8, "Price should be retrieved successfully");
        assertEq(decimals, 8, "Decimals should be 8");

        uint256 priceAge = currentTime - updateTime;
        assertEq(priceAge, maxPriceAge - 1, "Price age should be maxPriceAge - 1");
        assertTrue(priceAge < maxPriceAge, "Price age should be less than maxPriceAge");

        vm.warp(updateTime + maxPriceAge);

        (uint256 price2, uint8 decimals2) = oracle.getPrice(address(weth));
        assertEq(price2, 2000e8, "Price should still be valid at exact boundary");
        assertEq(decimals2, 8, "Decimals should be 8");
    }

    function test_GetPrice_EdgeCase_JustAfterExpiry() public {
        uint256 maxPriceAge = oracle.maxPriceAge();
        assertEq(maxPriceAge, 15 minutes, "Default maxPriceAge should be 15 minutes");

        uint256 currentTime = 1000000;
        vm.warp(currentTime);

        uint256 updateTime = currentTime - maxPriceAge - 1;

        mockWethFeed.setAnswerWithTimestamp(2000e8, updateTime);

        vm.expectRevert(IPriceOracle.StalePrice.selector);
        oracle.getPrice(address(weth));

        uint256 priceAge = currentTime - updateTime;
        assertEq(priceAge, maxPriceAge + 1, "Price age should be maxPriceAge + 1");
        assertTrue(priceAge > maxPriceAge, "Price age should be greater than maxPriceAge");

        uint256 veryOldUpdateTime = currentTime - maxPriceAge * 10;
        mockWethFeed.setAnswerWithTimestamp(2000e8, veryOldUpdateTime);

        vm.expectRevert(IPriceOracle.StalePrice.selector);
        oracle.getPrice(address(weth));
    }

    function test_RevertWhen_PriceFeedNotSet() public {
        MockERC20 newToken = new MockERC20("New Token", "NEW", 18);

        address feed = address(oracle.priceFeeds(address(newToken)));
        assertEq(feed, address(0), "Price feed should not be set");

        vm.expectRevert(IPriceOracle.InvalidPrice.selector);
        oracle.getPrice(address(newToken));
    }

    function test_RevertWhen_PriceStale() public {
        uint256 maxPriceAge = oracle.maxPriceAge();

        uint256 currentTime = 1000000;
        vm.warp(currentTime);

        uint256 oldUpdateTime = currentTime - maxPriceAge - 100;
        mockWethFeed.setAnswerWithTimestamp(2000e8, oldUpdateTime);

        vm.expectRevert(IPriceOracle.StalePrice.selector);
        oracle.getPrice(address(weth));
    }

    function test_RevertWhen_InvalidPrice_Negative() public {
        MockERC20 negToken = new MockERC20("Negative Token", "NEG", 18);
        MockChainlink negFeed = new MockChainlink(8, 100e8, "NEG/USD");

        oracle.setPriceFeed(address(negToken), address(negFeed));

        negFeed.setAnswer(-100e8);

        vm.expectRevert(IPriceOracle.InvalidPrice.selector);
        oracle.getPrice(address(negToken));
    }

    function test_RevertWhen_InvalidPrice_Zero() public {
        MockERC20 zeroToken = new MockERC20("Zero Token", "ZERO", 18);
        MockChainlink zeroFeed = new MockChainlink(8, 100e8, "ZERO/USD");

        oracle.setPriceFeed(address(zeroToken), address(zeroFeed));

        zeroFeed.setAnswer(0);

        vm.expectRevert(IPriceOracle.InvalidPrice.selector);
        oracle.getPrice(address(zeroToken));
    }

    function test_RevertWhen_StaleRound() public {
        MockERC20 staleToken = new MockERC20("Stale Token", "STALE", 18);
        MockChainlink staleFeed = new MockChainlink(8, 100e8, "STALE/USD");

        oracle.setPriceFeed(address(staleToken), address(staleFeed));

        staleFeed.setRoundData(100e8, block.timestamp, 10, 5);

        vm.expectRevert(IPriceOracle.StalePrice.selector);
        oracle.getPrice(address(staleToken));
    }

    function test_RevertWhen_ZeroAddress_Asset() public {
        MockChainlink validFeed = new MockChainlink(8, 100e8, "VALID/USD");

        vm.expectRevert(IPriceOracle.ZeroAddress.selector);
        oracle.setPriceFeed(address(0), address(validFeed));
    }

    function test_RevertWhen_ZeroAddress_Feed() public {
        MockERC20 validToken = new MockERC20("Valid Token", "VALID", 18);

        vm.expectRevert(IPriceOracle.ZeroAddress.selector);
        oracle.setPriceFeed(address(validToken), address(0));
    }

    function test_RevertWhen_ArrayLengthMismatch() public {
        address[] memory assets = new address[](3);
        assets[0] = address(weth);
        assets[1] = address(usdc);
        assets[2] = address(wbtc);

        address[] memory feeds = new address[](2);
        feeds[0] = address(mockWethFeed);
        feeds[1] = address(mockUsdcFeed);

        vm.expectRevert("Length mismatch");
        oracle.setPriceFeeds(assets, feeds);

        address[] memory moreFeedsAssets = new address[](2);
        moreFeedsAssets[0] = address(weth);
        moreFeedsAssets[1] = address(usdc);

        address[] memory moreFeeds = new address[](3);
        moreFeeds[0] = address(mockWethFeed);
        moreFeeds[1] = address(mockUsdcFeed);
        moreFeeds[2] = address(mockWbtcFeed);

        vm.expectRevert("Length mismatch");
        oracle.setPriceFeeds(moreFeedsAssets, moreFeeds);
    }

    function test_RevertWhen_SetPriceFeed_NotOwner() public {
        MockERC20 newToken = new MockERC20("New Token", "NEW", 18);
        MockChainlink newFeed = new MockChainlink(8, 100e8, "NEW/USD");

        address currentOwner = oracle.owner();
        assertEq(currentOwner, address(this), "Test contract should be owner");

        vm.prank(bob);

        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, bob));
        oracle.setPriceFeed(address(newToken), address(newFeed));

        address feed = address(oracle.priceFeeds(address(newToken)));
        assertEq(feed, address(0), "Price feed should not be set by non-owner");
    }

    function test_RevertWhen_SetMaxPriceAge_NotOwner() public {
        uint256 oldMaxAge = oracle.maxPriceAge();

        uint256 newMaxAge = 30 minutes;

        vm.prank(alice);

        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        oracle.setMaxPriceAge(newMaxAge);

        uint256 currentMaxAge = oracle.maxPriceAge();
        assertEq(currentMaxAge, oldMaxAge, "MaxPriceAge should not be changed by non-owner");
    }

    function test_SetPriceFeed_AsOwner() public {
        MockERC20 ownerToken = new MockERC20("Owner Token", "OWN", 18);
        MockChainlink ownerFeed = new MockChainlink(8, 200e8, "OWN/USD");

        address currentOwner = oracle.owner();
        assertEq(currentOwner, address(this), "Test contract should be owner");

        address feedBefore = address(oracle.priceFeeds(address(ownerToken)));
        assertEq(feedBefore, address(0), "Price feed should not be set initially");

        oracle.setPriceFeed(address(ownerToken), address(ownerFeed));

        address feedAfter = address(oracle.priceFeeds(address(ownerToken)));
        assertEq(feedAfter, address(ownerFeed), "Price feed should be set by owner");

        (uint256 price, uint8 decimals) = oracle.getPrice(address(ownerToken));
        assertEq(price, 200e8, "Price should be 200e8");
        assertEq(decimals, 8, "Decimals should be 8");

        MockChainlink newOwnerFeed = new MockChainlink(8, 300e8, "OWN/USD");
        oracle.setPriceFeed(address(ownerToken), address(newOwnerFeed));

        address updatedFeed = address(oracle.priceFeeds(address(ownerToken)));
        assertEq(updatedFeed, address(newOwnerFeed), "Price feed should be updated by owner");

        (uint256 newPrice,) = oracle.getPrice(address(ownerToken));
        assertEq(newPrice, 300e8, "New price should be 300e8");
    }

    function test_Event_PriceFeedUpdated() public {
        MockERC20 eventToken = new MockERC20("Event Token", "EVT", 18);
        MockChainlink eventFeed = new MockChainlink(8, 100e8, "EVT/USD");

        vm.expectEmit(true, true, false, true);

        emit IPriceOracle.PriceFeedUpdated(address(eventToken), address(eventFeed));

        oracle.setPriceFeed(address(eventToken), address(eventFeed));
    }

    function test_Event_MaxPriceAgeUpdated() public {
        uint256 newMaxAge = 30 minutes;

        vm.expectEmit(false, false, false, true);

        emit IPriceOracle.MaxPriceAgeUpdated(newMaxAge);

        oracle.setMaxPriceAge(newMaxAge);

        uint256 updatedMaxAge = oracle.maxPriceAge();
        assertEq(updatedMaxAge, newMaxAge, "MaxPriceAge should be updated");
    }

    function test_RevertWhen_SetPriceFeeds_ZeroAddress() public {
        address[] memory assets = new address[](2);
        address[] memory feeds = new address[](2);
        assets[0] = address(0);
        feeds[0] = address(mockWethFeed);
        assets[1] = address(usdc);
        feeds[1] = address(0);

        vm.expectRevert(IPriceOracle.ZeroAddress.selector);
        oracle.setPriceFeeds(assets, feeds);
    }

    function test_RevertWhen_SetMaxPriceAge_Zero() public {
        vm.expectRevert(bytes("Invalid max age"));
        oracle.setMaxPriceAge(0);
    }
}
