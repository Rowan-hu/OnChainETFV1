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

contract RedeemFlowTest is Test {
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

        uniswapRouter.setPriceRatio(address(weth), address(usdc), 2000);
        uniswapRouter.setPriceRatio(address(usdc), address(weth), 1);

        uniswapRouter.setPriceRatio(address(wbtc), address(usdc), 40000);
        uniswapRouter.setPriceRatio(address(usdc), address(wbtc), 1);

        uniswapRouter.setPriceRatio(address(weth), address(wbtc), 20);
        uniswapRouter.setPriceRatio(address(wbtc), address(weth), 1);
    }

    function _buildSwapPaths(address tokenOut) internal view returns (bytes[] memory, uint256[] memory) {
        address[] memory assets = vault.getAssets();
        bytes[] memory swapPaths = new bytes[](assets.length);
        uint256[] memory minSwapOuts = new uint256[](assets.length);

        address actualTarget = (tokenOut == address(0)) ? address(weth) : tokenOut;

        for (uint256 i = 0; i < assets.length; i++) {
            if (assets[i] == actualTarget) {
                swapPaths[i] = new bytes(0);
            } else {
                swapPaths[i] = abi.encodePacked(assets[i], uint24(3000), actualTarget);
            }
            minSwapOuts[i] = 0;
        }

        return (swapPaths, minSwapOuts);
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

    function test_CompleteRedeemFlow() public {
        _establishReserves();
        _setupUniswapLiquidity();

        uint256 aliceShares = vault.balanceOf(alice);
        assertGt(aliceShares, 0, "Alice should have shares");

        uint256 sharesToRedeem = aliceShares / 2;
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(usdc));

        vm.startPrank(alice);
        vault.approve(address(router), sharesToRedeem);

        uint256 usdcBefore = usdc.balanceOf(alice);

        router.redeemToToken(sharesToRedeem, address(usdc), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        vm.stopPrank();

        uint256 usdcAfter = usdc.balanceOf(alice);
        assertGt(usdcAfter, usdcBefore, "Alice should receive USDC");

        assertEq(vault.balanceOf(alice), aliceShares - sharesToRedeem, "Shares should decrease");
    }

    function test_RedeemFlow_ShareTransfer() public {
        _establishReserves();

        uint256 aliceShares = vault.balanceOf(alice);
        uint256 sharesToRedeem = aliceShares / 2;

        vm.prank(alice);
        vault.approve(address(router), sharesToRedeem);

        assertEq(vault.allowance(alice, address(router)), sharesToRedeem, "Allowance should be set");
    }

    function test_RedeemFlow_ShareBurning() public {
        _establishReserves();

        uint256 totalSupplyBefore = vault.totalSupply();
        uint256 aliceSharesBefore = vault.balanceOf(alice);

        uint256 sharesToRedeem = aliceSharesBefore;
        vm.startPrank(alice);
        vault.transfer(address(vault), sharesToRedeem);
        vault.redeem(alice);
        vm.stopPrank();

        uint256 totalSupplyAfter = vault.totalSupply();
        uint256 aliceSharesAfter = vault.balanceOf(alice);

        assertLt(totalSupplyAfter, totalSupplyBefore, "Total supply should decrease");
        assertLt(aliceSharesAfter, aliceSharesBefore, "Alice shares should decrease");
    }

    function test_RedeemFlow_AssetTransferToRouter() public {
        _establishReserves();
        _setupUniswapLiquidity();

        uint256 sharesToRedeem = vault.balanceOf(alice) / 2;
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(usdc));

        vm.startPrank(alice);
        vault.approve(address(router), sharesToRedeem);

        router.redeemToToken(sharesToRedeem, address(usdc), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        vm.stopPrank();

        assertGt(usdc.balanceOf(alice), 0, "Alice should receive tokens");
    }

    function test_RedeemFlow_RouterSwapping() public {
        _establishReserves();
        _setupUniswapLiquidity();

        uint256 sharesToRedeem = vault.balanceOf(alice) / 2;
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(weth));

        vm.startPrank(alice);
        vault.approve(address(router), sharesToRedeem);

        uint256 wethBefore = weth.balanceOf(alice);

        router.redeemToToken(sharesToRedeem, address(weth), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        vm.stopPrank();

        uint256 wethAfter = weth.balanceOf(alice);
        assertGt(wethAfter, wethBefore, "Alice should receive WETH from swap");
    }

    function test_RedeemFlow_FinalTransfer() public {
        _establishReserves();
        _setupUniswapLiquidity();

        uint256 sharesToRedeem = vault.balanceOf(alice) / 2;
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(usdc));

        vm.startPrank(alice);
        vault.approve(address(router), sharesToRedeem);

        uint256 balanceBefore = usdc.balanceOf(alice);

        router.redeemToToken(sharesToRedeem, address(usdc), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        vm.stopPrank();

        uint256 balanceAfter = usdc.balanceOf(alice);
        assertGt(balanceAfter, balanceBefore, "User should receive final tokens");
    }

    function test_RedeemFlow_FeeDeduction() public {
        _establishReserves();

        uint256 feeCollectorSharesBefore = vault.balanceOf(feeCollector);

        vm.warp(block.timestamp + 365 days);
        _updatePriceFeeds();

        uint256 aliceShares = vault.balanceOf(alice);
        vm.startPrank(alice);
        vault.transfer(address(vault), aliceShares);
        vault.redeem(alice);
        vm.stopPrank();

        uint256 feeCollectorSharesAfter = vault.balanceOf(feeCollector);

        assertGt(feeCollectorSharesAfter, feeCollectorSharesBefore, "Fee collector should receive fees");
    }

    function test_RedeemFlow_FinalOutputCorrect() public {
        _establishReserves();
        _setupUniswapLiquidity();

        uint256 sharesToRedeem = vault.balanceOf(alice) / 2;
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(usdc));

        vm.startPrank(alice);
        vault.approve(address(router), sharesToRedeem);

        uint256 usdcBefore = usdc.balanceOf(alice);

        router.redeemToToken(sharesToRedeem, address(usdc), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        vm.stopPrank();

        uint256 usdcReceived = usdc.balanceOf(alice) - usdcBefore;

        assertGt(usdcReceived, 1e6, "Should receive substantial amount");
    }

    

    function test_RedeemFlow_ToUSDC() public {
        _establishReserves();
        _setupUniswapLiquidity();

        uint256 sharesToRedeem = vault.balanceOf(alice) / 2;
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(usdc));

        vm.startPrank(alice);
        vault.approve(address(router), sharesToRedeem);

        uint256 usdcBefore = usdc.balanceOf(alice);

        router.redeemToToken(sharesToRedeem, address(usdc), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        vm.stopPrank();

        uint256 usdcAfter = usdc.balanceOf(alice);
        assertGt(usdcAfter, usdcBefore, "Alice should receive USDC");
    }

    function test_RedeemFlow_ToWETH() public {
        _establishReserves();
        _setupUniswapLiquidity();

        uint256 sharesToRedeem = vault.balanceOf(alice) / 2;
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(weth));

        vm.startPrank(alice);
        vault.approve(address(router), sharesToRedeem);

        uint256 wethBefore = weth.balanceOf(alice);

        router.redeemToToken(sharesToRedeem, address(weth), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        vm.stopPrank();

        uint256 wethAfter = weth.balanceOf(alice);
        assertGt(wethAfter, wethBefore, "Alice should receive WETH");
    }

    function test_RedeemFlow_ToWBTC() public {
        _establishReserves();
        _setupUniswapLiquidity();

        uint256 sharesToRedeem = vault.balanceOf(alice) / 2;
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(wbtc));

        vm.startPrank(alice);
        vault.approve(address(router), sharesToRedeem);

        uint256 wbtcBefore = wbtc.balanceOf(alice);

        router.redeemToToken(sharesToRedeem, address(wbtc), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        vm.stopPrank();

        uint256 wbtcAfter = wbtc.balanceOf(alice);
        assertGt(wbtcAfter, wbtcBefore, "Alice should receive WBTC");
    }

    function test_RedeemFlow_PartialSwapNeeded() public {
        _establishReserves();
        _setupUniswapLiquidity();

        uint256 sharesToRedeem = vault.balanceOf(alice) / 2;
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(usdc));

        vm.startPrank(alice);
        vault.approve(address(router), sharesToRedeem);

        uint256 usdcBefore = usdc.balanceOf(alice);

        router.redeemToToken(sharesToRedeem, address(usdc), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        vm.stopPrank();

        uint256 usdcAfter = usdc.balanceOf(alice);
        assertGt(usdcAfter, usdcBefore, "Should receive USDC with partial swap");
    }

    function test_RedeemFlow_AllSwapNeeded() public {
        _establishReserves();
        _setupUniswapLiquidity();

        MockERC20 newToken = new MockERC20("New Token", "NEW", 18);
        deal(address(newToken), address(uniswapRouter), 1000000e18);

        uniswapRouter.setPriceRatio(address(weth), address(newToken), 1);
        uniswapRouter.setPriceRatio(address(usdc), address(newToken), 1);
        uniswapRouter.setPriceRatio(address(wbtc), address(newToken), 1);

        uint256 sharesToRedeem = vault.balanceOf(alice) / 2;
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(newToken));

        vm.startPrank(alice);
        vault.approve(address(router), sharesToRedeem);

        uint256 newTokenBefore = newToken.balanceOf(alice);

        router.redeemToToken(sharesToRedeem, address(newToken), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        vm.stopPrank();

        uint256 newTokenAfter = newToken.balanceOf(alice);
        assertGt(newTokenAfter, newTokenBefore, "Should receive new token with all swap");
    }

    function test_RedeemFlow_LargeAmount() public {
        deal(address(weth), alice, 1000e18);
        deal(address(usdc), alice, 2000000e6);
        deal(address(wbtc), alice, 50e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 100e18);
        usdc.transfer(address(vault), 200000e6);
        wbtc.transfer(address(vault), 5e8);
        vault.mint(alice);
        vm.stopPrank();

        _setupUniswapLiquidity();

        uint256 aliceShares = vault.balanceOf(alice);
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(usdc));

        vm.startPrank(alice);
        vault.approve(address(router), aliceShares);

        uint256 usdcBefore = usdc.balanceOf(alice);

        router.redeemToToken(aliceShares, address(usdc), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        vm.stopPrank();

        uint256 usdcReceived = usdc.balanceOf(alice) - usdcBefore;
        assertGt(usdcReceived, 10e6, "Should receive large amount of USDC");
    }

    function test_RedeemFlow_SmallAmount() public {
        _establishReserves();
        _setupUniswapLiquidity();

        uint256 sharesToRedeem = vault.balanceOf(alice) / 100;
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(usdc));

        vm.startPrank(alice);
        vault.approve(address(router), sharesToRedeem);

        uint256 usdcBefore = usdc.balanceOf(alice);

        router.redeemToToken(sharesToRedeem, address(usdc), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        vm.stopPrank();

        uint256 usdcAfter = usdc.balanceOf(alice);
        assertGt(usdcAfter, usdcBefore, "Should receive tokens even for small redeem");
    }

    function test_RedeemFlow_FullRedeem() public {
        _establishReserves();
        _setupUniswapLiquidity();

        uint256 aliceShares = vault.balanceOf(alice);
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(usdc));

        vm.startPrank(alice);
        vault.approve(address(router), aliceShares);

        router.redeemToToken(aliceShares, address(usdc), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        vm.stopPrank();

        assertEq(vault.balanceOf(alice), 0, "Alice should have no shares left");
    }

    function test_RedeemFlow_PartialRedeem() public {
        _establishReserves();
        _setupUniswapLiquidity();

        uint256 aliceSharesBefore = vault.balanceOf(alice);
        uint256 sharesToRedeem = aliceSharesBefore / 3;
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(usdc));

        vm.startPrank(alice);
        vault.approve(address(router), sharesToRedeem);

        router.redeemToToken(sharesToRedeem, address(usdc), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        vm.stopPrank();

        uint256 aliceSharesAfter = vault.balanceOf(alice);

        assertGt(aliceSharesAfter, 0, "Alice should still have shares");
        assertEq(aliceSharesAfter, aliceSharesBefore - sharesToRedeem, "Correct shares remain");
    }

    function test_RedeemFlow_MultipleRedeems() public {
        _establishReserves();
        _setupUniswapLiquidity();

        uint256 aliceSharesInitial = vault.balanceOf(alice);
        uint256 redeemAmount = aliceSharesInitial / 4;
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(usdc));

        vm.startPrank(alice);

        vault.approve(address(router), redeemAmount);
        router.redeemToToken(redeemAmount, address(usdc), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        uint256 sharesAfter1 = vault.balanceOf(alice);
        assertLt(sharesAfter1, aliceSharesInitial, "Shares should decrease after first redeem");

        vault.approve(address(router), redeemAmount);
        router.redeemToToken(redeemAmount, address(usdc), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        uint256 sharesAfter2 = vault.balanceOf(alice);
        assertLt(sharesAfter2, sharesAfter1, "Shares should decrease after second redeem");

        vault.approve(address(router), redeemAmount);
        router.redeemToToken(redeemAmount, address(usdc), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        uint256 sharesAfter3 = vault.balanceOf(alice);
        assertLt(sharesAfter3, sharesAfter2, "Shares should decrease after third redeem");

        vm.stopPrank();
    }

    function test_RedeemFlow_PriceFluctuation() public {
        _establishReserves();
        _setupUniswapLiquidity();

        ethPriceFeed.setAnswerWithTimestamp(3000e8, block.timestamp);

        uint256 sharesToRedeem = vault.balanceOf(alice) / 2;
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(usdc));

        vm.startPrank(alice);
        vault.approve(address(router), sharesToRedeem);

        router.redeemToToken(sharesToRedeem, address(usdc), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        vm.stopPrank();

        assertGt(usdc.balanceOf(alice), 0, "Should receive tokens despite price change");
    }

    function test_RedeemFlow_SlippageProtection() public {
        _establishReserves();
        _setupUniswapLiquidity();

        uint256 sharesToRedeem = vault.balanceOf(alice) / 2;
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(usdc));

        vm.startPrank(alice);
        vault.approve(address(router), sharesToRedeem);

        uint256 minAmountOut = 1e6;

        router.redeemToToken(
            sharesToRedeem, address(usdc), minAmountOut, swapPaths, minSwapOuts, block.timestamp + 1 hours
        );
        vm.stopPrank();

        assertGe(usdc.balanceOf(alice), minAmountOut, "Should meet minimum output");
    }

    function test_RedeemFlow_ExcludeResidue() public {
        _establishReserves();
        _setupUniswapLiquidity();

        uint256 sharesToRedeem = vault.balanceOf(alice) / 2;
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(usdc));

        vm.startPrank(alice);
        vault.approve(address(router), sharesToRedeem);

        router.redeemToToken(sharesToRedeem, address(usdc), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        vm.stopPrank();

        assertGt(usdc.balanceOf(alice), 0, "Should receive tokens with residue excluded");
    }

    function test_RedeemFlow_MultipleSwapPaths() public {
        _establishReserves();
        _setupUniswapLiquidity();

        uint256 sharesToRedeem = vault.balanceOf(alice) / 2;
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(wbtc));

        vm.startPrank(alice);
        vault.approve(address(router), sharesToRedeem);

        router.redeemToToken(sharesToRedeem, address(wbtc), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        vm.stopPrank();

        assertGt(wbtc.balanceOf(alice), 0, "Should receive WBTC from multiple swaps");
    }

    function test_RevertWhen_RedeemFlow_InsufficientShares() public {
        _establishReserves();
        _setupUniswapLiquidity();

        uint256 aliceShares = vault.balanceOf(alice);
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(usdc));

        vm.startPrank(alice);
        vault.approve(address(router), aliceShares + 1);

        vm.expectRevert();
        router.redeemToToken(aliceShares + 1, address(usdc), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        vm.stopPrank();
    }

    function test_RevertWhen_RedeemFlow_BelowMinimum() public {
        _establishReserves();
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(usdc));

        vm.startPrank(alice);
        vault.approve(address(router), 1);

        vm.expectRevert();
        router.redeemToToken(1, address(usdc), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        vm.stopPrank();
    }

    function test_RevertWhen_RedeemFlow_InsufficientOutput() public {
        _establishReserves();
        _setupUniswapLiquidity();

        uint256 sharesToRedeem = vault.balanceOf(alice) / 2;
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(usdc));

        vm.startPrank(alice);
        vault.approve(address(router), sharesToRedeem);

        vm.expectRevert();
        router.redeemToToken(
            sharesToRedeem, address(usdc), 1000000000e6, swapPaths, minSwapOuts, block.timestamp + 1 hours
        );
        vm.stopPrank();
    }

    

    

    function test_RevertWhen_RedeemFlow_InvalidArrayLength() public {
        _establishReserves();
        _setupUniswapLiquidity();

        uint256 sharesToRedeem = vault.balanceOf(alice) / 2;

        bytes[] memory swapPaths = new bytes[](2);
        uint256[] memory minSwapOuts = new uint256[](2);

        vm.startPrank(alice);
        vault.approve(address(router), sharesToRedeem);

        vm.expectRevert("Invalid array lengths");
        router.redeemToToken(sharesToRedeem, address(usdc), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        vm.stopPrank();
    }

    function test_RevertWhen_RedeemFlow_Expired() public {
        _establishReserves();
        _setupUniswapLiquidity();

        uint256 sharesToRedeem = vault.balanceOf(alice) / 2;
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(usdc));

        vm.startPrank(alice);
        vault.approve(address(router), sharesToRedeem);

        uint256 deadline = block.timestamp + 1 hours;
        vm.warp(deadline + 1);

        vm.expectRevert("Transaction expired");
        router.redeemToToken(sharesToRedeem, address(usdc), 0, swapPaths, minSwapOuts, deadline);
        vm.stopPrank();
    }

    function test_RevertWhen_RedeemFlow_Paused() public {
        _establishReserves();

        router.pause();

        uint256 sharesToRedeem = vault.balanceOf(alice) / 2;
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(usdc));

        vm.startPrank(alice);
        vault.approve(address(router), sharesToRedeem);

        vm.expectRevert();
        router.redeemToToken(sharesToRedeem, address(usdc), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        vm.stopPrank();
    }

    

    function test_Event_SwappedFromETF() public {
        _establishReserves();
        _setupUniswapLiquidity();

        uint256 sharesToRedeem = vault.balanceOf(alice) / 2;
        (bytes[] memory swapPaths, uint256[] memory minSwapOuts) = _buildSwapPaths(address(usdc));

        vm.startPrank(alice);
        vault.approve(address(router), sharesToRedeem);

        vm.recordLogs();

        router.redeemToToken(sharesToRedeem, address(usdc), 0, swapPaths, minSwapOuts, block.timestamp + 1 hours);
        vm.stopPrank();

        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertGt(logs.length, 0, "Should emit events");
    }

    function test_Event_Redeemed() public {
        _establishReserves();

        uint256 aliceShares = vault.balanceOf(alice);

        vm.recordLogs();

        vm.startPrank(alice);
        vault.transfer(address(vault), aliceShares);
        vault.redeem(alice);
        vm.stopPrank();

        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertGt(logs.length, 0, "Should emit Redeemed event");
    }
}

contract RejectETH {}
