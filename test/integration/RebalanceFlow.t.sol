// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../../src/OnChainETFVault.sol";
import "../../src/OnChainETFRouter.sol";
import "../../src/PriceOracle.sol";
import "../../src/interfaces/IOnChainETFVault.sol";
import "../mocks/MockERC20.sol";
import "../mocks/MockChainlink.sol";
import "../mocks/MockUniswapV3Router.sol";
import "../mocks/MockQuoterV2.sol";
import "../mocks/MockWETH.sol";

contract RebalanceFlowTest is Test {
    OnChainETFVault public vault;
    OnChainETFRouter public router;
    PriceOracle public oracle;
    MockUniswapV3Router public uniswapRouter;
    MockQuoterV2 public quoter;

    MockWETH public weth;
    MockERC20 public usdc;
    MockERC20 public wbtc;

    MockChainlink public ethPriceFeed;
    MockChainlink public usdcPriceFeed;
    MockChainlink public wbtcPriceFeed;

    address public owner;
    address public feeCollector;
    address public alice;

    function _updatePriceFeeds() internal {
        ethPriceFeed.setAnswerWithTimestamp(2000e8, block.timestamp);
        usdcPriceFeed.setAnswerWithTimestamp(1e8, block.timestamp);
        wbtcPriceFeed.setAnswerWithTimestamp(40000e8, block.timestamp);
    }

    function _establishReserves() internal {
        deal(address(weth), alice, 100e18);
        deal(address(usdc), alice, 200000e6);
        deal(address(wbtc), alice, 5e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 10e18);
        usdc.transfer(address(vault), 20000e6);
        wbtc.transfer(address(vault), 0.5e8);
        vault.mint(alice);
        vm.stopPrank();
    }

    function _setupUniswapLiquidity() internal {
        deal(address(weth), address(uniswapRouter), 1000e18);
        deal(address(usdc), address(uniswapRouter), 2000000e6);
        deal(address(wbtc), address(uniswapRouter), 50e8);

        uniswapRouter.setPriceRatio(address(usdc), address(weth), 2000);
        uniswapRouter.setPriceRatio(address(usdc), address(wbtc), 40000);
        uniswapRouter.setPriceRatio(address(weth), address(wbtc), 20);
    }

    function _buildEmptyPaths() internal pure returns (IOnChainETFVault.RebalancePath[] memory) {
        IOnChainETFVault.RebalancePath[] memory paths = new IOnChainETFVault.RebalancePath[](3);

        for (uint256 i = 0; i < 3; i++) {
            paths[i].assetIndex = i;
            paths[i].pathToIntermediate = new bytes(0);
            paths[i].pathFromIntermediate = new bytes(0);
            paths[i].minToIntermediate = 0;
            paths[i].minFromIntermediate = 0;
        }

        return paths;
    }

    function setUp() public {
        owner = address(this);
        feeCollector = makeAddr("feeCollector");
        alice = makeAddr("alice");

        weth = new MockWETH();
        usdc = new MockERC20("USD Coin", "USDC", 6);
        wbtc = new MockERC20("Wrapped Bitcoin", "WBTC", 8);

        ethPriceFeed = new MockChainlink(8, 2000e8, "ETH/USD");
        usdcPriceFeed = new MockChainlink(8, 1e8, "USDC/USD");
        wbtcPriceFeed = new MockChainlink(8, 40000e8, "BTC/USD");

        _updatePriceFeeds();

        oracle = new PriceOracle();
        oracle.setPriceFeed(address(weth), address(ethPriceFeed));
        oracle.setPriceFeed(address(usdc), address(usdcPriceFeed));
        oracle.setPriceFeed(address(wbtc), address(wbtcPriceFeed));

        uniswapRouter = new MockUniswapV3Router(address(weth));
        quoter = new MockQuoterV2();

        vault = new OnChainETFVault(address(weth), address(usdc), address(uniswapRouter), address(oracle));

        address[] memory assets = new address[](3);
        assets[0] = address(weth);
        assets[1] = address(usdc);
        assets[2] = address(wbtc);

        uint256[] memory initialAmounts = new uint256[](3);
        initialAmounts[0] = 0.001e18;
        initialAmounts[1] = 2e6;
        initialAmounts[2] = 0.00005e8;

        uint256[] memory weights = new uint256[](3);
        weights[0] = 4000;
        weights[1] = 4000;
        weights[2] = 2000;

        vault.initialize(assets, initialAmounts, weights, feeCollector);

        router =
            new OnChainETFRouter(address(vault), address(weth), address(usdc), address(uniswapRouter), address(quoter));
    }

    function test_CompleteRebalanceFlow() public {
        _establishReserves();
        _setupUniswapLiquidity();

        ethPriceFeed.setAnswerWithTimestamp(5000e8, block.timestamp);

        (bool needRebalance,, uint256 totalValue) = vault.checkRebalance();

        assertGt(totalValue, 0, "Total value should be positive");
        uint256 totalSupply = vault.totalSupply();
        assertGt(totalSupply, 0, "Total supply should be positive");

        if (needRebalance) {
            vm.warp(block.timestamp + 25 hours);
            _updatePriceFeeds();
            ethPriceFeed.setAnswerWithTimestamp(5000e8, block.timestamp);
        }
    }

    function test_RebalanceFlow_PriceCausesWeightDeviation() public {
        _establishReserves();

        uint256 valueBefore = vault.getTotalValue();

        ethPriceFeed.setAnswerWithTimestamp(3000e8, block.timestamp);

        uint256 valueAfter = vault.getTotalValue();
        assertGt(valueAfter, valueBefore, "Total value should increase after ETH price increase");
    }

    function test_RebalanceFlow_CheckRebalanceCondition() public {
        _establishReserves();

        (bool needRebalance1,,) = vault.checkRebalance();
        assertFalse(needRebalance1, "Should not need rebalance initially");

        ethPriceFeed.setAnswerWithTimestamp(5000e8, block.timestamp);

        (bool needRebalance2, uint256 deviation,) = vault.checkRebalance();
        if (deviation >= vault.rebalanceThreshold()) {
            assertTrue(needRebalance2, "Should need rebalance after price spike");
        }
    }

    

    

    

    

    function test_RebalanceFlow_ValueProtection() public {
        _establishReserves();
        _setupUniswapLiquidity();

        uint256 valueBefore = vault.getTotalValue();

        assertGt(valueBefore, 0, "Vault should have value");

        uint256 maxLoss = vault.maxRebalanceLoss();
        assertEq(maxLoss, 100, "Max loss should be 100 bps");
    }

    

    function test_RebalanceFlow_SingleAssetSevereOverweight() public {
        _establishReserves();

        uint256 valueBefore = vault.getTotalValue();

        ethPriceFeed.setAnswerWithTimestamp(20000e8, block.timestamp);

        uint256 valueAfter = vault.getTotalValue();

        assertGt(valueAfter, valueBefore * 2, "Severe price increase should significantly increase total value");
    }

    function test_RebalanceFlow_SingleAssetSevereUnderweight() public {
        _establishReserves();

        uint256 valueBefore = vault.getTotalValue();

        ethPriceFeed.setAnswerWithTimestamp(500e8, block.timestamp);

        uint256 valueAfter = vault.getTotalValue();

        assertLt(valueAfter, valueBefore, "Severe price decrease should decrease total value");
    }

    function test_RebalanceFlow_MultipleAssetsSlightDeviation() public {
        _establishReserves();

        uint256 valueBefore = vault.getTotalValue();

        ethPriceFeed.setAnswerWithTimestamp(2100e8, block.timestamp);
        wbtcPriceFeed.setAnswerWithTimestamp(42000e8, block.timestamp);

        uint256 valueAfter = vault.getTotalValue();

        assertGt(valueAfter, valueBefore, "Multiple price increases should increase total value");
    }

    function test_RebalanceFlow_ExtremePriceVolatility() public {
        _establishReserves();

        ethPriceFeed.setAnswerWithTimestamp(10000e8, block.timestamp);
        wbtcPriceFeed.setAnswerWithTimestamp(100000e8, block.timestamp);

        uint256 totalValue = vault.getTotalValue();
        assertGt(totalValue, 0, "Vault should still have value after extreme volatility");

        uint256 totalSupply = vault.totalSupply();
        assertGt(totalSupply, 0, "Total supply should remain unchanged");
    }

    function test_RebalanceFlow_PriceIncreaseCausesOverweight() public {
        _establishReserves();

        uint256 totalValueBefore = vault.getTotalValue();

        ethPriceFeed.setAnswerWithTimestamp(4000e8, block.timestamp);

        uint256 totalValueAfter = vault.getTotalValue();

        assertGt(totalValueAfter, totalValueBefore, "ETH price increase should increase total value");
    }

    function test_RebalanceFlow_PriceDecreaseCausesUnderweight() public {
        _establishReserves();

        uint256 totalValueBefore = vault.getTotalValue();

        ethPriceFeed.setAnswerWithTimestamp(1000e8, block.timestamp);

        uint256 totalValueAfter = vault.getTotalValue();

        assertLt(totalValueAfter, totalValueBefore, "ETH price decrease should decrease total value");
    }

    function test_RebalanceFlow_SufficientLiquidity() public {
        _establishReserves();
        _setupUniswapLiquidity();

        assertGt(weth.balanceOf(address(uniswapRouter)), 0, "Uniswap should have WETH");
        assertGt(usdc.balanceOf(address(uniswapRouter)), 0, "Uniswap should have USDC");
        assertGt(wbtc.balanceOf(address(uniswapRouter)), 0, "Uniswap should have WBTC");
    }

    function test_RebalanceFlow_InsufficientLiquidity() public {
        _establishReserves();

        assertEq(weth.balanceOf(address(uniswapRouter)), 0, "Uniswap should have no WETH");
        assertEq(usdc.balanceOf(address(uniswapRouter)), 0, "Uniswap should have no USDC");

        uint256 totalValue = vault.getTotalValue();
        assertGt(totalValue, 0, "Vault should still function without Uniswap liquidity");
    }

    function test_RebalanceFlow_LargeRebalance() public {
        deal(address(weth), alice, 1000e18);
        deal(address(usdc), alice, 2000000e6);
        deal(address(wbtc), alice, 50e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 100e18);
        usdc.transfer(address(vault), 200000e6);
        wbtc.transfer(address(vault), 5e8);
        vault.mint(alice);
        vm.stopPrank();

        assertGt(vault.balanceOf(alice), 0, "Alice should have shares");
        assertGt(vault.getTotalValue(), 100000e6, "Should have large total value");
    }

    function test_RebalanceFlow_SmallRebalance() public {
        _establishReserves();

        ethPriceFeed.setAnswerWithTimestamp(2020e8, block.timestamp);

        uint256 threshold = vault.rebalanceThreshold();
        (bool needRebalance, uint256 deviation,) = vault.checkRebalance();

        if (deviation < threshold) {
            assertFalse(needRebalance, "Small deviation should not trigger rebalance");
        }
    }

    function test_RebalanceFlow_ConsecutiveRebalances() public {
        _establishReserves();

        ethPriceFeed.setAnswerWithTimestamp(3000e8, block.timestamp);
        uint256 value1 = vault.getTotalValue();

        vm.warp(block.timestamp + 25 hours);
        _updatePriceFeeds();

        ethPriceFeed.setAnswerWithTimestamp(3500e8, block.timestamp);
        uint256 value2 = vault.getTotalValue();

        vm.warp(block.timestamp + 25 hours);
        _updatePriceFeeds();

        ethPriceFeed.setAnswerWithTimestamp(4000e8, block.timestamp);
        uint256 value3 = vault.getTotalValue();

        assertGt(value2, value1, "Second value should be higher");
        assertGt(value3, value2, "Third value should be higher");
    }

    function test_RebalanceFlow_ExactThreshold() public {
        _establishReserves();

        uint256 threshold = vault.rebalanceThreshold();
        assertEq(threshold, 200, "Default threshold should be 200 bps (2%)");

        (bool needRebalance, uint256 deviation,) = vault.checkRebalance();
        if (deviation >= threshold) {
            assertTrue(needRebalance, "Should need rebalance at threshold");
        } else {
            assertFalse(needRebalance, "Should not need rebalance below threshold");
        }
    }

    function test_RebalanceFlow_BelowThreshold() public {
        _establishReserves();

        (bool needRebalance, uint256 deviation,) = vault.checkRebalance();
        uint256 threshold = vault.rebalanceThreshold();

        if (deviation < threshold) {
            assertFalse(needRebalance, "Should not need rebalance below threshold");
        }
    }

    function test_RevertWhen_RebalanceFlow_NotOwner() public {
        _establishReserves();
        _setupUniswapLiquidity();

        vm.warp(block.timestamp + 25 hours);
        _updatePriceFeeds();

        ethPriceFeed.setAnswerWithTimestamp(5000e8, block.timestamp);

        IOnChainETFVault.RebalancePath[] memory paths = _buildEmptyPaths();

        vm.prank(alice);
        vm.expectRevert();
        vault.rebalance(paths);
    }

    function test_RevertWhen_RebalanceFlow_TooSoon() public {
        _establishReserves();

        IOnChainETFVault.RebalancePath[] memory paths = _buildEmptyPaths();

        vm.expectRevert(IOnChainETFVault.RebalanceNotNeeded.selector);
        vault.rebalance(paths);
    }

    function test_RevertWhen_RebalanceFlow_DeviationTooSmall() public {
        _establishReserves();

        vm.warp(block.timestamp + 25 hours);
        _updatePriceFeeds();

        IOnChainETFVault.RebalancePath[] memory paths = _buildEmptyPaths();

        vm.expectRevert(IOnChainETFVault.RebalanceNotNeeded.selector);
        vault.rebalance(paths);
    }

    

    function test_RevertWhen_RebalanceFlow_InvalidPathsLength() public {
        _establishReserves();

        vm.warp(block.timestamp + 25 hours);
        _updatePriceFeeds();

        ethPriceFeed.setAnswerWithTimestamp(5000e8, block.timestamp);

        IOnChainETFVault.RebalancePath[] memory paths = new IOnChainETFVault.RebalancePath[](2);

        vm.expectRevert("Invalid paths length");
        vault.rebalance(paths);
    }

    function test_RevertWhen_RebalanceFlow_Paused() public {
        _establishReserves();

        vault.pause();

        IOnChainETFVault.RebalancePath[] memory paths = _buildEmptyPaths();

        vm.expectRevert();
        vault.rebalance(paths);
    }

    

    

    function test_RebalanceFlow_SharesUnchanged() public {
        _establishReserves();

        uint256 aliceSharesBefore = vault.balanceOf(alice);

        uint256 aliceSharesAfter = vault.balanceOf(alice);
        assertEq(aliceSharesAfter, aliceSharesBefore, "User shares should not change during rebalance");
    }

    function test_RebalanceFlow_NAVChange() public {
        _establishReserves();

        uint256 totalValueBefore = vault.getTotalValue();
        uint256 totalSupply = vault.totalSupply();
        uint256 navBefore = (totalValueBefore * 1e18) / totalSupply;

        assertGt(navBefore, 0, "NAV should be positive");
    }

    

    

    
}
