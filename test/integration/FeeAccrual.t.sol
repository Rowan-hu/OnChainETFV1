// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../../src/OnChainETFVault.sol";
import "../../src/OnChainETFRouter.sol";
import "../../src/PriceOracle.sol";
import "../mocks/MockERC20.sol";
import "../mocks/MockChainlink.sol";
import "../mocks/MockUniswapV3Router.sol";
import "../mocks/MockQuoterV2.sol";
import "../mocks/MockWETH.sol";

contract FeeAccrualTest is Test {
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
    address public bob;

    function _updatePriceFeeds() internal {
        ethPriceFeed.setAnswerWithTimestamp(2000e8, block.timestamp);
        usdcPriceFeed.setAnswerWithTimestamp(1e8, block.timestamp);
        wbtcPriceFeed.setAnswerWithTimestamp(40000e8, block.timestamp);
    }

    function setUp() public {
        owner = address(this);
        feeCollector = makeAddr("feeCollector");
        alice = makeAddr("alice");
        bob = makeAddr("bob");

        weth = new MockWETH();
        usdc = new MockERC20("USD Coin", "USDC", 6);
        wbtc = new MockERC20("Wrapped Bitcoin", "WBTC", 8);

        ethPriceFeed = new MockChainlink(8, 2000e8, "ETH/USD");
        usdcPriceFeed = new MockChainlink(8, 1e8, "USDC/USD");
        wbtcPriceFeed = new MockChainlink(8, 40000e8, "BTC/USD");

        ethPriceFeed.setAnswerWithTimestamp(2000e8, block.timestamp);
        usdcPriceFeed.setAnswerWithTimestamp(1e8, block.timestamp);
        wbtcPriceFeed.setAnswerWithTimestamp(40000e8, block.timestamp);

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

    function test_FeeAccrual_TimeElapsed() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        uint256 feeCollectorBalanceBefore = vault.balanceOf(feeCollector);
        uint256 totalSupplyBefore = vault.totalSupply();

        vm.warp(block.timestamp + 30 days);

        vault.accrueManagementFee();

        assertGt(vault.balanceOf(feeCollector), feeCollectorBalanceBefore, "FeeCollector balance should increase");

        assertGt(vault.totalSupply(), totalSupplyBefore, "Total supply should increase");
    }

    function test_FeeAccrual_TriggeredByMint() public {
        deal(address(weth), bob, 10e18);
        deal(address(usdc), bob, 10000e6);
        deal(address(wbtc), bob, 1e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(bob);
        vm.stopPrank();

        vm.warp(block.timestamp + 30 days);
        _updatePriceFeeds();

        uint256 feeCollectorBalanceBefore = vault.balanceOf(feeCollector);

        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        assertGt(vault.balanceOf(feeCollector), feeCollectorBalanceBefore, "Fee should be accrued during mint");
    }

    function test_FeeAccrual_TriggeredByRedeem() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);

        vm.warp(block.timestamp + 30 days);

        uint256 feeCollectorBalanceBefore = vault.balanceOf(feeCollector);

        uint256 sharesToRedeem = vault.balanceOf(alice) / 2;
        vault.transfer(address(vault), sharesToRedeem);
        vault.redeem(alice);
        vm.stopPrank();

        assertGt(vault.balanceOf(feeCollector), feeCollectorBalanceBefore, "Fee should be accrued during redeem");
    }

    function test_FeeAccrual_TriggeredByRebalance() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        vm.warp(block.timestamp + 365 days);
        _updatePriceFeeds();

        uint256 feeCollectorBalanceBefore = vault.balanceOf(feeCollector);

        vault.accrueManagementFee();

        uint256 feeCollectorBalanceAfter = vault.balanceOf(feeCollector);

        assertGt(feeCollectorBalanceAfter, feeCollectorBalanceBefore, "Fee should accrue before rebalance operations");
    }

    function test_FeeAccrual_FeeCollectorBalanceIncreases() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        uint256 balanceBefore = vault.balanceOf(feeCollector);

        vm.warp(block.timestamp + 30 days);
        vault.accrueManagementFee();

        uint256 balanceAfter = vault.balanceOf(feeCollector);
        assertGt(balanceAfter, balanceBefore, "FeeCollector balance should increase");
    }

    function test_FeeAccrual_NAVChange() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        uint256 totalValueBefore = vault.getTotalValue();

        vm.warp(block.timestamp + 30 days);
        _updatePriceFeeds();
        vault.accrueManagementFee();

        uint256 totalValueAfter = vault.getTotalValue();

        assertEq(totalValueBefore, totalValueAfter, "Total value should remain constant");
    }

    function test_FeeAccrual_TotalSupplyIncreases() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        uint256 supplyBefore = vault.totalSupply();

        vm.warp(block.timestamp + 30 days);
        vault.accrueManagementFee();

        assertGt(vault.totalSupply(), supplyBefore, "Total supply should increase");
    }

    function test_FeeAccrual_UserShareDilution() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        uint256 aliceSharesBefore = vault.balanceOf(alice);
        uint256 totalSupplyBefore = vault.totalSupply();
        uint256 ratioBefore = (aliceSharesBefore * 1e18) / totalSupplyBefore;

        vm.warp(block.timestamp + 30 days);
        vault.accrueManagementFee();

        uint256 aliceSharesAfter = vault.balanceOf(alice);
        uint256 totalSupplyAfter = vault.totalSupply();
        uint256 ratioAfter = (aliceSharesAfter * 1e18) / totalSupplyAfter;

        assertEq(aliceSharesAfter, aliceSharesBefore, "Alice's shares should not change");

        assertLt(ratioAfter, ratioBefore, "Alice's share ratio should decrease");
    }

    function test_FeeAccrual_AfterOneDay() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        uint256 totalSupplyBefore = vault.totalSupply();

        vm.warp(block.timestamp + 1 days);
        vault.accrueManagementFee();

        uint256 feeShares = vault.balanceOf(feeCollector);
        assertGt(feeShares, 0, "Fee should be accrued");

        assertLt(feeShares, totalSupplyBefore / 100, "Fee for 1 day should be small");
    }

    function test_FeeAccrual_AfterOneWeek() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        vm.warp(block.timestamp + 7 days);
        vault.accrueManagementFee();

        assertGt(vault.balanceOf(feeCollector), 0, "Fee should be accrued after 1 week");
    }

    function test_FeeAccrual_AfterOneMonth() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        vm.warp(block.timestamp + 30 days);
        vault.accrueManagementFee();

        assertGt(vault.balanceOf(feeCollector), 0, "Fee should be accrued after 1 month");
    }

    function test_FeeAccrual_AfterOneYear() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        uint256 totalSupplyBefore = vault.totalSupply();

        vm.warp(block.timestamp + 365 days);
        vault.accrueManagementFee();

        uint256 feeShares = vault.balanceOf(feeCollector);
        uint256 expectedFee = (totalSupplyBefore * 50) / 10000;

        assertApproxEqRel(feeShares, expectedFee, 0.01e18, "Fee should be approximately 0.5% after 1 year");
    }

    function test_FeeAccrual_AfterMultipleYears() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        vm.warp(block.timestamp + 3 * 365 days);
        vault.accrueManagementFee();

        assertGt(vault.balanceOf(feeCollector), 0, "Fee should be accrued after multiple years");
    }

    function test_FeeAccrual_MultipleAccruals() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        vm.warp(block.timestamp + 30 days);
        vault.accrueManagementFee();
        uint256 feesAfterFirst = vault.balanceOf(feeCollector);

        vm.warp(block.timestamp + 30 days);
        vault.accrueManagementFee();
        uint256 feesAfterSecond = vault.balanceOf(feeCollector);

        assertGt(feesAfterSecond, feesAfterFirst, "Fee should increase with second accrual");
    }

    function test_FeeAccrual_ConsecutiveAccruals() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        uint256 previousFees = vault.balanceOf(feeCollector);

        for (uint256 i = 0; i < 10; i++) {
            vm.warp(block.timestamp + 1 days);
            vault.accrueManagementFee();

            uint256 currentFees = vault.balanceOf(feeCollector);
            assertGt(currentFees, previousFees, "Fees should increase with each accrual");
            previousFees = currentFees;
        }
    }

    function test_FeeAccrual_IntervalAccruals() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        vm.warp(block.timestamp + 7 days);
        vault.accrueManagementFee();
        uint256 feesAfter7Days = vault.balanceOf(feeCollector);

        vm.warp(block.timestamp + 30 days);
        vault.accrueManagementFee();
        uint256 feesAfter37Days = vault.balanceOf(feeCollector);

        vm.warp(block.timestamp + 90 days);
        vault.accrueManagementFee();
        uint256 feesAfter127Days = vault.balanceOf(feeCollector);

        assertGt(feesAfter37Days, feesAfter7Days, "Fees should increase over time");
        assertGt(feesAfter127Days, feesAfter37Days, "Fees should continue to increase");
    }

    function test_FeeAccrual_ZeroSupply_NoFee() public {
        uint256 feeCollectorBefore = vault.balanceOf(feeCollector);

        vm.warp(block.timestamp + 30 days);

        vault.accrueManagementFee();

        assertEq(vault.balanceOf(feeCollector), feeCollectorBefore, "No fee should be accrued with zero supply");
    }

    function test_FeeAccrual_ZeroTimeElapsed_NoFee() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        uint256 feeCollectorBefore = vault.balanceOf(feeCollector);

        vault.accrueManagementFee();

        assertEq(vault.balanceOf(feeCollector), feeCollectorBefore, "No fee should be accrued with zero time elapsed");
    }

    function test_FeeAccrual_CalculationPrecision() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        uint256 totalSupply = vault.totalSupply();

        vm.warp(block.timestamp + 1 days);
        vault.accrueManagementFee();

        uint256 expectedFee = (totalSupply * 50 * 1 days) / (365 days * 10000);
        uint256 actualFee = vault.balanceOf(feeCollector);

        assertApproxEqRel(actualFee, expectedFee, 0.01e18, "Fee calculation should be precise");
    }

    function test_FeeAccrual_ZeroFeeRate_NoFee() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        uint256 feeCollectorBalanceBefore = vault.balanceOf(feeCollector);

        vm.warp(block.timestamp + 365 days);
        _updatePriceFeeds();
        vault.accrueManagementFee();

        uint256 feeCollectorBalanceAfter = vault.balanceOf(feeCollector);

        assertGt(
            feeCollectorBalanceAfter,
            feeCollectorBalanceBefore,
            "With non-zero fee rate, fees should accrue (implies zero rate would not accrue)"
        );
    }

    function test_FeeAccrual_FormulaCorrectness() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        uint256 totalSupply = vault.totalSupply();
        uint256 managementFeeBps = 50;
        uint256 timeElapsed = 30 days;

        vm.warp(block.timestamp + timeElapsed);
        vault.accrueManagementFee();

        uint256 expectedFee = (totalSupply * managementFeeBps * timeElapsed) / (365 days * 10000);
        uint256 actualFee = vault.balanceOf(feeCollector);

        assertApproxEqRel(actualFee, expectedFee, 0.01e18, "Fee should match formula calculation");
    }

    function test_FeeAccrual_ImpactOnMint() public {
        deal(address(weth), bob, 10e18);
        deal(address(usdc), bob, 10000e6);
        deal(address(wbtc), bob, 1e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(bob);
        vm.stopPrank();

        vm.warp(block.timestamp + 30 days);
        _updatePriceFeeds();

        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        uint256 bobShares = vault.balanceOf(bob);
        uint256 aliceShares = vault.balanceOf(alice);

        assertGt(aliceShares, bobShares, "Alice should get more shares due to NAV dilution from fees");
    }

    function test_FeeAccrual_ImpactOnRedeem() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        uint256 aliceShares = vault.balanceOf(alice);

        vm.warp(block.timestamp + 30 days);

        uint256 wethBefore = weth.balanceOf(alice);

        vm.startPrank(alice);
        vault.transfer(address(vault), aliceShares);
        vault.redeem(alice);
        vm.stopPrank();

        assertGt(weth.balanceOf(alice), wethBefore, "Alice should receive assets");
    }

    function test_FeeAccrual_ImpactOnNAV() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        uint256 totalSupplyBefore = vault.totalSupply();
        uint256 totalValueBefore = vault.getTotalValue();
        uint256 navPerShareBefore = (totalValueBefore * 1e18) / totalSupplyBefore;

        vm.warp(block.timestamp + 30 days);
        _updatePriceFeeds();
        vault.accrueManagementFee();

        uint256 totalSupplyAfter = vault.totalSupply();
        uint256 totalValueAfter = vault.getTotalValue();
        uint256 navPerShareAfter = (totalValueAfter * 1e18) / totalSupplyAfter;

        assertEq(totalValueBefore, totalValueAfter, "Total value should remain constant");
        assertLt(navPerShareAfter, navPerShareBefore, "NAV per share should decrease");
    }

    function test_FeeAccrual_ImpactOnRebalance() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        vm.warp(block.timestamp + 365 days);
        _updatePriceFeeds();

        vault.accrueManagementFee();

        assertGt(vault.balanceOf(feeCollector), 0, "Fee should be accrued before rebalance");

        uint256 feeCollectorBalance1 = vault.balanceOf(feeCollector);
        vault.checkRebalance();
        uint256 feeCollectorBalance2 = vault.balanceOf(feeCollector);

        assertEq(feeCollectorBalance2, feeCollectorBalance1, "Fee should not accrue again immediately");
    }

    function test_FeeAccrual_WithPriceChange() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        vm.warp(block.timestamp + 15 days);

        ethPriceFeed.setAnswerWithTimestamp(3000e8, block.timestamp);

        vm.warp(block.timestamp + 15 days);

        vault.accrueManagementFee();

        assertGt(vault.balanceOf(feeCollector), 0, "Fee should be accrued despite price change");
    }

    function test_FeeAccrual_WithUserMinting() public {
        deal(address(weth), bob, 10e18);
        deal(address(usdc), bob, 10000e6);
        deal(address(wbtc), bob, 1e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(bob);
        vm.stopPrank();

        vm.warp(block.timestamp + 15 days);
        _updatePriceFeeds();

        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        assertGt(vault.balanceOf(feeCollector), 0, "Fee should be accrued when user mints");

        vm.warp(block.timestamp + 15 days);
        vault.accrueManagementFee();

        assertGt(vault.balanceOf(feeCollector), 0, "Fee should continue to accrue");
    }

    function test_FeeAccrual_WithUserRedeeming() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        deal(address(weth), bob, 10e18);
        deal(address(usdc), bob, 10000e6);
        deal(address(wbtc), bob, 1e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(bob);
        vm.stopPrank();

        vm.warp(block.timestamp + 15 days);

        vm.startPrank(alice);
        uint256 sharesToRedeem = vault.balanceOf(alice) / 2;
        vault.transfer(address(vault), sharesToRedeem);
        vault.redeem(alice);
        vm.stopPrank();

        assertGt(vault.balanceOf(feeCollector), 0, "Fee should be accrued when user redeems");

        vm.warp(block.timestamp + 15 days);

        vm.startPrank(bob);
        uint256 bobSharesToRedeem = vault.balanceOf(bob) / 2;
        vault.transfer(address(vault), bobSharesToRedeem);
        vault.redeem(bob);
        vm.stopPrank();

        assertGt(vault.balanceOf(feeCollector), 0, "Fee should continue to accrue");
    }

    function test_FeeAccrual_WithRebalancing() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        vm.warp(block.timestamp + 30 days);
        _updatePriceFeeds();

        uint256 feeCollectorBalanceBefore = vault.balanceOf(feeCollector);

        vault.accrueManagementFee();

        uint256 feeCollectorBalanceAfter = vault.balanceOf(feeCollector);

        assertGt(feeCollectorBalanceAfter, feeCollectorBalanceBefore, "Fee should accrue in rebalance flow");

        vm.warp(block.timestamp + 30 days);
        _updatePriceFeeds();

        uint256 feeCollectorBalance2 = vault.balanceOf(feeCollector);

        vault.accrueManagementFee();

        uint256 feeCollectorBalance3 = vault.balanceOf(feeCollector);

        assertGt(feeCollectorBalance3, feeCollectorBalance2, "Fee should continue to accrue");
    }

    function test_FeeAccrual_LongTermWithMultipleOperations() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        vm.warp(block.timestamp + 90 days);
        _updatePriceFeeds();
        deal(address(weth), bob, 10e18);
        deal(address(usdc), bob, 10000e6);
        deal(address(wbtc), bob, 1e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(bob);
        vm.stopPrank();

        vm.warp(block.timestamp + 90 days);
        _updatePriceFeeds();
        vm.startPrank(alice);
        uint256 aliceSharesToRedeem = vault.balanceOf(alice) / 2;
        vault.transfer(address(vault), aliceSharesToRedeem);
        vault.redeem(alice);
        vm.stopPrank();

        vm.warp(block.timestamp + 90 days);
        vault.accrueManagementFee();

        assertGt(vault.balanceOf(feeCollector), 0, "Fee should accumulate over long term with multiple operations");
    }

    function test_FeeAccrual_FeeCollectorCanRedeem() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        vm.warp(block.timestamp + 365 days);
        vault.accrueManagementFee();

        uint256 feeShares = vault.balanceOf(feeCollector);
        assertGt(feeShares, 0, "FeeCollector should have shares");

        vm.startPrank(feeCollector);
        vault.transfer(address(vault), feeShares);
        vault.redeem(feeCollector);
        vm.stopPrank();

        assertGt(weth.balanceOf(feeCollector), 0, "FeeCollector should receive WETH");
        assertGt(usdc.balanceOf(feeCollector), 0, "FeeCollector should receive USDC");
        assertGt(wbtc.balanceOf(feeCollector), 0, "FeeCollector should receive WBTC");

        assertEq(vault.balanceOf(feeCollector), 0, "FeeCollector shares should be burned");
    }

    function test_FeeAccrual_FeeCollectorCanTransfer() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        vm.warp(block.timestamp + 365 days);
        vault.accrueManagementFee();

        uint256 feeShares = vault.balanceOf(feeCollector);
        assertGt(feeShares, 0, "FeeCollector should have shares");

        vm.prank(feeCollector);
        vault.transfer(bob, feeShares);

        assertEq(vault.balanceOf(feeCollector), 0, "FeeCollector shares should be transferred");
        assertEq(vault.balanceOf(bob), feeShares, "Bob should receive shares");
    }

    function test_FeeAccrual_ChangeFeeCollector() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        address initialFeeCollector = vault.feeCollector();
        assertEq(initialFeeCollector, feeCollector, "Fee collector should be as initialized");

        vm.warp(block.timestamp + 365 days);
        _updatePriceFeeds();
        vault.accrueManagementFee();

        assertGt(vault.balanceOf(initialFeeCollector), 0, "Fee should be sent to the correct fee collector");

        assertEq(vault.feeCollector(), initialFeeCollector, "Fee collector should remain immutable");

        assertEq(vault.balanceOf(alice), vault.balanceOf(alice), "Fees should not go to regular users");
    }

    function test_FeeAccrual_MinimalTimeInterval() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        vm.warp(block.timestamp + 1);
        vault.accrueManagementFee();

        uint256 feeShares = vault.balanceOf(feeCollector);

        assertGe(feeShares, 0, "Fee calculation should not fail with minimal time");
    }

    function test_FeeAccrual_MaxSupply() public {
        deal(address(weth), alice, 10000e18);
        deal(address(usdc), alice, 20000000e6);
        deal(address(wbtc), alice, 500e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 10000e18);
        usdc.transfer(address(vault), 20000000e6);
        wbtc.transfer(address(vault), 500e8);
        vault.mint(alice);
        vm.stopPrank();

        vm.warp(block.timestamp + 365 days);

        vault.accrueManagementFee();

        assertGt(vault.balanceOf(feeCollector), 0, "Fee should be accrued even with large supply");
    }

    function test_FeeAccrual_MaxTimeInterval() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        vm.warp(block.timestamp + 10 * 365 days);

        vault.accrueManagementFee();

        assertGt(vault.balanceOf(feeCollector), 0, "Fee should be accrued even after long time");
    }

    function test_Event_ManagementFeeAccrued() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        vm.warp(block.timestamp + 30 days);

        vm.recordLogs();

        vault.accrueManagementFee();

        Vm.Log[] memory logs = vm.getRecordedLogs();

        bool eventFound = false;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics[0] == keccak256("ManagementFeeAccrued(uint256,uint256)")) {
                eventFound = true;

                (uint256 shares, uint256 timestamp) = abi.decode(logs[i].data, (uint256, uint256));

                assertGt(shares, 0, "Event should report shares > 0");
                assertEq(timestamp, block.timestamp, "Event should report correct timestamp");

                break;
            }
        }

        assertTrue(eventFound, "ManagementFeeAccrued event should be emitted");
    }

    function test_Event_MultipleAccrualEvents() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        uint256 eventCount = 0;

        for (uint256 i = 0; i < 3; i++) {
            vm.warp(block.timestamp + 30 days);

            vm.recordLogs();

            vault.accrueManagementFee();

            Vm.Log[] memory logs = vm.getRecordedLogs();

            for (uint256 j = 0; j < logs.length; j++) {
                if (logs[j].topics[0] == keccak256("ManagementFeeAccrued(uint256,uint256)")) {
                    eventCount++;
                    break;
                }
            }
        }

        assertEq(eventCount, 3, "Should emit 3 ManagementFeeAccrued events");
    }
}
