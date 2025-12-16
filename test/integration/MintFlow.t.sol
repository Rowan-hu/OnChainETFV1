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
import "../utils/TestHelper.sol";

contract MintFlowTest is Test, TestHelper {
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

    function test_CompleteMintFlow() public {
        deal(address(weth), bob, 10e18);
        deal(address(usdc), bob, 10000e6);
        deal(address(wbtc), bob, 1e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        uint256 bobShares = vault.mint(bob);
        vm.stopPrank();

        require(bobShares > 0, "Bob mint failed");
        require(vault.totalSupply() > 0, "No total supply");

        uniswapRouter.setPriceRatio(address(usdc), address(weth), 5);
        uniswapRouter.setPriceRatio(address(usdc), address(wbtc), 25);
        quoter.setPriceRatio(address(usdc), address(weth), 5);
        quoter.setPriceRatio(address(usdc), address(wbtc), 25);

        deal(address(weth), address(uniswapRouter), 100e18);
        deal(address(wbtc), address(uniswapRouter), 10e8);

        uint256 sharesToMint = 200e18;
        uint256 maxUsdcIn = 15000e6;

        bytes[] memory swapPaths = new bytes[](3);
        swapPaths[0] = abi.encodePacked(address(weth), uint24(3000), address(usdc));
        swapPaths[1] = "";
        swapPaths[2] = abi.encodePacked(address(wbtc), uint24(3000), address(usdc));

        uint256[] memory maxUsdcPerSwap = new uint256[](3);
        maxUsdcPerSwap[0] = 5000e6;
        maxUsdcPerSwap[1] = 5000e6;
        maxUsdcPerSwap[2] = 5000e6;

        deal(address(usdc), alice, maxUsdcIn);

        uint256 aliceUsdcBefore = usdc.balanceOf(alice);
        uint256 totalSupplyBefore = vault.totalSupply();

        vm.startPrank(alice);
        usdc.approve(address(router), maxUsdcIn);

        (uint256 usdcSpent, uint256 usdcRefund) =
            router.mintExactShares(sharesToMint, maxUsdcIn, swapPaths, maxUsdcPerSwap, block.timestamp + 1 hours);
        vm.stopPrank();

        uint256 sharesReceived = vault.balanceOf(alice);
        assertGe(sharesReceived, sharesToMint - 100, "Shares >= target - tolerance");
        assertLe(sharesReceived, sharesToMint, "Shares <= target");

        assertGt(usdcSpent, 0, "Should spend USDC");
        assertLe(usdcSpent, maxUsdcIn, "Should not exceed max");

        uint256 actualUsdcSpent = aliceUsdcBefore - usdc.balanceOf(alice);
        assertEq(actualUsdcSpent, maxUsdcIn - usdcRefund, "USDC spent matches");

        assertEq(vault.totalSupply(), totalSupplyBefore + sharesReceived, "Total supply increased");

        assertEq(usdc.balanceOf(address(router)), 0, "No residual USDC");
        assertEq(weth.balanceOf(address(router)), 0, "No residual WETH");
        assertEq(wbtc.balanceOf(address(router)), 0, "No residual WBTC");
    }

    function test_MintFlow_UserApproval() public {
        uint256 aliceUsdcAmount = 10000e6;
        deal(address(usdc), alice, aliceUsdcAmount);

        assertEq(usdc.balanceOf(alice), aliceUsdcAmount, "Alice should have USDC");

        assertEq(usdc.allowance(alice, address(router)), 0, "Initial allowance should be 0");

        uint256 approvalAmount = 5000e6;

        vm.prank(alice);

        usdc.approve(address(router), approvalAmount);

        assertEq(usdc.allowance(alice, address(router)), approvalAmount, "Allowance should be set to approval amount");

        uint256 transferAmount = 1000e6;

        vm.prank(address(router));

        bool success = usdc.transferFrom(alice, bob, transferAmount);

        assertTrue(success, "Transfer should succeed");

        assertEq(usdc.balanceOf(alice), aliceUsdcAmount - transferAmount, "Alice USDC should decrease");
        assertEq(usdc.balanceOf(bob), transferAmount, "Bob should receive USDC");

        assertEq(
            usdc.allowance(alice, address(router)),
            approvalAmount - transferAmount,
            "Allowance should decrease after transfer"
        );

        uint256 excessAmount = approvalAmount;

        vm.prank(address(router));

        vm.expectRevert();
        usdc.transferFrom(alice, bob, excessAmount);

        uint256 additionalApproval = 3000e6;

        vm.prank(alice);

        usdc.approve(address(router), additionalApproval);

        assertEq(usdc.allowance(alice, address(router)), additionalApproval, "New allowance should be set");

        vm.prank(alice);

        usdc.approve(address(router), 0);

        assertEq(usdc.allowance(alice, address(router)), 0, "Allowance should be revoked");

        vm.prank(address(router));
        vm.expectRevert();
        usdc.transferFrom(alice, bob, 1);
    }

    function test_MintFlow_RouterQuoting() public {
        _setupFirstMintForQuoting();

        quoter.setPriceRatio(address(usdc), address(weth), 5);
        quoter.setPriceRatio(address(usdc), address(wbtc), 25);

        bytes[] memory swapPaths = _prepareSwapPathsForQuoting();

        uint256 sharesToMint = 200e18;
        uint256 estimatedCost = router.quoteMintCost(sharesToMint, swapPaths);

        assertGt(estimatedCost, 0, "Cost should be > 0");

        uint256[] memory reserves = vault.getReserves();
        uint256 neededUsdc = (sharesToMint * reserves[1]) / vault.totalSupply();
        assertGe(estimatedCost, neededUsdc, "Cost >= needed USDC");

        assertEq(router.quoteMintCost(sharesToMint, swapPaths), estimatedCost, "Quotes should be consistent");

        assertGt(router.quoteMintCost(sharesToMint * 2, swapPaths), estimatedCost, "More shares cost more");

        assertLt(router.quoteMintCost(sharesToMint / 2, swapPaths), estimatedCost, "Fewer shares cost less");
    }

    function _setupFirstMintForQuoting() internal returns (uint256) {
        deal(address(weth), bob, 10e18);
        deal(address(usdc), bob, 10000e6);
        deal(address(wbtc), bob, 1e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        uint256 shares = vault.mint(bob);
        vm.stopPrank();

        return shares;
    }

    function _prepareSwapPathsForQuoting() internal view returns (bytes[] memory) {
        bytes[] memory swapPaths = new bytes[](3);
        swapPaths[0] = abi.encodePacked(address(weth), uint24(3000), address(usdc));
        swapPaths[1] = "";
        swapPaths[2] = abi.encodePacked(address(wbtc), uint24(3000), address(usdc));
        return swapPaths;
    }

    function test_MintFlow_RouterSwapping() public {
        _setupForSwapTest();

        uint256 sharesToMint = 100e18;
        uint256 maxUsdcIn = 5000e6;

        deal(address(usdc), alice, maxUsdcIn);

        uint256 vaultWethBefore = weth.balanceOf(address(vault));
        uint256 vaultUsdcBefore = usdc.balanceOf(address(vault));
        uint256 vaultWbtcBefore = wbtc.balanceOf(address(vault));

        bytes[] memory swapPaths = new bytes[](3);
        swapPaths[0] = abi.encodePacked(address(weth), uint24(3000), address(usdc));
        swapPaths[1] = "";
        swapPaths[2] = abi.encodePacked(address(wbtc), uint24(3000), address(usdc));

        uint256[] memory maxUsdcPerSwap = new uint256[](3);
        maxUsdcPerSwap[0] = 1500e6;
        maxUsdcPerSwap[1] = 2000e6;
        maxUsdcPerSwap[2] = 1500e6;

        vm.startPrank(alice);
        usdc.approve(address(router), maxUsdcIn);
        (uint256 usdcSpent,) =
            router.mintExactShares(sharesToMint, maxUsdcIn, swapPaths, maxUsdcPerSwap, block.timestamp + 1 hours);
        vm.stopPrank();

        assertGt(usdcSpent, 0, "Should spend USDC");

        assertGt(weth.balanceOf(address(vault)), vaultWethBefore, "Vault WETH increased");
        assertGt(usdc.balanceOf(address(vault)), vaultUsdcBefore, "Vault USDC increased");
        assertGt(wbtc.balanceOf(address(vault)), vaultWbtcBefore, "Vault WBTC increased");

        assertEq(weth.balanceOf(address(router)), 0, "No residual WETH");
        assertEq(usdc.balanceOf(address(router)), 0, "No residual USDC");
        assertEq(wbtc.balanceOf(address(router)), 0, "No residual WBTC");

        assertGt(vault.balanceOf(alice), 0, "Alice received shares");
    }

    function _setupForSwapTest() internal {
        deal(address(weth), bob, 10e18);
        deal(address(usdc), bob, 10000e6);
        deal(address(wbtc), bob, 1e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(bob);
        vm.stopPrank();

        uniswapRouter.setPriceRatio(address(usdc), address(weth), 5);
        uniswapRouter.setPriceRatio(address(usdc), address(wbtc), 25);
        quoter.setPriceRatio(address(usdc), address(weth), 5);
        quoter.setPriceRatio(address(usdc), address(wbtc), 25);

        deal(address(weth), address(uniswapRouter), 100e18);
        deal(address(wbtc), address(uniswapRouter), 10e8);
    }

    function test_MintFlow_TransferToVault() public {
        _setupForSwapTest();

        uint256 vaultWethBefore = weth.balanceOf(address(vault));
        uint256 vaultUsdcBefore = usdc.balanceOf(address(vault));
        uint256 vaultWbtcBefore = wbtc.balanceOf(address(vault));

        uint256 sharesToMint = 150e18;
        uint256 maxUsdcIn = 8000e6;

        deal(address(usdc), alice, maxUsdcIn);

        bytes[] memory swapPaths = new bytes[](3);
        swapPaths[0] = abi.encodePacked(address(weth), uint24(3000), address(usdc));
        swapPaths[1] = "";
        swapPaths[2] = abi.encodePacked(address(wbtc), uint24(3000), address(usdc));

        uint256[] memory maxUsdcPerSwap = new uint256[](3);
        maxUsdcPerSwap[0] = 3000e6;
        maxUsdcPerSwap[1] = 3000e6;
        maxUsdcPerSwap[2] = 2000e6;

        vm.startPrank(alice);
        usdc.approve(address(router), maxUsdcIn);

        router.mintExactShares(sharesToMint, maxUsdcIn, swapPaths, maxUsdcPerSwap, block.timestamp + 1 hours);
        vm.stopPrank();

        uint256 vaultWethAfter = weth.balanceOf(address(vault));
        uint256 wethTransferred = vaultWethAfter - vaultWethBefore;

        assertGt(wethTransferred, 0, "WETH should be transferred to Vault");

        uint256 vaultUsdcAfter = usdc.balanceOf(address(vault));
        uint256 usdcTransferred = vaultUsdcAfter - vaultUsdcBefore;

        assertGt(usdcTransferred, 0, "USDC should be transferred to Vault");

        uint256 vaultWbtcAfter = wbtc.balanceOf(address(vault));
        uint256 wbtcTransferred = vaultWbtcAfter - vaultWbtcBefore;

        assertGt(wbtcTransferred, 0, "WBTC should be transferred to Vault");

        assertEq(weth.balanceOf(address(router)), 0, "Router should have no WETH after transfer");

        assertEq(usdc.balanceOf(address(router)), 0, "Router should have no USDC after transfer");

        assertEq(wbtc.balanceOf(address(router)), 0, "Router should have no WBTC after transfer");

        uint256[] memory reserves = vault.getReserves();

        assertEq(reserves[0], vaultWethAfter, "WETH reserves should match balance");

        assertEq(reserves[1], vaultUsdcAfter, "USDC reserves should match balance");

        assertEq(reserves[2], vaultWbtcAfter, "WBTC reserves should match balance");

        uint256 aliceShares = vault.balanceOf(alice);

        assertGt(aliceShares, 0, "Alice should receive shares from transferred assets");

        uint256 totalSupply = vault.totalSupply();

        assertGt(totalSupply, 0, "Total supply should increase after transfer and mint");
    }

    function test_MintFlow_VaultMinting() public {
        _testFirstMint();

        _testProportionalMint();

        _testLargerProportionalMint();
    }

    function _testFirstMint() internal {
        deal(address(weth), bob, 1e18);
        deal(address(usdc), bob, 2000e6);
        deal(address(wbtc), bob, 0.05e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);

        uint256 shares = vault.mint(bob);
        vm.stopPrank();

        assertGt(shares, 0, "Bob should receive shares");
        assertEq(vault.balanceOf(bob), shares, "Bob's balance should match");
        assertEq(vault.totalSupply(), shares, "Total supply should equal Bob's shares");
    }

    function _testProportionalMint() internal {
        uint256 bobShares = vault.balanceOf(bob);

        deal(address(weth), alice, 0.5e18);
        deal(address(usdc), alice, 1000e6);
        deal(address(wbtc), alice, 0.025e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 0.5e18);
        usdc.transfer(address(vault), 1000e6);
        wbtc.transfer(address(vault), 0.025e8);

        uint256 aliceShares = vault.mint(alice);
        vm.stopPrank();

        assertGt(aliceShares, 0, "Alice should receive shares");
        assertApproxEq(aliceShares, bobShares / 2, 1e15);

        assertEq(vault.totalSupply(), bobShares + aliceShares, "Total supply incorrect");
    }

    function _testLargerProportionalMint() internal {
        address charlie = createUser("charlie");
        uint256 bobShares = vault.balanceOf(bob);

        deal(address(weth), charlie, 2e18);
        deal(address(usdc), charlie, 4000e6);
        deal(address(wbtc), charlie, 0.1e8);

        vm.startPrank(charlie);
        weth.transfer(address(vault), 2e18);
        usdc.transfer(address(vault), 4000e6);
        wbtc.transfer(address(vault), 0.1e8);

        uint256 charlieShares = vault.mint(charlie);
        vm.stopPrank();

        assertGt(charlieShares, 0, "Charlie should receive shares");
        assertApproxEq(charlieShares, bobShares * 2, 1e15);
    }

    function test_MintFlow_USDCRefund() public {
        _setupForSwapTest();

        _testLargeRefundScenario();

        _verifyRouterCleanState();
    }

    function _testLargeRefundScenario() internal {
        uint256 sharesToMint = 100e18;
        uint256 maxUsdcIn = 10000e6;

        bytes[] memory swapPaths = _prepareSwapPathsForQuoting();
        uint256[] memory maxUsdcPerSwap = new uint256[](3);
        maxUsdcPerSwap[0] = 4000e6;
        maxUsdcPerSwap[1] = 4000e6;
        maxUsdcPerSwap[2] = 2000e6;

        deal(address(usdc), alice, maxUsdcIn);
        uint256 aliceUsdcBefore = usdc.balanceOf(alice);

        vm.startPrank(alice);
        usdc.approve(address(router), maxUsdcIn);

        (uint256 usdcSpent, uint256 usdcRefund) =
            router.mintExactShares(sharesToMint, maxUsdcIn, swapPaths, maxUsdcPerSwap, block.timestamp + 1 hours);
        vm.stopPrank();

        assertEq(usdcSpent + usdcRefund, maxUsdcIn, "Spent + Refund = maxUsdcIn");
        assertGt(usdcRefund, 0, "Should have refund");
        assertLt(usdcSpent, maxUsdcIn, "Should spend less than max");

        assertEq(usdc.balanceOf(alice), aliceUsdcBefore - usdcSpent, "Alice balance incorrect");
        assertEq(usdc.balanceOf(alice), usdcRefund, "Alice balance should equal refund");

        assertEq(usdc.balanceOf(address(router)), 0, "Router should have no USDC");

        uint256 aliceShares = vault.balanceOf(alice);
        assertGt(aliceShares, 0, "Alice should receive shares");
        assertApproxEq(aliceShares, sharesToMint, sharesToMint / 100);
    }

    function _verifyRouterCleanState() internal view {
        assertEq(usdc.balanceOf(address(router)), 0, "Router should have no USDC");
        assertEq(weth.balanceOf(address(router)), 0, "Router should have no WETH");
        assertEq(wbtc.balanceOf(address(router)), 0, "Router should have no WBTC");
    }

    function test_MintFlow_FinalSharesCorrect() public {
        _setupForSwapTest();

        uint256 aliceShares = _testMintSharesAccuracy(alice, 100e18, 8000e6);
        uint256 bobShares = _testMintSharesAccuracy(bob, 250e18, 20000e6);
        uint256 charlieShares = _testMintSharesAccuracy(createUser("charlie"), 10e18, 1000e6);

        _verifySharesProportions(aliceShares, bobShares, charlieShares);
    }

    function _testMintSharesAccuracy(address user, uint256 targetShares, uint256 maxUsdcIn) internal returns (uint256) {
        bytes[] memory swapPaths = _prepareSwapPathsForQuoting();

        uint256[] memory maxUsdcPerSwap = new uint256[](3);
        maxUsdcPerSwap[0] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[1] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[2] = (maxUsdcIn * 20) / 100;

        deal(address(usdc), user, maxUsdcIn);

        uint256 sharesBefore = vault.balanceOf(user);

        vm.startPrank(user);
        usdc.approve(address(router), maxUsdcIn);
        router.mintExactShares(targetShares, maxUsdcIn, swapPaths, maxUsdcPerSwap, block.timestamp + 1 hours);
        vm.stopPrank();

        uint256 sharesAfter = vault.balanceOf(user);
        uint256 actualShares = sharesAfter - sharesBefore;

        assertGt(actualShares, 0, "Should receive shares");
        assertLe(actualShares, targetShares, "Shares <= target");

        uint256 minExpected = (targetShares * 9950) / 10000;
        assertGe(actualShares, minExpected, "Shares within tolerance");
        assertApproxEq(actualShares, targetShares, targetShares / 100);

        return actualShares;
    }

    function _verifySharesProportions(uint256 aliceShares, uint256 bobShares, uint256 charlieShares) internal {
        uint256 totalSupply = vault.totalSupply();
        assertGe(totalSupply, aliceShares + bobShares + charlieShares, "Total supply incorrect");

        assertApproxEq(bobShares, (aliceShares * 25) / 10, aliceShares / 2);
    }

    function test_MintFlow_AllUSDC_NoSwapNeeded() public {
        (OnChainETFVault usdcVault, OnChainETFRouter usdcRouter) = _deployUsdcOnlyVault();

        uint256 bobShares = _setupUsdcOnlyVault(usdcVault);

        _testUsdcOnlyMint(usdcVault, usdcRouter, bobShares);
    }

    function _deployUsdcOnlyVault() internal returns (OnChainETFVault, OnChainETFRouter) {
        OnChainETFVault usdcVault =
            new OnChainETFVault(address(weth), address(usdc), address(uniswapRouter), address(oracle));

        address[] memory assets = new address[](1);
        assets[0] = address(usdc);

        uint256[] memory initialAmounts = new uint256[](1);
        initialAmounts[0] = 10e6;

        uint256[] memory weights = new uint256[](1);
        weights[0] = 10000;

        usdcVault.initialize(assets, initialAmounts, weights, feeCollector);

        OnChainETFRouter usdcRouter = new OnChainETFRouter(
            address(usdcVault), address(weth), address(usdc), address(uniswapRouter), address(quoter)
        );

        return (usdcVault, usdcRouter);
    }

    function _setupUsdcOnlyVault(OnChainETFVault usdcVault) internal returns (uint256) {
        deal(address(usdc), bob, 1000e6);

        vm.startPrank(bob);
        usdc.transfer(address(usdcVault), 1000e6);
        uint256 bobShares = usdcVault.mint(bob);
        vm.stopPrank();

        assertGt(bobShares, 0, "Bob should receive shares");
        return bobShares;
    }

    function _testUsdcOnlyMint(OnChainETFVault usdcVault, OnChainETFRouter usdcRouter, uint256 bobShares) internal {
        uint256 targetShares = 50e18;
        uint256 maxUsdcIn = 1000e6;

        bytes[] memory swapPaths = new bytes[](1);
        swapPaths[0] = "";

        uint256[] memory maxUsdcPerSwap = new uint256[](1);
        maxUsdcPerSwap[0] = maxUsdcIn;

        deal(address(usdc), alice, maxUsdcIn);

        uint256 uniswapUsdcBefore = usdc.balanceOf(address(uniswapRouter));

        vm.startPrank(alice);
        usdc.approve(address(usdcRouter), maxUsdcIn);

        (uint256 usdcSpent, uint256 usdcRefund) =
            usdcRouter.mintExactShares(targetShares, maxUsdcIn, swapPaths, maxUsdcPerSwap, block.timestamp + 1 hours);
        vm.stopPrank();

        assertEq(usdc.balanceOf(address(uniswapRouter)), uniswapUsdcBefore, "No swap should occur");

        uint256 aliceShares = usdcVault.balanceOf(alice);
        assertGt(aliceShares, 0, "Alice should receive shares");
        assertLe(aliceShares, targetShares, "Shares <= target");

        assertGt(usdcSpent, 0, "Should spend USDC");
        assertEq(usdcSpent + usdcRefund, maxUsdcIn, "Spent + Refund = max");

        assertEq(usdcVault.totalSupply(), bobShares + aliceShares, "Total supply correct");
    }

    function test_MintFlow_AllNeedSwap() public {
        (OnChainETFVault noUsdcVault, OnChainETFRouter noUsdcRouter) = _deployNoUsdcVault();

        uint256 bobShares = _setupNoUsdcVault(noUsdcVault);

        _testAllSwapMint(noUsdcVault, noUsdcRouter, bobShares);
    }

    function _deployNoUsdcVault() internal returns (OnChainETFVault, OnChainETFRouter) {
        OnChainETFVault noUsdcVault =
            new OnChainETFVault(address(weth), address(usdc), address(uniswapRouter), address(oracle));

        address[] memory assets = new address[](2);
        assets[0] = address(weth);
        assets[1] = address(wbtc);

        uint256[] memory initialAmounts = new uint256[](2);
        initialAmounts[0] = 0.01e18;
        initialAmounts[1] = 0.0001e8;

        uint256[] memory weights = new uint256[](2);
        weights[0] = 6000;
        weights[1] = 4000;

        noUsdcVault.initialize(assets, initialAmounts, weights, feeCollector);

        OnChainETFRouter noUsdcRouter = new OnChainETFRouter(
            address(noUsdcVault), address(weth), address(usdc), address(uniswapRouter), address(quoter)
        );

        return (noUsdcVault, noUsdcRouter);
    }

    function _setupNoUsdcVault(OnChainETFVault noUsdcVault) internal returns (uint256) {
        deal(address(weth), bob, 1e18);
        deal(address(wbtc), bob, 0.01e8);

        vm.startPrank(bob);
        weth.transfer(address(noUsdcVault), 1e18);
        wbtc.transfer(address(noUsdcVault), 0.01e8);
        uint256 bobShares = noUsdcVault.mint(bob);
        vm.stopPrank();

        assertGt(bobShares, 0, "Bob should receive shares");
        return bobShares;
    }

    function _testAllSwapMint(OnChainETFVault noUsdcVault, OnChainETFRouter noUsdcRouter, uint256 bobShares) internal {
        _setupSwapEnvironment();

        uint256 usdcSpent = _executeAllSwapMint(noUsdcVault, noUsdcRouter);

        _verifyAllSwapResults(noUsdcVault, noUsdcRouter, bobShares, usdcSpent);
    }

    function _setupSwapEnvironment() internal {
        uniswapRouter.setPriceRatio(address(usdc), address(weth), 5);
        uniswapRouter.setPriceRatio(address(usdc), address(wbtc), 25);
        quoter.setPriceRatio(address(usdc), address(weth), 5);
        quoter.setPriceRatio(address(usdc), address(wbtc), 25);

        deal(address(weth), address(uniswapRouter), 100e18);
        deal(address(wbtc), address(uniswapRouter), 10e8);
    }

    function _executeAllSwapMint(OnChainETFVault, OnChainETFRouter noUsdcRouter) internal returns (uint256) {
        uint256 targetShares = 50e18;
        uint256 maxUsdcIn = 5000e6;

        bytes[] memory swapPaths = new bytes[](2);
        swapPaths[0] = abi.encodePacked(address(weth), uint24(3000), address(usdc));
        swapPaths[1] = abi.encodePacked(address(wbtc), uint24(3000), address(usdc));

        uint256[] memory maxUsdcPerSwap = new uint256[](2);
        maxUsdcPerSwap[0] = (maxUsdcIn * 60) / 100;
        maxUsdcPerSwap[1] = (maxUsdcIn * 40) / 100;

        deal(address(usdc), alice, maxUsdcIn);

        vm.startPrank(alice);
        usdc.approve(address(noUsdcRouter), maxUsdcIn);

        (uint256 usdcSpent, uint256 usdcRefund) =
            noUsdcRouter.mintExactShares(targetShares, maxUsdcIn, swapPaths, maxUsdcPerSwap, block.timestamp + 1 hours);
        vm.stopPrank();

        assertEq(usdcSpent + usdcRefund, maxUsdcIn, "Spent + Refund = max");

        return usdcSpent;
    }

    function _verifyAllSwapResults(
        OnChainETFVault noUsdcVault,
        OnChainETFRouter noUsdcRouter,
        uint256 bobShares,
        uint256 usdcSpent
    ) internal view {
        uint256 aliceShares = noUsdcVault.balanceOf(alice);

        assertGt(weth.balanceOf(address(noUsdcVault)), 1e18, "Vault has WETH");
        assertGt(wbtc.balanceOf(address(noUsdcVault)), 0.01e8, "Vault has WBTC");
        assertEq(usdc.balanceOf(address(noUsdcVault)), 0, "Vault has no USDC");

        assertGt(aliceShares, 0, "Alice has shares");

        assertGt(usdcSpent, 0, "Spent USDC");

        assertEq(usdc.balanceOf(address(noUsdcRouter)), 0, "Router clean");

        assertEq(noUsdcVault.totalSupply(), bobShares + aliceShares, "Total supply");
    }

    function test_MintFlow_PartialSwapNeeded() public {
        _setupForSwapTest();

        uint256 targetShares = 100e18;
        uint256 maxUsdcIn = 8000e6;

        bytes[] memory swapPaths = new bytes[](3);
        swapPaths[0] = abi.encodePacked(address(weth), uint24(3000), address(usdc));
        swapPaths[1] = "";
        swapPaths[2] = abi.encodePacked(address(wbtc), uint24(3000), address(usdc));

        uint256[] memory maxUsdcPerSwap = new uint256[](3);
        maxUsdcPerSwap[0] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[1] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[2] = (maxUsdcIn * 20) / 100;

        deal(address(usdc), alice, maxUsdcIn);

        uint256 vaultWethBefore = weth.balanceOf(address(vault));
        uint256 vaultUsdcBefore = usdc.balanceOf(address(vault));
        uint256 vaultWbtcBefore = wbtc.balanceOf(address(vault));
        uint256 uniswapWethBefore = weth.balanceOf(address(uniswapRouter));
        uint256 uniswapWbtcBefore = wbtc.balanceOf(address(uniswapRouter));
        uint256 uniswapUsdcBefore = usdc.balanceOf(address(uniswapRouter));

        vm.startPrank(alice);
        usdc.approve(address(router), maxUsdcIn);

        (uint256 usdcSpent, uint256 usdcRefund) =
            router.mintExactShares(targetShares, maxUsdcIn, swapPaths, maxUsdcPerSwap, block.timestamp + 1 hours);
        vm.stopPrank();

        assertLt(weth.balanceOf(address(uniswapRouter)), uniswapWethBefore, "WETH should be swapped");

        assertLt(wbtc.balanceOf(address(uniswapRouter)), uniswapWbtcBefore, "WBTC should be swapped");

        assertGt(
            usdc.balanceOf(address(uniswapRouter)), uniswapUsdcBefore, "UniswapRouter should receive USDC from swaps"
        );

        assertGt(weth.balanceOf(address(vault)), vaultWethBefore, "Vault should receive WETH from swap");

        assertGt(usdc.balanceOf(address(vault)), vaultUsdcBefore, "Vault should receive USDC directly");

        assertGt(wbtc.balanceOf(address(vault)), vaultWbtcBefore, "Vault should receive WBTC from swap");

        uint256 aliceShares = vault.balanceOf(alice);
        assertGt(aliceShares, 0, "Alice should receive shares");
        assertLe(aliceShares, targetShares, "Shares <= target");

        uint256 minExpected = (targetShares * 9950) / 10000;
        assertGe(aliceShares, minExpected, "Shares within tolerance");

        assertGt(usdcSpent, 0, "Should spend USDC");
        assertLe(usdcSpent, maxUsdcIn, "Should not exceed max");
        assertEq(usdcSpent + usdcRefund, maxUsdcIn, "Spent + Refund = max");

        assertEq(usdc.balanceOf(address(router)), 0, "Router has no USDC");
        assertEq(weth.balanceOf(address(router)), 0, "Router has no WETH");
        assertEq(wbtc.balanceOf(address(router)), 0, "Router has no WBTC");

        uint256 wethIncrease = weth.balanceOf(address(vault)) - vaultWethBefore;
        uint256 usdcIncrease = usdc.balanceOf(address(vault)) - vaultUsdcBefore;
        uint256 wbtcIncrease = wbtc.balanceOf(address(vault)) - vaultWbtcBefore;

        assertGt(wethIncrease, 0, "WETH increase > 0");
        assertGt(usdcIncrease, 0, "USDC increase > 0");
        assertGt(wbtcIncrease, 0, "WBTC increase > 0");

        uint256 uniswapUsdcIncrease = usdc.balanceOf(address(uniswapRouter)) - uniswapUsdcBefore;

        assertLt(uniswapUsdcIncrease, usdcSpent, "UniswapRouter USDC < total spent (partial swap)");
    }

    function test_MintFlow_LargeAmount() public {
        _setupForSwapTest();

        uint256 targetShares = 10000e18;
        uint256 maxUsdcIn = 1000000e6;

        bytes[] memory swapPaths = _prepareSwapPathsForQuoting();

        uint256[] memory maxUsdcPerSwap = new uint256[](3);
        maxUsdcPerSwap[0] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[1] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[2] = (maxUsdcIn * 20) / 100;

        deal(address(usdc), alice, maxUsdcIn);

        uint256 aliceUsdcBefore = usdc.balanceOf(alice);
        uint256 vaultTotalSupplyBefore = vault.totalSupply();

        vm.startPrank(alice);
        usdc.approve(address(router), maxUsdcIn);

        (uint256 usdcSpent, uint256 usdcRefund) =
            router.mintExactShares(targetShares, maxUsdcIn, swapPaths, maxUsdcPerSwap, block.timestamp + 1 hours);
        vm.stopPrank();

        uint256 aliceShares = vault.balanceOf(alice);

        assertGt(aliceShares, 0, "Alice should receive shares");
        assertLe(aliceShares, targetShares, "Shares <= target");

        uint256 minExpectedShares = (targetShares * 9950) / 10000;
        assertGe(aliceShares, minExpectedShares, "Shares within tolerance");

        assertGt(usdcSpent, 0, "Should spend USDC");
        assertLe(usdcSpent, maxUsdcIn, "Should not exceed maxUsdcIn");

        assertEq(aliceUsdcBefore - usdc.balanceOf(alice), maxUsdcIn - usdcRefund, "USDC balance should match");

        assertGt(usdcSpent, 30000e6, "Large amount should spend > 30k USDC");
        assertLt(usdcSpent, 200000e6, "Large amount should spend < 200k USDC");

        uint256 totalSupplyAfter = vault.totalSupply();
        assertEq(totalSupplyAfter, vaultTotalSupplyBefore + aliceShares, "Total supply should increase correctly");

        assertGt(totalSupplyAfter, 0, "Total supply should be positive");
        assertLt(totalSupplyAfter, type(uint256).max / 2, "Total supply should be reasonable");

        uint256[] memory reserves = vault.getReserves();

        assertGt(reserves[0], 1e18, "WETH reserves should increase");
        assertGt(reserves[1], 2000e6, "USDC reserves should increase");
        assertGt(reserves[2], 0.05e8, "WBTC reserves should increase");

        assertEq(usdc.balanceOf(address(router)), 0, "Router has no USDC");
        assertEq(weth.balanceOf(address(router)), 0, "Router has no WETH");
        assertEq(wbtc.balanceOf(address(router)), 0, "Router has no WBTC");

        assertTrue(aliceShares > 0, "Large transaction should succeed");

        if (usdcRefund > 0) {
            assertEq(usdcSpent + usdcRefund, maxUsdcIn, "Spent + Refund should equal maxUsdcIn");

            assertLe(usdcRefund, maxUsdcIn, "Refund should not exceed maxUsdcIn");
        }

        assertGt(aliceShares, (targetShares * 95) / 100, "Large amount should still get close to target shares");
    }

    function test_MintFlow_SmallAmount() public {
        _setupForSwapTest();

        uint256 targetShares = 1e18;
        uint256 maxUsdcIn = 100e6;

        bytes[] memory swapPaths = _prepareSwapPathsForQuoting();

        uint256[] memory maxUsdcPerSwap = new uint256[](3);
        maxUsdcPerSwap[0] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[1] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[2] = (maxUsdcIn * 20) / 100;

        deal(address(usdc), alice, maxUsdcIn);

        uint256 aliceUsdcBefore = usdc.balanceOf(alice);
        uint256 vaultTotalSupplyBefore = vault.totalSupply();

        vm.startPrank(alice);
        usdc.approve(address(router), maxUsdcIn);

        (uint256 usdcSpent, uint256 usdcRefund) =
            router.mintExactShares(targetShares, maxUsdcIn, swapPaths, maxUsdcPerSwap, block.timestamp + 1 hours);
        vm.stopPrank();

        uint256 aliceShares = vault.balanceOf(alice);

        assertGt(aliceShares, 0, "Alice should receive shares");
        assertLe(aliceShares, targetShares, "Shares <= target");

        uint256 minExpectedShares = (targetShares * 9900) / 10000;
        assertGe(aliceShares, minExpectedShares, "Shares within tolerance");

        assertGt(usdcSpent, 0, "Should spend USDC");
        assertLe(usdcSpent, maxUsdcIn, "Should not exceed maxUsdcIn");

        assertEq(aliceUsdcBefore - usdc.balanceOf(alice), maxUsdcIn - usdcRefund, "USDC balance should match");

        assertLt(usdcSpent, 100e6, "Small amount should spend < 100 USDC");

        uint256 totalSupplyAfter = vault.totalSupply();
        assertEq(totalSupplyAfter, vaultTotalSupplyBefore + aliceShares, "Total supply should increase correctly");

        assertTrue(aliceShares > 0, "Small transaction should succeed");

        assertApproxEq(aliceShares, targetShares, targetShares / 10);

        assertEq(usdc.balanceOf(address(router)), 0, "Router has no USDC");
        assertEq(weth.balanceOf(address(router)), 0, "Router has no WETH");
        assertEq(wbtc.balanceOf(address(router)), 0, "Router has no WBTC");

        if (usdcRefund > 0) {
            assertEq(usdcSpent + usdcRefund, maxUsdcIn, "Spent + Refund should equal maxUsdcIn");

            assertLe(usdcRefund, maxUsdcIn, "Refund should not exceed maxUsdcIn");
        }

        uint256[] memory reserves = vault.getReserves();
        assertGt(reserves[0], 0, "WETH reserves should exist");
        assertGt(reserves[1], 0, "USDC reserves should exist");
        assertGt(reserves[2], 0, "WBTC reserves should exist");

        assertTrue(aliceShares >= targetShares / 2, "Should get at least half");
    }

    function test_MintFlow_PriceFluctuation() public {
        _setupForSwapTest();

        (uint256 usdcSpent1, uint256 aliceShares) = _testNormalPriceMint();
        (uint256 usdcSpent2, uint256 bobShares) = _testPriceChangeMint();

        _testSlippageProtection();

        _verifyPriceFluctuationResults(usdcSpent1, usdcSpent2, aliceShares, bobShares);
    }

    function _testNormalPriceMint() internal returns (uint256, uint256) {
        uint256 targetShares = 100e18;
        uint256 maxUsdcIn = 10000e6;

        bytes[] memory swapPaths = _prepareSwapPathsForQuoting();
        uint256[] memory maxUsdcPerSwap = new uint256[](3);
        maxUsdcPerSwap[0] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[1] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[2] = (maxUsdcIn * 20) / 100;

        deal(address(usdc), alice, maxUsdcIn);

        vm.startPrank(alice);
        usdc.approve(address(router), maxUsdcIn);
        (uint256 usdcSpent,) =
            router.mintExactShares(targetShares, maxUsdcIn, swapPaths, maxUsdcPerSwap, block.timestamp + 1 hours);
        vm.stopPrank();

        uint256 shares = vault.balanceOf(alice);
        assertGt(shares, 0, "Should succeed with normal price");
        assertGt(usdcSpent, 0, "Should spend USDC");

        return (usdcSpent, shares);
    }

    function _testPriceChangeMint() internal returns (uint256, uint256) {
        uint256 targetShares = 100e18;
        uint256 maxUsdcIn = 10000e6;

        bytes[] memory swapPaths = _prepareSwapPathsForQuoting();
        uint256[] memory maxUsdcPerSwap = new uint256[](3);
        maxUsdcPerSwap[0] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[1] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[2] = (maxUsdcIn * 20) / 100;

        deal(address(usdc), bob, maxUsdcIn);

        uint256 bobSharesBefore = vault.balanceOf(bob);

        vm.startPrank(bob);
        usdc.approve(address(router), maxUsdcIn);
        (uint256 usdcSpent,) =
            router.mintExactShares(targetShares, maxUsdcIn, swapPaths, maxUsdcPerSwap, block.timestamp + 1 hours);
        vm.stopPrank();

        uint256 bobSharesAfter = vault.balanceOf(bob);
        uint256 newShares = bobSharesAfter - bobSharesBefore;
        assertGt(newShares, 0, "Should succeed after price change");

        return (usdcSpent, newShares);
    }

    function _testSlippageProtection() internal {
        uint256 targetShares = 100e18;
        bytes[] memory swapPaths = _prepareSwapPathsForQuoting();

        address charlie = createUser("charlie");
        deal(address(usdc), charlie, 1000e6);

        uint256[] memory tightMaxUsdcPerSwap = new uint256[](3);
        tightMaxUsdcPerSwap[0] = 100e6;
        tightMaxUsdcPerSwap[1] = 100e6;
        tightMaxUsdcPerSwap[2] = 100e6;

        vm.startPrank(charlie);
        usdc.approve(address(router), 1000e6);
        vm.expectRevert();
        router.mintExactShares(targetShares, 300e6, swapPaths, tightMaxUsdcPerSwap, block.timestamp + 1 hours);
        vm.stopPrank();

        address david = createUser("david");
        deal(address(usdc), david, 50e6);

        uint256[] memory normalMaxUsdcPerSwap = new uint256[](3);
        normalMaxUsdcPerSwap[0] = 20e6;
        normalMaxUsdcPerSwap[1] = 20e6;
        normalMaxUsdcPerSwap[2] = 10e6;

        vm.startPrank(david);
        usdc.approve(address(router), 50e6);
        vm.expectRevert();
        router.mintExactShares(targetShares, 50e6, swapPaths, normalMaxUsdcPerSwap, block.timestamp + 1 hours);
        vm.stopPrank();
    }

    function _verifyPriceFluctuationResults(
        uint256 usdcSpent1,
        uint256 usdcSpent2,
        uint256 aliceShares,
        uint256 bobShares
    ) internal {
        assertApproxEq(usdcSpent1, usdcSpent2, usdcSpent1 / 10);

        uint256 targetShares = 100e18;
        assertApproxEq(aliceShares, targetShares, targetShares / 100);
        assertApproxEq(bobShares, targetShares, targetShares / 100);

        assertEq(usdc.balanceOf(address(router)), 0, "Router clean");
    }

    function test_MintFlow_FirstMint() public {
        OnChainETFVault newVault =
            new OnChainETFVault(address(weth), address(usdc), address(uniswapRouter), address(oracle));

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

        newVault.initialize(assets, initialAmounts, weights, feeCollector);

        OnChainETFRouter newRouter = new OnChainETFRouter(
            address(newVault), address(weth), address(usdc), address(uniswapRouter), address(quoter)
        );

        assertEq(newVault.totalSupply(), 0, "Total supply should be 0 initially");
        assertEq(newVault.balanceOf(alice), 0, "Alice should have 0 shares initially");

        uniswapRouter.setPriceRatio(address(usdc), address(weth), 5);
        uniswapRouter.setPriceRatio(address(usdc), address(wbtc), 25);
        quoter.setPriceRatio(address(usdc), address(weth), 5);
        quoter.setPriceRatio(address(usdc), address(wbtc), 25);

        deal(address(weth), address(uniswapRouter), 100e18);
        deal(address(wbtc), address(uniswapRouter), 10e8);

        uint256 targetShares = 100e18;
        uint256 maxUsdcIn = 5000e6;

        bytes[] memory swapPaths = new bytes[](3);
        swapPaths[0] = abi.encodePacked(address(weth), uint24(3000), address(usdc));
        swapPaths[1] = "";
        swapPaths[2] = abi.encodePacked(address(wbtc), uint24(3000), address(usdc));

        uint256[] memory maxUsdcPerSwap = new uint256[](3);
        maxUsdcPerSwap[0] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[1] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[2] = (maxUsdcIn * 20) / 100;

        deal(address(usdc), alice, maxUsdcIn);

        vm.startPrank(alice);
        usdc.approve(address(newRouter), maxUsdcIn);

        (uint256 usdcSpent, uint256 usdcRefund) =
            newRouter.mintExactShares(targetShares, maxUsdcIn, swapPaths, maxUsdcPerSwap, block.timestamp + 1 hours);
        vm.stopPrank();

        uint256 aliceShares = newVault.balanceOf(alice);

        assertGt(aliceShares, 0, "Alice should receive shares");
        assertLe(aliceShares, targetShares, "Shares <= target");

        assertEq(newVault.totalSupply(), aliceShares, "Total supply should equal Alice's shares");

        assertGt(usdcSpent, 0, "Should spend USDC");
        assertEq(usdcSpent + usdcRefund, maxUsdcIn, "Spent + Refund = max");

        uint256[] memory reserves = newVault.getReserves();

        assertGt(reserves[0], 0, "WETH reserves should be established");
        assertGt(reserves[1], 0, "USDC reserves should be established");
        assertGt(reserves[2], 0, "WBTC reserves should be established");

        uint256 minExpected = (targetShares * 9950) / 10000;
        assertGe(aliceShares, minExpected, "Shares within tolerance");

        assertEq(usdc.balanceOf(address(newRouter)), 0, "Router should have no USDC");
        assertEq(weth.balanceOf(address(newRouter)), 0, "Router should have no WETH");
        assertEq(wbtc.balanceOf(address(newRouter)), 0, "Router should have no WBTC");

        deal(address(usdc), bob, maxUsdcIn);

        vm.startPrank(bob);
        usdc.approve(address(newRouter), maxUsdcIn);

        newRouter.mintExactShares(targetShares, maxUsdcIn, swapPaths, maxUsdcPerSwap, block.timestamp + 1 hours);
        vm.stopPrank();

        uint256 bobShares = newVault.balanceOf(bob);

        assertGt(bobShares, 0, "Bob should receive shares after first mint");

        assertEq(newVault.totalSupply(), aliceShares + bobShares, "Total supply should be sum of both");

        assertApproxEq(bobShares, aliceShares, aliceShares / 10);
    }

    function test_MintFlow_SubsequentMint() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);

        uint256 aliceFirstShares = vault.mint(alice);
        vm.stopPrank();

        assertGt(aliceFirstShares, 0, "Alice should receive shares from first mint");

        uint256 totalSupplyAfterFirst = vault.totalSupply();

        {
            uint256[] memory reserves = vault.getReserves();
            assertGt(reserves[0], 0, "WETH reserve should be established");
            assertGt(reserves[1], 0, "USDC reserve should be established");
            assertGt(reserves[2], 0, "WBTC reserve should be established");
        }

        uniswapRouter.setPriceRatio(address(usdc), address(weth), 5);

        uniswapRouter.setPriceRatio(address(usdc), address(wbtc), 25);

        quoter.setPriceRatio(address(usdc), address(weth), 5);
        quoter.setPriceRatio(address(usdc), address(wbtc), 25);

        deal(address(weth), address(uniswapRouter), 100e18);
        deal(address(wbtc), address(uniswapRouter), 10e8);

        uint256 bobTargetShares = 100e18;

        uint256 maxUsdcIn = 10000e6;

        bytes[] memory swapPaths = new bytes[](3);

        swapPaths[0] = abi.encodePacked(address(weth), uint24(3000), address(usdc));

        swapPaths[1] = "";

        swapPaths[2] = abi.encodePacked(address(wbtc), uint24(3000), address(usdc));

        uint256[] memory maxUsdcPerSwap = new uint256[](3);

        maxUsdcPerSwap[0] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[1] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[2] = (maxUsdcIn * 20) / 100;

        deal(address(usdc), bob, maxUsdcIn);

        uint256 bobShares;
        {
            uint256 bobUsdcBefore = usdc.balanceOf(bob);

            vm.startPrank(bob);

            usdc.approve(address(router), maxUsdcIn);

            (uint256 usdcSpent, uint256 usdcRefund) =
                router.mintExactShares(bobTargetShares, maxUsdcIn, swapPaths, maxUsdcPerSwap, block.timestamp + 1 hours);

            vm.stopPrank();

            bobShares = vault.balanceOf(bob);

            assertGt(bobShares, 0, "Bob should receive shares");

            assertGe(bobShares, (bobTargetShares * 9900) / 10000, "Bob shares should be close to target");
            assertLe(bobShares, bobTargetShares, "Bob shares should not exceed target");

            assertGt(usdcSpent, 0, "Should spend some USDC");
            assertLe(usdcSpent, maxUsdcIn, "Should not exceed max USDC");

            assertEq(bobUsdcBefore - usdc.balanceOf(bob), usdcSpent, "Actual USDC spent should match");

            assertEq(usdcSpent + usdcRefund, maxUsdcIn, "Spent + Refund should equal maxUsdcIn");
        }

        assertEq(vault.totalSupply(), totalSupplyAfterFirst + bobShares, "Total supply should increase by Bob's shares");

        {
            uint256[] memory reservesAfterBob = vault.getReserves();

            assertGt(reservesAfterBob[0], 0, "WETH reserves should increase");
            assertGt(reservesAfterBob[1], 0, "USDC reserves should increase");
            assertGt(reservesAfterBob[2], 0, "WBTC reserves should increase");
        }

        assertEq(usdc.balanceOf(address(router)), 0, "Router should have no USDC residue");
        assertEq(weth.balanceOf(address(router)), 0, "Router should have no WETH residue");
        assertEq(wbtc.balanceOf(address(router)), 0, "Router should have no WBTC residue");

        assertEq(vault.balanceOf(alice), aliceFirstShares, "Alice's shares should remain unchanged");
    }

    function test_MintFlow_MultipleAssets() public {
        deal(address(weth), bob, 10e18);
        deal(address(usdc), bob, 10000e6);
        deal(address(wbtc), bob, 1e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);

        uint256 bobShares = vault.mint(bob);
        vm.stopPrank();

        assertGt(bobShares, 0, "Bob should receive shares from first mint");

        uniswapRouter.setPriceRatio(address(usdc), address(weth), 5);

        uniswapRouter.setPriceRatio(address(usdc), address(wbtc), 25);

        quoter.setPriceRatio(address(usdc), address(weth), 5);
        quoter.setPriceRatio(address(usdc), address(wbtc), 25);

        deal(address(weth), address(uniswapRouter), 100e18);
        deal(address(wbtc), address(uniswapRouter), 10e8);

        uint256 targetShares = 200e18;

        uint256 maxUsdcIn = 15000e6;

        bytes[] memory swapPaths = new bytes[](3);

        swapPaths[0] = abi.encodePacked(address(weth), uint24(3000), address(usdc));

        swapPaths[1] = "";

        swapPaths[2] = abi.encodePacked(address(wbtc), uint24(3000), address(usdc));

        uint256[] memory maxUsdcPerSwap = new uint256[](3);

        maxUsdcPerSwap[0] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[1] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[2] = (maxUsdcIn * 20) / 100;

        deal(address(usdc), alice, maxUsdcIn);

        uint256[] memory reservesBefore = vault.getReserves();

        vm.startPrank(alice);

        usdc.approve(address(router), maxUsdcIn);

        (uint256 usdcSpent, uint256 usdcRefund) =
            router.mintExactShares(targetShares, maxUsdcIn, swapPaths, maxUsdcPerSwap, block.timestamp + 1 hours);

        vm.stopPrank();

        uint256 aliceShares = vault.balanceOf(alice);

        assertGt(aliceShares, 0, "Alice should receive shares");

        uint256 minExpectedShares = (targetShares * 9900) / 10000;
        assertGe(aliceShares, minExpectedShares, "Alice shares should be close to target");
        assertLe(aliceShares, targetShares, "Alice shares should not exceed target");

        assertGt(usdcSpent, 0, "Should spend USDC");
        assertLe(usdcSpent, maxUsdcIn, "Should not exceed max USDC");
        assertEq(usdcSpent + usdcRefund, maxUsdcIn, "Spent + Refund should equal maxUsdcIn");

        uint256[] memory reservesAfter = vault.getReserves();

        assertGt(reservesAfter[0], reservesBefore[0], "WETH reserves should increase");
        assertGt(reservesAfter[1], reservesBefore[1], "USDC reserves should increase");
        assertGt(reservesAfter[2], reservesBefore[2], "WBTC reserves should increase");

        assertGt(reservesAfter[0] - reservesBefore[0], 0, "WETH should be purchased");
        assertGt(reservesAfter[1] - reservesBefore[1], 0, "USDC should be added");
        assertGt(reservesAfter[2] - reservesBefore[2], 0, "WBTC should be purchased");

        {

            address[] memory assets = vault.getAssets();
            uint256[] memory weights = vault.getTargetWeights();

            assertEq(assets.length, 3, "Should have 3 assets");
            assertEq(assets[0], address(weth), "Asset 0 should be WETH");
            assertEq(assets[1], address(usdc), "Asset 1 should be USDC");
            assertEq(assets[2], address(wbtc), "Asset 2 should be WBTC");

            assertEq(weights[0], 4000, "WETH weight should be 40%");
            assertEq(weights[1], 4000, "USDC weight should be 40%");
            assertEq(weights[2], 2000, "WBTC weight should be 20%");
        }

        assertEq(vault.totalSupply(), bobShares + aliceShares, "Total supply should match");

        assertEq(usdc.balanceOf(address(router)), 0, "Router should have no USDC");
        assertEq(weth.balanceOf(address(router)), 0, "Router should have no WETH");
        assertEq(wbtc.balanceOf(address(router)), 0, "Router should have no WBTC");

        assertEq(weth.balanceOf(address(vault)), reservesAfter[0], "Vault WETH balance");
        assertEq(usdc.balanceOf(address(vault)), reservesAfter[1], "Vault USDC balance");
        assertEq(wbtc.balanceOf(address(vault)), reservesAfter[2], "Vault WBTC balance");
    }

    function test_MintFlow_DifferentDecimals() public {
        assertEq(weth.decimals(), 18, "WETH should have 18 decimals");

        assertEq(usdc.decimals(), 6, "USDC should have 6 decimals");

        assertEq(wbtc.decimals(), 8, "WBTC should have 8 decimals");

        deal(address(weth), bob, 10e18);
        deal(address(usdc), bob, 10000e6);
        deal(address(wbtc), bob, 1e8);

        vm.startPrank(bob);

        weth.transfer(address(vault), 1e18);

        usdc.transfer(address(vault), 2000e6);

        wbtc.transfer(address(vault), 0.05e8);

        uint256 bobShares = vault.mint(bob);
        vm.stopPrank();

        assertGt(bobShares, 0, "Bob should receive shares");

        uint256[] memory initialReserves = vault.getReserves();

        assertEq(initialReserves[0], 1e18, "WETH reserve should be in 18 decimals");
        assertEq(initialReserves[1], 2000e6, "USDC reserve should be in 6 decimals");
        assertEq(initialReserves[2], 0.05e8, "WBTC reserve should be in 8 decimals");

        uniswapRouter.setPriceRatio(address(usdc), address(weth), 5);
        uniswapRouter.setPriceRatio(address(usdc), address(wbtc), 25);

        quoter.setPriceRatio(address(usdc), address(weth), 5);
        quoter.setPriceRatio(address(usdc), address(wbtc), 25);

        deal(address(weth), address(uniswapRouter), 100e18);
        deal(address(wbtc), address(uniswapRouter), 10e8);

        uint256 targetShares = 100e18;

        uint256 maxUsdcIn = 5000e6;

        bytes[] memory swapPaths = new bytes[](3);
        swapPaths[0] = abi.encodePacked(address(weth), uint24(3000), address(usdc));
        swapPaths[1] = "";
        swapPaths[2] = abi.encodePacked(address(wbtc), uint24(3000), address(usdc));

        uint256[] memory maxUsdcPerSwap = new uint256[](3);
        maxUsdcPerSwap[0] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[1] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[2] = (maxUsdcIn * 20) / 100;

        deal(address(usdc), alice, maxUsdcIn);

        vm.startPrank(alice);
        usdc.approve(address(router), maxUsdcIn);

        (uint256 usdcSpent, uint256 usdcRefund) =
            router.mintExactShares(targetShares, maxUsdcIn, swapPaths, maxUsdcPerSwap, block.timestamp + 1 hours);
        vm.stopPrank();

        uint256 aliceShares = vault.balanceOf(alice);

        assertGt(aliceShares, 0, "Alice should receive shares");
        assertLe(aliceShares, targetShares, "Shares should not exceed target");

        assertGt(usdcSpent, 0, "Should spend USDC");
        assertLe(usdcSpent, maxUsdcIn, "Should not exceed max USDC");
        assertEq(usdcSpent + usdcRefund, maxUsdcIn, "Spent + Refund should equal max");

        uint256[] memory finalReserves = vault.getReserves();

        assertGt(finalReserves[0], initialReserves[0], "WETH reserves should increase");
        assertGt(finalReserves[1], initialReserves[1], "USDC reserves should increase");
        assertGt(finalReserves[2], initialReserves[2], "WBTC reserves should increase");

        assertGt(finalReserves[0] - initialReserves[0], 1e16, "WETH increase should be meaningful");

        assertGt(finalReserves[1] - initialReserves[1], 100e6, "USDC increase should be meaningful");

        assertGt(finalReserves[2] - initialReserves[2], 1e5, "WBTC increase should be meaningful");

        assertEq(
            weth.balanceOf(address(vault)), finalReserves[0], "Vault WETH balance (18 decimals) should match reserves"
        );
        assertEq(
            usdc.balanceOf(address(vault)), finalReserves[1], "Vault USDC balance (6 decimals) should match reserves"
        );
        assertEq(
            wbtc.balanceOf(address(vault)), finalReserves[2], "Vault WBTC balance (8 decimals) should match reserves"
        );

        {
            uint256 totalShares = aliceShares + bobShares;
            uint256 aliceRatio = (aliceShares * 1e18) / totalShares;
            uint256 bobRatio = (bobShares * 1e18) / totalShares;

            assertApproxEq(aliceRatio + bobRatio, 1e18, 1);
        }

        assertEq(vault.totalSupply(), bobShares + aliceShares, "Total supply should match");

        assertEq(weth.balanceOf(address(router)), 0, "Router should have no WETH");
        assertEq(usdc.balanceOf(address(router)), 0, "Router should have no USDC");
        assertEq(wbtc.balanceOf(address(router)), 0, "Router should have no WBTC");
    }

    function test_RevertWhen_MintFlow_InsufficientApproval() public {
        deal(address(weth), bob, 10e18);
        deal(address(usdc), bob, 10000e6);
        deal(address(wbtc), bob, 1e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(bob);
        vm.stopPrank();

        uniswapRouter.setPriceRatio(address(usdc), address(weth), 5);
        uniswapRouter.setPriceRatio(address(usdc), address(wbtc), 25);
        quoter.setPriceRatio(address(usdc), address(weth), 5);
        quoter.setPriceRatio(address(usdc), address(wbtc), 25);

        deal(address(weth), address(uniswapRouter), 100e18);
        deal(address(wbtc), address(uniswapRouter), 10e8);

        uint256 targetShares = 100e18;

        uint256 maxUsdcIn = 5000e6;

        bytes[] memory swapPaths = new bytes[](3);
        swapPaths[0] = abi.encodePacked(address(weth), uint24(3000), address(usdc));
        swapPaths[1] = "";
        swapPaths[2] = abi.encodePacked(address(wbtc), uint24(3000), address(usdc));

        uint256[] memory maxUsdcPerSwap = new uint256[](3);
        maxUsdcPerSwap[0] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[1] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[2] = (maxUsdcIn * 20) / 100;

        deal(address(usdc), alice, maxUsdcIn);

        assertEq(usdc.balanceOf(alice), maxUsdcIn, "Alice should have enough USDC");

        vm.startPrank(alice);

        uint256 insufficientApproval = 1000e6;
        usdc.approve(address(router), insufficientApproval);

        assertEq(usdc.allowance(alice, address(router)), insufficientApproval, "Approval should be insufficient");
        assertLt(insufficientApproval, maxUsdcIn, "Approval should be less than max needed");

        vm.expectRevert();
        router.mintExactShares(targetShares, maxUsdcIn, swapPaths, maxUsdcPerSwap, block.timestamp + 1 hours);

        vm.stopPrank();

        assertEq(vault.balanceOf(alice), 0, "Alice should have no shares after revert");

        assertEq(usdc.balanceOf(alice), maxUsdcIn, "Alice USDC balance should be unchanged after revert");

        uint256[] memory reserves = vault.getReserves();
        assertEq(reserves[0], 1e18, "WETH reserves should be unchanged");
        assertEq(reserves[1], 2000e6, "USDC reserves should be unchanged");
        assertEq(reserves[2], 0.05e8, "WBTC reserves should be unchanged");
    }

    function test_RevertWhen_MintFlow_InsufficientBalance() public {
        deal(address(weth), bob, 10e18);
        deal(address(usdc), bob, 10000e6);
        deal(address(wbtc), bob, 1e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(bob);
        vm.stopPrank();

        uniswapRouter.setPriceRatio(address(usdc), address(weth), 5);
        uniswapRouter.setPriceRatio(address(usdc), address(wbtc), 25);
        quoter.setPriceRatio(address(usdc), address(weth), 5);
        quoter.setPriceRatio(address(usdc), address(wbtc), 25);

        deal(address(weth), address(uniswapRouter), 100e18);
        deal(address(wbtc), address(uniswapRouter), 10e8);

        uint256 targetShares = 100e18;

        uint256 maxUsdcIn = 5000e6;

        bytes[] memory swapPaths = new bytes[](3);
        swapPaths[0] = abi.encodePacked(address(weth), uint24(3000), address(usdc));
        swapPaths[1] = "";
        swapPaths[2] = abi.encodePacked(address(wbtc), uint24(3000), address(usdc));

        uint256[] memory maxUsdcPerSwap = new uint256[](3);
        maxUsdcPerSwap[0] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[1] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[2] = (maxUsdcIn * 20) / 100;

        uint256 insufficientBalance = 1000e6;
        deal(address(usdc), alice, insufficientBalance);

        assertEq(usdc.balanceOf(alice), insufficientBalance, "Alice should have insufficient balance");
        assertLt(insufficientBalance, maxUsdcIn, "Balance should be less than max needed");

        vm.startPrank(alice);

        usdc.approve(address(router), maxUsdcIn);

        assertEq(usdc.allowance(alice, address(router)), maxUsdcIn, "Approval should be sufficient");

        vm.expectRevert();
        router.mintExactShares(targetShares, maxUsdcIn, swapPaths, maxUsdcPerSwap, block.timestamp + 1 hours);

        vm.stopPrank();

        assertEq(vault.balanceOf(alice), 0, "Alice should have no shares after revert");

        assertEq(usdc.balanceOf(alice), insufficientBalance, "Alice USDC balance should be unchanged after revert");

        uint256[] memory reserves = vault.getReserves();
        assertEq(reserves[0], 1e18, "WETH reserves should be unchanged");
        assertEq(reserves[1], 2000e6, "USDC reserves should be unchanged");
        assertEq(reserves[2], 0.05e8, "WBTC reserves should be unchanged");

        assertEq(
            usdc.allowance(alice, address(router)),
            maxUsdcIn,
            "Allowance should still be set (proving issue was balance, not approval)"
        );
    }

    function test_RevertWhen_MintFlow_ExcessiveSlippage() public {
        deal(address(weth), bob, 10e18);
        deal(address(usdc), bob, 10000e6);
        deal(address(wbtc), bob, 1e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(bob);
        vm.stopPrank();

        uniswapRouter.setPriceRatio(address(usdc), address(weth), 5);
        uniswapRouter.setPriceRatio(address(usdc), address(wbtc), 25);

        quoter.setPriceRatio(address(usdc), address(weth), 5);
        quoter.setPriceRatio(address(usdc), address(wbtc), 25);

        deal(address(weth), address(uniswapRouter), 100e18);
        deal(address(wbtc), address(uniswapRouter), 10e8);

        uint256 targetShares = 100e18;

        uint256 maxUsdcIn = 1e6;

        bytes[] memory swapPaths = new bytes[](3);
        swapPaths[0] = abi.encodePacked(address(weth), uint24(3000), address(usdc));
        swapPaths[1] = "";
        swapPaths[2] = abi.encodePacked(address(wbtc), uint24(3000), address(usdc));

        uint256[] memory maxUsdcPerSwap = new uint256[](3);
        maxUsdcPerSwap[0] = 0;
        maxUsdcPerSwap[1] = 1e6;
        maxUsdcPerSwap[2] = 0;

        deal(address(usdc), alice, 10000e6);

        vm.startPrank(alice);

        usdc.approve(address(router), 10000e6);

        vm.expectRevert("Too much requested");
        router.mintExactShares(targetShares, maxUsdcIn, swapPaths, maxUsdcPerSwap, block.timestamp + 1 hours);

        vm.stopPrank();

        assertEq(vault.balanceOf(alice), 0, "Alice should have no shares after revert");

        assertEq(usdc.balanceOf(alice), 10000e6, "Alice USDC balance should be unchanged after revert");

        uint256[] memory reserves = vault.getReserves();
        assertEq(reserves[0], 1e18, "WETH reserves should be unchanged");
        assertEq(reserves[1], 2000e6, "USDC reserves should be unchanged");
        assertEq(reserves[2], 0.05e8, "WBTC reserves should be unchanged");
    }

    

    function test_RevertWhen_MintFlow_Expired() public {
        deal(address(weth), bob, 10e18);
        deal(address(usdc), bob, 10000e6);
        deal(address(wbtc), bob, 1e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(bob);
        vm.stopPrank();

        uniswapRouter.setPriceRatio(address(usdc), address(weth), 5);
        uniswapRouter.setPriceRatio(address(usdc), address(wbtc), 25);
        quoter.setPriceRatio(address(usdc), address(weth), 5);
        quoter.setPriceRatio(address(usdc), address(wbtc), 25);

        deal(address(weth), address(uniswapRouter), 100e18);
        deal(address(wbtc), address(uniswapRouter), 10e8);

        uint256 targetShares = 100e18;

        uint256 maxUsdcIn = 5000e6;

        bytes[] memory swapPaths = new bytes[](3);
        swapPaths[0] = abi.encodePacked(address(weth), uint24(3000), address(usdc));
        swapPaths[1] = "";
        swapPaths[2] = abi.encodePacked(address(wbtc), uint24(3000), address(usdc));

        uint256[] memory maxUsdcPerSwap = new uint256[](3);
        maxUsdcPerSwap[0] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[1] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[2] = (maxUsdcIn * 20) / 100;

        deal(address(usdc), alice, maxUsdcIn);

        vm.startPrank(alice);

        usdc.approve(address(router), maxUsdcIn);

        uint256 currentTime = block.timestamp;

        uint256 expiredDeadline = currentTime - 1;

        assertLt(expiredDeadline, currentTime, "Deadline should be expired");

        vm.expectRevert("Transaction expired");
        router.mintExactShares(targetShares, maxUsdcIn, swapPaths, maxUsdcPerSwap, expiredDeadline);

        vm.stopPrank();

        assertEq(vault.balanceOf(alice), 0, "Alice should have no shares after revert");

        assertEq(usdc.balanceOf(alice), maxUsdcIn, "Alice USDC balance should be unchanged after revert");

        uint256[] memory reserves = vault.getReserves();
        assertEq(reserves[0], 1e18, "WETH reserves should be unchanged");
        assertEq(reserves[1], 2000e6, "USDC reserves should be unchanged");
        assertEq(reserves[2], 0.05e8, "WBTC reserves should be unchanged");

        uint256 validDeadline = currentTime + 1 hours;

        assertGt(validDeadline, currentTime, "Deadline should be valid");

        vm.prank(alice);

        (uint256 usdcSpent,) = router.mintExactShares(targetShares, maxUsdcIn, swapPaths, maxUsdcPerSwap, validDeadline);

        assertGt(vault.balanceOf(alice), 0, "Alice should receive shares with valid deadline");
        assertGt(usdcSpent, 0, "Should spend USDC with valid deadline");
    }

    function test_RevertWhen_MintFlow_Paused() public {
        deal(address(weth), bob, 10e18);
        deal(address(usdc), bob, 10000e6);
        deal(address(wbtc), bob, 1e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(bob);
        vm.stopPrank();

        uniswapRouter.setPriceRatio(address(usdc), address(weth), 5);
        uniswapRouter.setPriceRatio(address(usdc), address(wbtc), 25);
        quoter.setPriceRatio(address(usdc), address(weth), 5);
        quoter.setPriceRatio(address(usdc), address(wbtc), 25);

        deal(address(weth), address(uniswapRouter), 100e18);
        deal(address(wbtc), address(uniswapRouter), 10e8);

        router.pause();

        assertTrue(router.paused(), "Router should be paused");

        uint256 targetShares = 100e18;

        uint256 maxUsdcIn = 5000e6;

        bytes[] memory swapPaths = new bytes[](3);
        swapPaths[0] = abi.encodePacked(address(weth), uint24(3000), address(usdc));
        swapPaths[1] = "";
        swapPaths[2] = abi.encodePacked(address(wbtc), uint24(3000), address(usdc));

        uint256[] memory maxUsdcPerSwap = new uint256[](3);
        maxUsdcPerSwap[0] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[1] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[2] = (maxUsdcIn * 20) / 100;

        deal(address(usdc), alice, maxUsdcIn);

        vm.startPrank(alice);

        usdc.approve(address(router), maxUsdcIn);

        vm.expectRevert(abi.encodeWithSignature("EnforcedPause()"));
        router.mintExactShares(targetShares, maxUsdcIn, swapPaths, maxUsdcPerSwap, block.timestamp + 1 hours);

        vm.stopPrank();

        assertEq(vault.balanceOf(alice), 0, "Alice should have no shares after revert");

        assertEq(usdc.balanceOf(alice), maxUsdcIn, "Alice USDC balance should be unchanged after revert");

        uint256[] memory reserves = vault.getReserves();
        assertEq(reserves[0], 1e18, "WETH reserves should be unchanged");
        assertEq(reserves[1], 2000e6, "USDC reserves should be unchanged");
        assertEq(reserves[2], 0.05e8, "WBTC reserves should be unchanged");

        router.unpause();

        assertFalse(router.paused(), "Router should not be paused");

        vm.prank(alice);

        (uint256 usdcSpent,) =
            router.mintExactShares(targetShares, maxUsdcIn, swapPaths, maxUsdcPerSwap, block.timestamp + 1 hours);

        assertGt(vault.balanceOf(alice), 0, "Alice should receive shares after unpause");
        assertGt(usdcSpent, 0, "Should spend USDC after unpause");
    }

    function test_Event_MintedWithUSDC() public {
        deal(address(weth), bob, 10e18);
        deal(address(usdc), bob, 10000e6);
        deal(address(wbtc), bob, 1e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(bob);
        vm.stopPrank();

        uniswapRouter.setPriceRatio(address(usdc), address(weth), 5);
        uniswapRouter.setPriceRatio(address(usdc), address(wbtc), 25);
        quoter.setPriceRatio(address(usdc), address(weth), 5);
        quoter.setPriceRatio(address(usdc), address(wbtc), 25);

        deal(address(weth), address(uniswapRouter), 100e18);
        deal(address(wbtc), address(uniswapRouter), 10e8);

        uint256 targetShares = 100e18;

        uint256 maxUsdcIn = 5000e6;

        bytes[] memory swapPaths = new bytes[](3);
        swapPaths[0] = abi.encodePacked(address(weth), uint24(3000), address(usdc));
        swapPaths[1] = "";
        swapPaths[2] = abi.encodePacked(address(wbtc), uint24(3000), address(usdc));

        uint256[] memory maxUsdcPerSwap = new uint256[](3);
        maxUsdcPerSwap[0] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[1] = (maxUsdcIn * 40) / 100;
        maxUsdcPerSwap[2] = (maxUsdcIn * 20) / 100;

        deal(address(usdc), alice, maxUsdcIn);

        vm.startPrank(alice);

        usdc.approve(address(router), maxUsdcIn);

        vm.recordLogs();

        (uint256 usdcSpent,) =
            router.mintExactShares(targetShares, maxUsdcIn, swapPaths, maxUsdcPerSwap, block.timestamp + 1 hours);

        vm.stopPrank();

        uint256 sharesReceived = vault.balanceOf(alice);

        Vm.Log[] memory logs = vm.getRecordedLogs();

        bytes32 eventSignature = keccak256("MintedWithUSDC(address,uint256,uint256)");

        bool eventFound = false;

        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics[0] == eventSignature) {
                eventFound = true;

                assertEq(logs[i].emitter, address(router), "Event should be emitted by Router");

                address eventUser = address(uint160(uint256(logs[i].topics[1])));
                assertEq(eventUser, alice, "Event user should be alice");

                (uint256 eventUsdcSpent, uint256 eventShares) = abi.decode(logs[i].data, (uint256, uint256));

                assertEq(eventUsdcSpent, usdcSpent, "Event usdcSpent should match actual USDC spent");

                assertEq(eventShares, sharesReceived, "Event shares should match actual shares received");

                assertGt(eventUsdcSpent, 0, "Event usdcSpent should be greater than 0");
                assertGt(eventShares, 0, "Event shares should be greater than 0");
                assertLe(eventUsdcSpent, maxUsdcIn, "Event usdcSpent should not exceed max");
                assertLe(eventShares, targetShares, "Event shares should not exceed target");

                break;
            }
        }

        assertTrue(eventFound, "MintedWithUSDC event should be emitted");
    }

    function test_Event_Minted() public {
        deal(address(weth), bob, 1e18);
        deal(address(usdc), bob, 2000e6);
        deal(address(wbtc), bob, 0.05e8);

        vm.startPrank(bob);

        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);

        vm.recordLogs();

        uint256 mintedShares = vault.mint(bob);

        uint256 currentNav = vault.getNAV();

        vm.stopPrank();

        Vm.Log[] memory logs = vm.getRecordedLogs();

        bytes32 eventSignature = keccak256("Minted(address,uint256,uint256)");

        bool eventFound = false;

        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics[0] == eventSignature) {
                eventFound = true;

                assertEq(logs[i].emitter, address(vault), "Minted event must be emitted by Vault");

                address receiver = address(uint160(uint256(logs[i].topics[1])));
                assertEq(receiver, bob, "Minted event receiver mismatch");

                (uint256 eventShares, uint256 eventNav) = abi.decode(logs[i].data, (uint256, uint256));

                assertEq(eventShares, mintedShares, "Minted event shares mismatch");

                assertEq(eventNav, currentNav, "Minted event nav mismatch");

                assertGt(eventShares, 0, "Minted shares should be positive");
                assertGt(eventNav, 0, "Minted NAV should be positive");

                break;
            }
        }

        assertTrue(eventFound, "Minted event should be emitted");
    }
}
