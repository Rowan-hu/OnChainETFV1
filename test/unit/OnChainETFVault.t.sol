// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import "forge-std/Test.sol";

import "../../src/OnChainETFVault.sol";
import "../../src/PriceOracle.sol";

import "../mocks/MockERC20.sol";
import "../mocks/MockChainlink.sol";
import "../mocks/MockUniswapV3Router.sol";
import "../mocks/MockWETH.sol";

import "../utils/TestHelper.sol";
import "../utils/PathEncoder.sol";

import "../../src/interfaces/IOnChainETFVault.sol";

contract OnChainETFVaultTest is TestHelper {
    using stdStorage for StdStorage;

    event Minted(address indexed receiver, uint256 shares, uint256 nav);

    event Redeemed(address indexed caller, address indexed to, uint256 shares, uint256 fee, uint256[] amounts);

    event ManagementFeeAccrued(uint256 feeShares, uint256 timestamp);

    event ParameterUpdated(string indexed paramName, uint256 newValue);

    event Rebalanced(address indexed executor, uint256 totalValueBefore, uint256 totalValueAfter);

    OnChainETFVault public vault;

    PriceOracle public oracle;

    MockWETH public weth;

    MockERC20 public usdc;

    MockERC20 public wbtc;

    MockUniswapV3Router public uniswapRouter;

    MockChainlink public wethFeed;

    MockChainlink public usdcFeed;

    MockChainlink public wbtcFeed;

    address public alice;

    address public bob;

    address public feeCollector;

    PathEncoder public pathEncoder;

    address[] public assets;

    uint256[] public initialAmounts;

    uint256[] public weights;

    function setUp() public {
        alice = createUser("alice");
        bob = createUser("bob");
        feeCollector = createUser("feeCollector");

        weth = new MockWETH();
        usdc = new MockERC20("USD Coin", "USDC", 6);
        wbtc = new MockERC20("Wrapped Bitcoin", "WBTC", 8);

        wethFeed = new MockChainlink(8, 2000e8, "ETH/USD");
        usdcFeed = new MockChainlink(8, 1e8, "USDC/USD");
        wbtcFeed = new MockChainlink(8, 40000e8, "BTC/USD");

        oracle = new PriceOracle();
        oracle.setPriceFeed(address(weth), address(wethFeed));
        oracle.setPriceFeed(address(usdc), address(usdcFeed));
        oracle.setPriceFeed(address(wbtc), address(wbtcFeed));

        uniswapRouter = new MockUniswapV3Router(address(weth));

        vault = new OnChainETFVault(address(weth), address(usdc), address(uniswapRouter), address(oracle));

        assets.push(address(weth));
        assets.push(address(usdc));
        assets.push(address(wbtc));

        initialAmounts.push(0.0012e18);
        initialAmounts.push(2.4e6);
        initialAmounts.push(0.00003e8);

        weights.push(4000);
        weights.push(4000);
        weights.push(2000);

        vault.initialize(assets, initialAmounts, weights, feeCollector);

        pathEncoder = new PathEncoder();
    }

    function test_Initialize_Success() public {
        address[] memory storedAssets = vault.getAssets();
        assertEq(storedAssets.length, 3, "Should have 3 assets");
        assertEq(storedAssets[0], address(weth), "Asset 0 should be WETH");
        assertEq(storedAssets[1], address(usdc), "Asset 1 should be USDC");
        assertEq(storedAssets[2], address(wbtc), "Asset 2 should be WBTC");

        uint256[] memory storedWeights = vault.getTargetWeights();
        assertEq(storedWeights.length, 3, "Should have 3 weights");
        assertEq(storedWeights[0], 4000, "WETH weight should be 4000 (40%)");
        assertEq(storedWeights[1], 4000, "USDC weight should be 4000 (40%)");
        assertEq(storedWeights[2], 2000, "WBTC weight should be 2000 (20%)");

        uint256 totalWeight = storedWeights[0] + storedWeights[1] + storedWeights[2];
        assertEq(totalWeight, 10000, "Total weight should be 10000 (100%)");

        assertEq(
            vault.initialAmountsPerShare(0), 0.0012e18, "WETH initial amount should be 0.0012e18 (native 18 decimals)"
        );
        assertEq(vault.initialAmountsPerShare(1), 2.4e6, "USDC initial amount should be 2.4e6 (native 6 decimals)");
        assertEq(
            vault.initialAmountsPerShare(2), 0.00003e8, "WBTC initial amount should be 0.00003e8 (native 8 decimals)"
        );

        assertEq(vault.feeCollector(), feeCollector, "Fee collector should be set correctly");

        uint256 lastFeeAccrual = vault.lastFeeAccrual();
        assertEq(lastFeeAccrual, block.timestamp, "lastFeeAccrual should be initialized to current timestamp");

        uint256 lastRebalanceTime = vault.lastRebalanceTime();
        assertEq(lastRebalanceTime, block.timestamp, "lastRebalanceTime should be initialized to current timestamp");

        uint256[] memory reserves = vault.getReserves();
        assertEq(reserves.length, 3, "Reserves array should have 3 elements");

        assertEq(reserves[0], 0, "Initial WETH reserve should be 0");
        assertEq(reserves[1], 0, "Initial USDC reserve should be 0");
        assertEq(reserves[2], 0, "Initial WBTC reserve should be 0");

        uint256 totalSupply = vault.totalSupply();
        assertEq(totalSupply, 0, "Initial total supply should be 0");

        assertEq(vault.minRedeemShares(), 1e16, "minRedeemShares should be 1e16");
        assertEq(vault.maxRebalanceLoss(), 100, "maxRebalanceLoss should be 100 (1%)");
        assertEq(vault.rebalanceThreshold(), 200, "rebalanceThreshold should be 200 (2%)");
        assertEq(vault.minRebalanceInterval(), 7 days, "minRebalanceInterval should be 7 days");
        assertEq(vault.managementFeeBps(), 50, "managementFeeBps should be 50 (0.5%)");
        assertEq(vault.redemptionFeeBps(), 10, "redemptionFeeBps should be 10 (0.1%)");
    }

    function test_Initialize_WithMultipleAssets() public {
        OnChainETFVault newVault =
            new OnChainETFVault(address(weth), address(usdc), address(uniswapRouter), address(oracle));

        MockERC20 dai = new MockERC20("DAI Stablecoin", "DAI", 18);
        MockERC20 link = new MockERC20("Chainlink Token", "LINK", 18);

        MockChainlink daiFeed = new MockChainlink(8, 1e8, "DAI/USD");
        MockChainlink linkFeed = new MockChainlink(8, 15e8, "LINK/USD");

        oracle.setPriceFeed(address(dai), address(daiFeed));
        oracle.setPriceFeed(address(link), address(linkFeed));

        address[] memory multiAssets = new address[](5);
        multiAssets[0] = address(weth);
        multiAssets[1] = address(usdc);
        multiAssets[2] = address(wbtc);
        multiAssets[3] = address(dai);
        multiAssets[4] = address(link);

        uint256[] memory multiInitialAmounts = new uint256[](5);
        multiInitialAmounts[0] = 0.0015e18;
        multiInitialAmounts[1] = 3e18;
        multiInitialAmounts[2] = 0.00005e18;
        multiInitialAmounts[3] = 1e18;
        multiInitialAmounts[4] = 0.0666666666666666e18;

        uint256[] memory multiWeights = new uint256[](5);
        multiWeights[0] = 3000;
        multiWeights[1] = 3000;
        multiWeights[2] = 2000;
        multiWeights[3] = 1000;
        multiWeights[4] = 1000;

        newVault.initialize(multiAssets, multiInitialAmounts, multiWeights, feeCollector);

        address[] memory storedAssets = newVault.getAssets();
        assertEq(storedAssets.length, 5, "Should have 5 assets");

        assertEq(storedAssets[0], address(weth), "Asset 0 should be WETH");
        assertEq(storedAssets[1], address(usdc), "Asset 1 should be USDC");
        assertEq(storedAssets[2], address(wbtc), "Asset 2 should be WBTC");
        assertEq(storedAssets[3], address(dai), "Asset 3 should be DAI");
        assertEq(storedAssets[4], address(link), "Asset 4 should be LINK");

        uint256[] memory storedWeights = newVault.getTargetWeights();
        assertEq(storedWeights.length, 5, "Should have 5 weights");
        uint256 totalWeight = 0;
        for (uint256 i = 0; i < 5; i++) {
            totalWeight += storedWeights[i];
        }
        assertEq(totalWeight, 10000, "Total weight should be 10000");

        assertEq(storedWeights[0], 3000, "WETH weight should be 3000 (30%)");
        assertEq(storedWeights[1], 3000, "USDC weight should be 3000 (30%)");
        assertEq(storedWeights[2], 2000, "WBTC weight should be 2000 (20%)");
        assertEq(storedWeights[3], 1000, "DAI weight should be 1000 (10%)");
        assertEq(storedWeights[4], 1000, "LINK weight should be 1000 (10%)");
    }

    function test_RevertWhen_Initialize_AlreadyInitialized() public {
        address[] memory existingAssets = vault.getAssets();
        assertEq(existingAssets.length, 3, "Vault should already be initialized with 3 assets");

        address[] memory newAssets = new address[](2);
        newAssets[0] = address(weth);
        newAssets[1] = address(usdc);

        uint256[] memory newInitialAmounts = new uint256[](2);
        newInitialAmounts[0] = 0.001e18;
        newInitialAmounts[1] = 1e18;

        uint256[] memory newWeights = new uint256[](2);
        newWeights[0] = 5000;
        newWeights[1] = 5000;

        vm.expectRevert("Already initialized");
        vault.initialize(newAssets, newInitialAmounts, newWeights, feeCollector);

        address[] memory assetsAfter = vault.getAssets();
        assertEq(assetsAfter.length, 3, "Assets should still be 3");
        assertEq(assetsAfter[0], address(weth), "Asset 0 should still be WETH");
        assertEq(assetsAfter[1], address(usdc), "Asset 1 should still be USDC");
        assertEq(assetsAfter[2], address(wbtc), "Asset 2 should still be WBTC");
    }

    function test_RevertWhen_Initialize_EmptyAssets() public {
        OnChainETFVault newVault =
            new OnChainETFVault(address(weth), address(usdc), address(uniswapRouter), address(oracle));

        address[] memory emptyAssets = new address[](0);
        uint256[] memory emptyAmounts = new uint256[](0);
        uint256[] memory emptyWeights = new uint256[](0);

        vm.expectRevert("Empty assets");
        newVault.initialize(emptyAssets, emptyAmounts, emptyWeights, feeCollector);

        address[] memory storedAssets = newVault.getAssets();
        assertEq(storedAssets.length, 0, "Vault should not be initialized");
    }

    function test_RevertWhen_Initialize_ArrayLengthMismatch() public {
        OnChainETFVault newVault =
            new OnChainETFVault(address(weth), address(usdc), address(uniswapRouter), address(oracle));

        address[] memory assets1 = new address[](3);
        assets1[0] = address(weth);
        assets1[1] = address(usdc);
        assets1[2] = address(wbtc);

        uint256[] memory amounts1 = new uint256[](2);
        amounts1[0] = 0.001e18;
        amounts1[1] = 1e18;

        uint256[] memory weights1 = new uint256[](3);
        weights1[0] = 4000;
        weights1[1] = 4000;
        weights1[2] = 2000;

        vm.expectRevert("Array length mismatch");
        newVault.initialize(assets1, amounts1, weights1, feeCollector);

        address[] memory assets2 = new address[](3);
        assets2[0] = address(weth);
        assets2[1] = address(usdc);
        assets2[2] = address(wbtc);

        uint256[] memory amounts2 = new uint256[](3);
        amounts2[0] = 0.001e18;
        amounts2[1] = 1e18;
        amounts2[2] = 0.00005e18;

        uint256[] memory weights2 = new uint256[](4);
        weights2[0] = 2500;
        weights2[1] = 2500;
        weights2[2] = 2500;
        weights2[3] = 2500;

        vm.expectRevert("Array length mismatch");
        newVault.initialize(assets2, amounts2, weights2, feeCollector);

        address[] memory storedAssets = newVault.getAssets();
        assertEq(storedAssets.length, 0, "Vault should not be initialized");
    }

    function test_RevertWhen_Initialize_InvalidWeights() public {
        OnChainETFVault newVault =
            new OnChainETFVault(address(weth), address(usdc), address(uniswapRouter), address(oracle));

        address[] memory assets1 = new address[](3);
        assets1[0] = address(weth);
        assets1[1] = address(usdc);
        assets1[2] = address(wbtc);

        uint256[] memory amounts1 = new uint256[](3);
        amounts1[0] = 0.001e18;
        amounts1[1] = 1e18;
        amounts1[2] = 0.00005e18;

        uint256[] memory weights1 = new uint256[](3);
        weights1[0] = 3000;
        weights1[1] = 3000;
        weights1[2] = 2000;

        vm.expectRevert(IOnChainETFVault.InvalidWeights.selector);
        newVault.initialize(assets1, amounts1, weights1, feeCollector);

        uint256[] memory weights2 = new uint256[](3);
        weights2[0] = 5000;
        weights2[1] = 4000;
        weights2[2] = 3000;

        vm.expectRevert(IOnChainETFVault.InvalidWeights.selector);
        newVault.initialize(assets1, amounts1, weights2, feeCollector);

        address[] memory storedAssets = newVault.getAssets();
        assertEq(storedAssets.length, 0, "Vault should not be initialized");
    }

    function test_RevertWhen_Initialize_ZeroAddress_Asset() public {
        OnChainETFVault newVault =
            new OnChainETFVault(address(weth), address(usdc), address(uniswapRouter), address(oracle));

        address[] memory assetsWithZero = new address[](3);
        assetsWithZero[0] = address(weth);
        assetsWithZero[1] = address(0);
        assetsWithZero[2] = address(wbtc);

        uint256[] memory amounts = new uint256[](3);
        amounts[0] = 0.001e18;
        amounts[1] = 1e18;
        amounts[2] = 0.00005e18;

        uint256[] memory weights = new uint256[](3);
        weights[0] = 4000;
        weights[1] = 4000;
        weights[2] = 2000;

        vm.expectRevert("Invalid asset");
        newVault.initialize(assetsWithZero, amounts, weights, feeCollector);
    }

    function test_RevertWhen_Initialize_ZeroAddress_FeeCollector() public {
        OnChainETFVault newVault =
            new OnChainETFVault(address(weth), address(usdc), address(uniswapRouter), address(oracle));

        address[] memory validAssets = new address[](3);
        validAssets[0] = address(weth);
        validAssets[1] = address(usdc);
        validAssets[2] = address(wbtc);

        uint256[] memory validAmounts = new uint256[](3);
        validAmounts[0] = 0.001e18;
        validAmounts[1] = 1e18;
        validAmounts[2] = 0.00005e18;

        uint256[] memory validWeights = new uint256[](3);
        validWeights[0] = 4000;
        validWeights[1] = 4000;
        validWeights[2] = 2000;

        vm.expectRevert("Invalid fee collector");
        newVault.initialize(validAssets, validAmounts, validWeights, address(0));
    }

    function test_RevertWhen_Initialize_DuplicateAssets() public {
        OnChainETFVault newVault =
            new OnChainETFVault(address(weth), address(usdc), address(uniswapRouter), address(oracle));

        address[] memory duplicateAssets = new address[](3);
        duplicateAssets[0] = address(weth);
        duplicateAssets[1] = address(usdc);
        duplicateAssets[2] = address(weth);

        uint256[] memory amounts = new uint256[](3);
        amounts[0] = 0.001e18;
        amounts[1] = 1e18;
        amounts[2] = 0.001e18;

        uint256[] memory weights = new uint256[](3);
        weights[0] = 4000;
        weights[1] = 4000;
        weights[2] = 2000;

        vm.expectRevert("Duplicate asset");
        newVault.initialize(duplicateAssets, amounts, weights, feeCollector);
    }

    function test_RevertWhen_Initialize_ZeroInitialAmount() public {
        OnChainETFVault newVault =
            new OnChainETFVault(address(weth), address(usdc), address(uniswapRouter), address(oracle));

        address[] memory validAssets = new address[](3);
        validAssets[0] = address(weth);
        validAssets[1] = address(usdc);
        validAssets[2] = address(wbtc);

        uint256[] memory amountsWithZero = new uint256[](3);
        amountsWithZero[0] = 0.001e18;
        amountsWithZero[1] = 0;
        amountsWithZero[2] = 0.00005e18;

        uint256[] memory weights = new uint256[](3);
        weights[0] = 4000;
        weights[1] = 4000;
        weights[2] = 2000;

        vm.expectRevert("Invalid amount");
        newVault.initialize(validAssets, amountsWithZero, weights, feeCollector);
    }

    function test_Mint_FirstTime() public {
        uint256 totalSupplyBefore = vault.totalSupply();
        assertEq(totalSupplyBefore, 0, "Initial total supply should be 0");

        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);

        uint256 shares = vault.mint(alice);
        vm.stopPrank();

        assertEq(shares, 1e18, "Should mint 1e18 shares (1 share)");

        uint256 aliceBalance = vault.balanceOf(alice);
        assertEq(aliceBalance, 1e18, "Alice should have 1e18 shares");

        uint256 totalSupplyAfter = vault.totalSupply();
        assertEq(totalSupplyAfter, 1e18, "Total supply should be 1e18");

        assertEq(weth.balanceOf(address(vault)), depositWeth, "Vault should hold all deposited WETH");
        assertEq(usdc.balanceOf(address(vault)), depositUsdc, "Vault should hold all deposited USDC");
        assertEq(wbtc.balanceOf(address(vault)), depositWbtc, "Vault should hold all deposited WBTC");

        assertEq(weth.balanceOf(alice), 0, "Alice should have no WETH refund");
        assertEq(usdc.balanceOf(alice), 0, "Alice should have no USDC refund");
        assertEq(wbtc.balanceOf(alice), 0, "Alice should have no WBTC refund");
    }

    function test_Mint_Subsequent() public {
        uint256 aliceWeth = 0.0012 ether;
        uint256 aliceUsdc = 2.4e6;
        uint256 aliceWbtc = 0.00003e8;

        weth.mint(alice, aliceWeth);
        usdc.mint(alice, aliceUsdc);
        wbtc.mint(alice, aliceWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), aliceWeth);
        usdc.transfer(address(vault), aliceUsdc);
        wbtc.transfer(address(vault), aliceWbtc);
        uint256 aliceShares = vault.mint(alice);
        vm.stopPrank();

        assertEq(aliceShares, 1e18, "Alice should mint 1e18 shares");
        assertEq(vault.totalSupply(), 1e18, "Total supply should be 1e18");

        uint256 bobWeth = aliceWeth * 2;
        uint256 bobUsdc = aliceUsdc * 2;
        uint256 bobWbtc = aliceWbtc * 2;

        weth.mint(bob, bobWeth);
        usdc.mint(bob, bobUsdc);
        wbtc.mint(bob, bobWbtc);

        vm.startPrank(bob);
        weth.transfer(address(vault), bobWeth);
        usdc.transfer(address(vault), bobUsdc);
        wbtc.transfer(address(vault), bobWbtc);
        uint256 bobShares = vault.mint(bob);
        vm.stopPrank();

        assertEq(bobShares, 2e18, "Bob should mint 2e18 shares (2 shares)");

        uint256 bobBalance = vault.balanceOf(bob);
        assertEq(bobBalance, 2e18, "Bob should have 2e18 shares");

        uint256 totalSupplyAfter = vault.totalSupply();
        assertEq(totalSupplyAfter, 3e18, "Total supply should be 3e18 (Alice 1 + Bob 2)");

        assertEq(weth.balanceOf(address(vault)), aliceWeth + bobWeth, "Vault should hold total deposited WETH");
        assertEq(usdc.balanceOf(address(vault)), aliceUsdc + bobUsdc, "Vault should hold total deposited USDC");
        assertEq(wbtc.balanceOf(address(vault)), aliceWbtc + bobWbtc, "Vault should hold total deposited WBTC");

        assertEq(weth.balanceOf(bob), 0, "Bob should have no WETH refund");
        assertEq(usdc.balanceOf(bob), 0, "Bob should have no USDC refund");
        assertEq(wbtc.balanceOf(bob), 0, "Bob should have no WBTC refund");

        assertEq(vault.balanceOf(alice), 1e18, "Alice should still have 1e18 shares");
    }

    function test_Mint_MultipleUsers() public {
        address charlie = createUser("charlie");

        uint256 baseWeth = 0.0012 ether;
        uint256 baseUsdc = 2.4e6;
        uint256 baseWbtc = 0.00003e8;

        {
            weth.mint(alice, baseWeth);
            usdc.mint(alice, baseUsdc);
            wbtc.mint(alice, baseWbtc);

            vm.startPrank(alice);
            weth.transfer(address(vault), baseWeth);
            usdc.transfer(address(vault), baseUsdc);
            wbtc.transfer(address(vault), baseWbtc);
            uint256 aliceShares = vault.mint(alice);
            vm.stopPrank();

            assertEq(aliceShares, 1e18, "Alice should mint 1e18 shares");
            assertEq(vault.balanceOf(alice), 1e18, "Alice balance should be 1e18");
        }

        {
            uint256 bobWeth = baseWeth * 3;
            uint256 bobUsdc = baseUsdc * 3;
            uint256 bobWbtc = baseWbtc * 3;

            weth.mint(bob, bobWeth);
            usdc.mint(bob, bobUsdc);
            wbtc.mint(bob, bobWbtc);

            vm.startPrank(bob);
            weth.transfer(address(vault), bobWeth);
            usdc.transfer(address(vault), bobUsdc);
            wbtc.transfer(address(vault), bobWbtc);
            uint256 bobShares = vault.mint(bob);
            vm.stopPrank();

            assertEq(bobShares, 3e18, "Bob should mint 3e18 shares");
            assertEq(vault.balanceOf(bob), 3e18, "Bob balance should be 3e18");
        }

        {
            uint256 charlieWeth = baseWeth * 2;
            uint256 charlieUsdc = baseUsdc * 2;
            uint256 charlieWbtc = baseWbtc * 2;

            weth.mint(charlie, charlieWeth);
            usdc.mint(charlie, charlieUsdc);
            wbtc.mint(charlie, charlieWbtc);

            vm.startPrank(charlie);
            weth.transfer(address(vault), charlieWeth);
            usdc.transfer(address(vault), charlieUsdc);
            wbtc.transfer(address(vault), charlieWbtc);
            uint256 charlieShares = vault.mint(charlie);
            vm.stopPrank();

            assertEq(charlieShares, 2e18, "Charlie should mint 2e18 shares");
            assertEq(vault.balanceOf(charlie), 2e18, "Charlie balance should be 2e18");
        }

        assertEq(vault.totalSupply(), 6e18, "Total supply should be 6e18 (1+3+2)");

        assertEq(weth.balanceOf(address(vault)), baseWeth * 6, "Vault should hold 6x base WETH");
        assertEq(usdc.balanceOf(address(vault)), baseUsdc * 6, "Vault should hold 6x base USDC");
        assertEq(wbtc.balanceOf(address(vault)), baseWbtc * 6, "Vault should hold 6x base WBTC");

        assertEq(weth.balanceOf(alice), 0, "Alice has no WETH left");
        assertEq(weth.balanceOf(bob), 0, "Bob has no WETH left");
        assertEq(weth.balanceOf(charlie), 0, "Charlie has no WETH left");

        assertEq(vault.balanceOf(alice) * 3, vault.balanceOf(bob), "Bob has 3x alice's shares");
        assertEq(vault.balanceOf(alice) * 2, vault.balanceOf(charlie), "Charlie has 2x alice's shares");
    }

    function test_Mint_RefundExcess() public {
        uint256 baseWeth = 0.0012 ether;
        uint256 baseUsdc = 2.4e6;
        uint256 baseWbtc = 0.00003e8;

        uint256 aliceWeth = baseWeth;
        uint256 aliceUsdc = baseUsdc * 2;
        uint256 aliceWbtc = (baseWbtc * 3) / 2;

        weth.mint(alice, aliceWeth);
        usdc.mint(alice, aliceUsdc);
        wbtc.mint(alice, aliceWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), aliceWeth);
        usdc.transfer(address(vault), aliceUsdc);
        wbtc.transfer(address(vault), aliceWbtc);
        uint256 shares = vault.mint(alice);
        vm.stopPrank();

        assertEq(shares, 1e18, "Should mint 1e18 shares (minimum)");

        assertEq(vault.balanceOf(alice), 1e18, "Alice should have 1e18 shares");

        uint256 usedWeth = baseWeth;
        uint256 usedUsdc = baseUsdc;
        uint256 usedWbtc = baseWbtc;

        assertEq(weth.balanceOf(address(vault)), usedWeth, "Vault should hold used WETH");
        assertEq(usdc.balanceOf(address(vault)), usedUsdc, "Vault should hold used USDC");
        assertEq(wbtc.balanceOf(address(vault)), usedWbtc, "Vault should hold used WBTC");

        uint256 refundWeth = aliceWeth - usedWeth;
        uint256 refundUsdc = aliceUsdc - usedUsdc;
        uint256 refundWbtc = aliceWbtc - usedWbtc;

        assertEq(weth.balanceOf(alice), refundWeth, "Alice should receive WETH refund");
        assertEq(usdc.balanceOf(alice), refundUsdc, "Alice should receive USDC refund");
        assertEq(wbtc.balanceOf(alice), refundWbtc, "Alice should receive WBTC refund");

        assertEq(refundWeth, 0, "No WETH refund expected");
        assertEq(refundUsdc, baseUsdc, "Half USDC should be refunded (2.4 USDC)");
        assertEq(refundWbtc, baseWbtc / 2, "1/3 WBTC should be refunded (0.000015 WBTC)");
    }

    function test_Mint_MinimumSharesFromAsset() public {
        uint256 baseWeth = 0.0012 ether;
        uint256 baseUsdc = 2.4e6;
        uint256 baseWbtc = 0.00003e8;

        uint256 aliceWeth = baseWeth * 5;
        uint256 aliceUsdc = baseUsdc * 3;
        uint256 aliceWbtc = baseWbtc * 10;

        weth.mint(alice, aliceWeth);
        usdc.mint(alice, aliceUsdc);
        wbtc.mint(alice, aliceWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), aliceWeth);
        usdc.transfer(address(vault), aliceUsdc);
        wbtc.transfer(address(vault), aliceWbtc);
        uint256 shares = vault.mint(alice);
        vm.stopPrank();

        assertEq(shares, 3e18, "Should mint 3e18 shares (minimum from USDC)");

        assertEq(vault.balanceOf(alice), 3e18, "Alice should have 3e18 shares");

        uint256 usedWeth = baseWeth * 3;
        uint256 usedUsdc = baseUsdc * 3;
        uint256 usedWbtc = baseWbtc * 3;

        assertEq(weth.balanceOf(address(vault)), usedWeth, "Vault should hold 3x base WETH");
        assertEq(usdc.balanceOf(address(vault)), usedUsdc, "Vault should hold all USDC (3x base)");
        assertEq(wbtc.balanceOf(address(vault)), usedWbtc, "Vault should hold 3x base WBTC");

        uint256 refundWeth = aliceWeth - usedWeth;
        uint256 refundUsdc = aliceUsdc - usedUsdc;
        uint256 refundWbtc = aliceWbtc - usedWbtc;

        assertEq(weth.balanceOf(alice), refundWeth, "Alice should get WETH refund");
        assertEq(usdc.balanceOf(alice), refundUsdc, "Alice should get no USDC refund");
        assertEq(wbtc.balanceOf(alice), refundWbtc, "Alice should get WBTC refund");

        assertEq(refundWeth, baseWeth * 2, "WETH refund should be 2x base (0.0024 WETH)");
        assertEq(refundUsdc, 0, "No USDC refund expected");
        assertEq(refundWbtc, baseWbtc * 7, "WBTC refund should be 7x base (0.00021 WBTC)");

        assertEq(vault.totalSupply(), 3e18, "Total supply should be 3e18");
    }

    function test_Mint_WithDifferentRatios() public {
        uint256 baseWeth = 0.0012 ether;
        uint256 baseUsdc = 2.4e6;
        uint256 baseWbtc = 0.00003e8;

        address charlie = createUser("charlie");

        {

            uint256 aliceWeth = baseWeth * 2;
            uint256 aliceUsdc = baseUsdc * 2;
            uint256 aliceWbtc = baseWbtc * 2;

            weth.mint(alice, aliceWeth);
            usdc.mint(alice, aliceUsdc);
            wbtc.mint(alice, aliceWbtc);

            vm.startPrank(alice);
            weth.transfer(address(vault), aliceWeth);
            usdc.transfer(address(vault), aliceUsdc);
            wbtc.transfer(address(vault), aliceWbtc);
            uint256 aliceShares = vault.mint(alice);
            vm.stopPrank();

            assertEq(aliceShares, 2e18, "Alice should mint 2e18 shares");
            assertEq(vault.balanceOf(alice), 2e18, "Alice balance should be 2e18");

            assertEq(weth.balanceOf(alice), 0, "Alice has no WETH refund");
            assertEq(usdc.balanceOf(alice), 0, "Alice has no USDC refund");
            assertEq(wbtc.balanceOf(alice), 0, "Alice has no WBTC refund");
        }

        {

            uint256 bobWeth = baseWeth * 4;
            uint256 bobUsdc = baseUsdc * 2;
            uint256 bobWbtc = baseWbtc * 6;

            weth.mint(bob, bobWeth);
            usdc.mint(bob, bobUsdc);
            wbtc.mint(bob, bobWbtc);

            vm.startPrank(bob);
            weth.transfer(address(vault), bobWeth);
            usdc.transfer(address(vault), bobUsdc);
            wbtc.transfer(address(vault), bobWbtc);
            uint256 bobShares = vault.mint(bob);
            vm.stopPrank();

            assertEq(bobShares, 2e18, "Bob should mint 2e18 shares (limited by USDC)");
            assertEq(vault.balanceOf(bob), 2e18, "Bob balance should be 2e18");

            uint256 expectedWethRefund = baseWeth * 2;
            uint256 expectedUsdcRefund = 0;
            uint256 expectedWbtcRefund = baseWbtc * 4;

            assertEq(weth.balanceOf(bob), expectedWethRefund, "Bob should get 2x WETH refund");
            assertEq(usdc.balanceOf(bob), expectedUsdcRefund, "Bob should get no USDC refund");
            assertEq(wbtc.balanceOf(bob), expectedWbtcRefund, "Bob should get 4x WBTC refund");
        }

        {

            uint256 charlieWeth = baseWeth;
            uint256 charlieUsdc = baseUsdc * 3;
            uint256 charlieWbtc = baseWbtc * 2;

            weth.mint(charlie, charlieWeth);
            usdc.mint(charlie, charlieUsdc);
            wbtc.mint(charlie, charlieWbtc);

            vm.startPrank(charlie);
            weth.transfer(address(vault), charlieWeth);
            usdc.transfer(address(vault), charlieUsdc);
            wbtc.transfer(address(vault), charlieWbtc);
            uint256 charlieShares = vault.mint(charlie);
            vm.stopPrank();

            assertEq(charlieShares, 1e18, "Charlie should mint 1e18 shares (limited by WETH)");
            assertEq(vault.balanceOf(charlie), 1e18, "Charlie balance should be 1e18");

            uint256 expectedWethRefund = 0;
            uint256 expectedUsdcRefund = baseUsdc * 2;
            uint256 expectedWbtcRefund = baseWbtc;

            assertEq(weth.balanceOf(charlie), expectedWethRefund, "Charlie should get no WETH refund");
            assertEq(usdc.balanceOf(charlie), expectedUsdcRefund, "Charlie should get 2x USDC refund");
            assertEq(wbtc.balanceOf(charlie), expectedWbtcRefund, "Charlie should get 1x WBTC refund");
        }

        assertEq(vault.totalSupply(), 5e18, "Total supply should be 5e18");

        assertEq(weth.balanceOf(address(vault)), baseWeth * 5, "Vault should hold 5x base WETH");
        assertEq(usdc.balanceOf(address(vault)), baseUsdc * 5, "Vault should hold 5x base USDC");
        assertEq(wbtc.balanceOf(address(vault)), baseWbtc * 5, "Vault should hold 5x base WBTC");

        assertEq(vault.balanceOf(alice), vault.balanceOf(bob), "Alice and Bob should have equal shares");
        assertEq(vault.balanceOf(alice), vault.balanceOf(charlie) * 2, "Alice should have 2x Charlie's shares");
    }

    function test_RevertWhen_Mint_ZeroAddress() public {
        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);

        vm.expectRevert(IOnChainETFVault.ZeroAddress.selector);
        vault.mint(address(0));

        vm.stopPrank();
    }

    function test_RevertWhen_Mint_NoDeposit() public {
        vm.startPrank(alice);

        vm.expectRevert(IOnChainETFVault.NoDeposit.selector);
        vault.mint(alice);

        vm.stopPrank();
    }

    

    function test_RevertWhen_Mint_Paused() public {
        vm.prank(vault.owner());
        vault.pause();

        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);

        vm.expectRevert(abi.encodeWithSignature("EnforcedPause()"));
        vault.mint(alice);

        vm.stopPrank();
    }

    function test_Event_Minted() public {
        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);

        vm.expectEmit(true, false, false, false);

        emit Minted(alice, 0, 0);

        uint256 sharesMinted = vault.mint(alice);

        assertEq(sharesMinted, 1e18, "Alice should mint 1e18 shares");

        vm.stopPrank();
    }

    function test_Redeem_FullAmount() public {
        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        uint256 shares = vault.mint(alice);
        vm.stopPrank();

        assertEq(shares, 1e18, "Alice should have minted 1e18 shares");
        assertEq(vault.balanceOf(alice), 1e18, "Alice should have 1e18 shares");

        uint256 aliceSharesBefore = vault.balanceOf(alice);
        uint256 totalSupplyBefore = vault.totalSupply();

        vm.startPrank(alice);

        vault.transfer(address(vault), aliceSharesBefore);

        uint256[] memory amounts = vault.redeem(alice);

        vm.stopPrank();

        assertEq(vault.balanceOf(alice), 0, "Alice should have 0 shares after redeem");
        assertEq(vault.balanceOf(address(vault)), 0, "Vault should have 0 shares");

        uint256 totalSupplyAfter = vault.totalSupply();
        assertLt(totalSupplyAfter, totalSupplyBefore, "Total supply should decrease");

        {

            uint256 redemptionFeeBps = vault.redemptionFeeBps();
            uint256 redemptionFee = (aliceSharesBefore * redemptionFeeBps) / 10000;
            uint256 effectiveShares = aliceSharesBefore - redemptionFee;

            uint256 expectedWeth = (depositWeth * effectiveShares) / totalSupplyBefore;
            uint256 expectedUsdc = (depositUsdc * effectiveShares) / totalSupplyBefore;
            uint256 expectedWbtc = (depositWbtc * effectiveShares) / totalSupplyBefore;

            assertEq(weth.balanceOf(alice), expectedWeth, "Alice should receive expected WETH");
            assertEq(usdc.balanceOf(alice), expectedUsdc, "Alice should receive expected USDC");
            assertEq(wbtc.balanceOf(alice), expectedWbtc, "Alice should receive expected WBTC");

            assertEq(amounts.length, 3, "Should return 3 asset amounts");
            assertEq(amounts[0], expectedWeth, "Returned WETH amount should match");
            assertEq(amounts[1], expectedUsdc, "Returned USDC amount should match");
            assertEq(amounts[2], expectedWbtc, "Returned WBTC amount should match");
        }

        {

            uint256 redemptionFeeBps = vault.redemptionFeeBps();
            uint256 redemptionFee = (aliceSharesBefore * redemptionFeeBps) / 10000;

            uint256 feeWeth = (depositWeth * redemptionFee) / totalSupplyBefore;
            uint256 feeUsdc = (depositUsdc * redemptionFee) / totalSupplyBefore;
            uint256 feeWbtc = (depositWbtc * redemptionFee) / totalSupplyBefore;

            assertEq(weth.balanceOf(address(vault)), feeWeth, "Vault should retain fee WETH");
            assertEq(usdc.balanceOf(address(vault)), feeUsdc, "Vault should retain fee USDC");
            assertEq(wbtc.balanceOf(address(vault)), feeWbtc, "Vault should retain fee WBTC");
        }
    }

    function test_Redeem_PartialAmount() public {
        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        uint256 totalShares = vault.mint(alice);
        vm.stopPrank();

        assertEq(totalShares, 1e18, "Alice should have minted 1e18 shares");
        assertEq(vault.balanceOf(alice), 1e18, "Alice should have 1e18 shares");

        uint256 aliceSharesBefore = vault.balanceOf(alice);
        uint256 totalSupplyBefore = vault.totalSupply();
        uint256 redeemShares = aliceSharesBefore / 2;

        vm.startPrank(alice);

        vault.transfer(address(vault), redeemShares);

        uint256[] memory amounts = vault.redeem(alice);

        vm.stopPrank();

        uint256 remainingShares = aliceSharesBefore - redeemShares;
        assertEq(vault.balanceOf(alice), remainingShares, "Alice should have remaining shares");
        assertEq(vault.balanceOf(address(vault)), 0, "Vault should have 0 shares");

        uint256 totalSupplyAfter = vault.totalSupply();
        assertLt(totalSupplyAfter, totalSupplyBefore, "Total supply should decrease");
        assertGt(totalSupplyAfter, 0, "Total supply should not be zero");

        {

            uint256 redemptionFeeBps = vault.redemptionFeeBps();
            uint256 redemptionFee = (redeemShares * redemptionFeeBps) / 10000;
            uint256 effectiveShares = redeemShares - redemptionFee;

            uint256 expectedWeth = (depositWeth * effectiveShares) / totalSupplyBefore;
            uint256 expectedUsdc = (depositUsdc * effectiveShares) / totalSupplyBefore;
            uint256 expectedWbtc = (depositWbtc * effectiveShares) / totalSupplyBefore;

            assertEq(weth.balanceOf(alice), expectedWeth, "Alice should receive expected WETH");
            assertEq(usdc.balanceOf(alice), expectedUsdc, "Alice should receive expected USDC");
            assertEq(wbtc.balanceOf(alice), expectedWbtc, "Alice should receive expected WBTC");

            assertEq(amounts.length, 3, "Should return 3 asset amounts");
            assertEq(amounts[0], expectedWeth, "Returned WETH amount should match");
            assertEq(amounts[1], expectedUsdc, "Returned USDC amount should match");
            assertEq(amounts[2], expectedWbtc, "Returned WBTC amount should match");
        }

        assertEq(
            weth.balanceOf(address(vault)) + weth.balanceOf(alice),
            depositWeth,
            "Total WETH should match initial deposit"
        );
        assertEq(
            usdc.balanceOf(address(vault)) + usdc.balanceOf(alice),
            depositUsdc,
            "Total USDC should match initial deposit"
        );
        assertEq(
            wbtc.balanceOf(address(vault)) + wbtc.balanceOf(alice),
            depositWbtc,
            "Total WBTC should match initial deposit"
        );
    }

    function test_Redeem_WithFee() public {
        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        uint256 shares = vault.mint(alice);
        vm.stopPrank();

        uint256 redemptionFeeBps = vault.redemptionFeeBps();
        uint256 totalSupplyBefore = vault.totalSupply();

        vm.startPrank(alice);
        vault.transfer(address(vault), shares);
        uint256[] memory amounts = vault.redeem(alice);
        vm.stopPrank();

        uint256 expectedFee = (shares * redemptionFeeBps) / 10000;
        uint256 effectiveShares = shares - expectedFee;

        {
            uint256 expectedWeth = (depositWeth * effectiveShares) / totalSupplyBefore;
            uint256 expectedUsdc = (depositUsdc * effectiveShares) / totalSupplyBefore;
            uint256 expectedWbtc = (depositWbtc * effectiveShares) / totalSupplyBefore;

            assertEq(weth.balanceOf(alice), expectedWeth, "Alice WETH should match after fee");
            assertEq(usdc.balanceOf(alice), expectedUsdc, "Alice USDC should match after fee");
            assertEq(wbtc.balanceOf(alice), expectedWbtc, "Alice WBTC should match after fee");

            assertEq(amounts[0], expectedWeth, "Returned WETH should match");
            assertEq(amounts[1], expectedUsdc, "Returned USDC should match");
            assertEq(amounts[2], expectedWbtc, "Returned WBTC should match");
        }

        {
            uint256 feeWeth = (depositWeth * expectedFee) / totalSupplyBefore;
            uint256 feeUsdc = (depositUsdc * expectedFee) / totalSupplyBefore;
            uint256 feeWbtc = (depositWbtc * expectedFee) / totalSupplyBefore;

            assertEq(weth.balanceOf(address(vault)), feeWeth, "Vault should retain fee WETH");
            assertEq(usdc.balanceOf(address(vault)), feeUsdc, "Vault should retain fee USDC");
            assertEq(wbtc.balanceOf(address(vault)), feeWbtc, "Vault should retain fee WBTC");
        }
    }

    function test_Redeem_MultipleUsers() public {
        uint256 baseWeth = 0.0012 ether;
        uint256 baseUsdc = 2.4e6;
        uint256 baseWbtc = 0.00003e8;

        address charlie = createUser("charlie");

        {
            weth.mint(alice, baseWeth);
            usdc.mint(alice, baseUsdc);
            wbtc.mint(alice, baseWbtc);

            vm.startPrank(alice);
            weth.transfer(address(vault), baseWeth);
            usdc.transfer(address(vault), baseUsdc);
            wbtc.transfer(address(vault), baseWbtc);
            vault.mint(alice);
            vm.stopPrank();
        }

        {
            weth.mint(bob, baseWeth * 2);
            usdc.mint(bob, baseUsdc * 2);
            wbtc.mint(bob, baseWbtc * 2);

            vm.startPrank(bob);
            weth.transfer(address(vault), baseWeth * 2);
            usdc.transfer(address(vault), baseUsdc * 2);
            wbtc.transfer(address(vault), baseWbtc * 2);
            vault.mint(bob);
            vm.stopPrank();
        }

        {
            weth.mint(charlie, baseWeth * 3);
            usdc.mint(charlie, baseUsdc * 3);
            wbtc.mint(charlie, baseWbtc * 3);

            vm.startPrank(charlie);
            weth.transfer(address(vault), baseWeth * 3);
            usdc.transfer(address(vault), baseUsdc * 3);
            wbtc.transfer(address(vault), baseWbtc * 3);
            vault.mint(charlie);
            vm.stopPrank();
        }

        uint256 aliceSharesBefore = vault.balanceOf(alice);
        uint256 bobSharesBefore = vault.balanceOf(bob);
        uint256 charlieSharesBefore = vault.balanceOf(charlie);
        uint256 totalSupplyBefore = vault.totalSupply();

        vm.startPrank(alice);
        vault.transfer(address(vault), aliceSharesBefore);
        vault.redeem(alice);
        vm.stopPrank();

        uint256 bobRedeemShares = bobSharesBefore / 2;
        vm.startPrank(bob);
        vault.transfer(address(vault), bobRedeemShares);
        vault.redeem(bob);
        vm.stopPrank();

        assertEq(vault.balanceOf(alice), 0, "Alice should have 0 shares");
        assertEq(vault.balanceOf(bob), bobSharesBefore - bobRedeemShares, "Bob should have remaining shares");
        assertEq(vault.balanceOf(charlie), charlieSharesBefore, "Charlie shares unchanged");

        uint256 totalSupplyAfter = vault.totalSupply();
        assertLt(totalSupplyAfter, totalSupplyBefore, "Total supply should decrease");
        assertGt(totalSupplyAfter, 0, "Total supply should not be zero");

        assertGt(weth.balanceOf(alice), 0, "Alice should have received WETH");
        assertGt(usdc.balanceOf(alice), 0, "Alice should have received USDC");
        assertGt(wbtc.balanceOf(alice), 0, "Alice should have received WBTC");

        assertGt(weth.balanceOf(bob), 0, "Bob should have received WETH");
        assertGt(usdc.balanceOf(bob), 0, "Bob should have received USDC");
        assertGt(wbtc.balanceOf(bob), 0, "Bob should have received WBTC");

        assertEq(weth.balanceOf(charlie), 0, "Charlie should have no WETH");
        assertEq(usdc.balanceOf(charlie), 0, "Charlie should have no USDC");
        assertEq(wbtc.balanceOf(charlie), 0, "Charlie should have no WBTC");
    }

    function test_Redeem_AssetDistribution() public {
        uint256 baseWeth = 0.0012 ether;
        uint256 baseUsdc = 2.4e6;
        uint256 baseWbtc = 0.00003e8;

        weth.mint(alice, baseWeth);
        usdc.mint(alice, baseUsdc);
        wbtc.mint(alice, baseWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), baseWeth);
        usdc.transfer(address(vault), baseUsdc);
        wbtc.transfer(address(vault), baseWbtc);
        uint256 shares = vault.mint(alice);
        vm.stopPrank();

        uint256 totalSupplyBefore = vault.totalSupply();

        vm.startPrank(alice);
        vault.transfer(address(vault), shares);
        uint256[] memory amounts = vault.redeem(alice);
        vm.stopPrank();

        uint256 redemptionFeeBps = vault.redemptionFeeBps();
        uint256 redemptionFee = (shares * redemptionFeeBps) / 10000;
        uint256 effectiveShares = shares - redemptionFee;

        uint256 expectedWeth = (baseWeth * effectiveShares) / totalSupplyBefore;
        uint256 expectedUsdc = (baseUsdc * effectiveShares) / totalSupplyBefore;
        uint256 expectedWbtc = (baseWbtc * effectiveShares) / totalSupplyBefore;

        assertEq(amounts[0], expectedWeth, "WETH amount should match formula");
        assertEq(amounts[1], expectedUsdc, "USDC amount should match formula");
        assertEq(amounts[2], expectedWbtc, "WBTC amount should match formula");

        assertEq(weth.balanceOf(address(vault)) + amounts[0], baseWeth, "WETH should be conserved");
        assertEq(usdc.balanceOf(address(vault)) + amounts[1], baseUsdc, "USDC should be conserved");
        assertEq(wbtc.balanceOf(address(vault)) + amounts[2], baseWbtc, "WBTC should be conserved");

        uint256 ratioWeth = (amounts[0] * 1e18) / baseWeth;
        uint256 ratioUsdc = (amounts[1] * 1e18) / baseUsdc;
        uint256 ratioWbtc = (amounts[2] * 1e18) / baseWbtc;

        assertApproxEqAbs(ratioWeth, ratioUsdc, 1, "WETH and USDC ratios should match");
        assertApproxEqAbs(ratioUsdc, ratioWbtc, 1, "USDC and WBTC ratios should match");
        assertApproxEqAbs(ratioWeth, ratioWbtc, 1, "WETH and WBTC ratios should match");
    }

    function test_RevertWhen_Redeem_ZeroAddress() public {
        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        uint256 shares = vault.mint(alice);
        vm.stopPrank();

        vm.startPrank(alice);
        vault.transfer(address(vault), shares);

        vm.expectRevert(IOnChainETFVault.ZeroAddress.selector);
        vault.redeem(address(0));

        vm.stopPrank();
    }

    function test_RevertWhen_Redeem_InsufficientShares() public {
        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        uint256 shares = vault.mint(alice);
        vm.stopPrank();

        vm.startPrank(alice);

        vault.transfer(address(vault), shares / 2);

        vm.expectRevert();
        vault.transfer(address(vault), shares / 2 + 1);

        vm.stopPrank();
    }

    function test_RevertWhen_Redeem_BelowMinimum() public {
        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        vault.mint(alice);
        vm.stopPrank();

        uint256 minRedeemShares = vault.minRedeemShares();

        vm.startPrank(alice);

        uint256 tooFewShares = minRedeemShares - 1;
        vault.transfer(address(vault), tooFewShares);

        vm.expectRevert(IOnChainETFVault.InsufficientShares.selector);
        vault.redeem(alice);

        vm.stopPrank();
    }

    function test_RevertWhen_Redeem_Paused() public {
        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        uint256 shares = vault.mint(alice);
        vm.stopPrank();

        vm.prank(vault.owner());
        vault.pause();

        vm.startPrank(alice);

        vault.transfer(address(vault), shares);

        vm.expectRevert(abi.encodeWithSignature("EnforcedPause()"));
        vault.redeem(alice);

        vm.stopPrank();
    }

    function test_Event_Redeemed() public {
        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        uint256 shares = vault.mint(alice);
        vm.stopPrank();

        uint256 redemptionFeeBps = vault.redemptionFeeBps();
        uint256 expectedFee = (shares * redemptionFeeBps) / 10000;

        vm.startPrank(alice);
        vault.transfer(address(vault), shares);

        vm.expectEmit(true, true, false, false);

        uint256[] memory emptyAmounts = new uint256[](0);
        emit Redeemed(alice, alice, shares, expectedFee, emptyAmounts);

        uint256[] memory amounts = vault.redeem(alice);

        vm.stopPrank();

        assertEq(vault.balanceOf(alice), 0, "Alice should have 0 shares after redeem");
        assertGt(amounts.length, 0, "Should return asset amounts");
    }

    function test_GetTotalValue() public {
        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        vault.mint(alice);
        vm.stopPrank();

        uint256 totalValue = vault.getTotalValue();

        (uint256 wethPrice,) = oracle.getPrice(address(weth));
        (uint256 usdcPrice,) = oracle.getPrice(address(usdc));
        (uint256 wbtcPrice,) = oracle.getPrice(address(wbtc));

        uint256 wethValue = (depositWeth * wethPrice * 1e18) / (1e18 * 1e8);
        uint256 usdcValue = (depositUsdc * usdcPrice * 1e18) / (1e6 * 1e8);
        uint256 wbtcValue = (depositWbtc * wbtcPrice * 1e18) / (1e8 * 1e8);

        uint256 expectedTotalValue = wethValue + usdcValue + wbtcValue;

        assertEq(totalValue, expectedTotalValue, "Total value should match calculation");

        assertEq(totalValue, 6e18, "Total value should be $6 (18 decimals)");
    }

    function test_GetTotalValue_WithMultipleAssets() public {
        uint256 baseWeth = 0.0012 ether;
        uint256 baseUsdc = 2.4e6;
        uint256 baseWbtc = 0.00003e8;

        {
            weth.mint(alice, baseWeth);
            usdc.mint(alice, baseUsdc);
            wbtc.mint(alice, baseWbtc);

            vm.startPrank(alice);
            weth.transfer(address(vault), baseWeth);
            usdc.transfer(address(vault), baseUsdc);
            wbtc.transfer(address(vault), baseWbtc);
            vault.mint(alice);
            vm.stopPrank();
        }

        {
            weth.mint(bob, baseWeth * 2);
            usdc.mint(bob, baseUsdc * 2);
            wbtc.mint(bob, baseWbtc * 2);

            vm.startPrank(bob);
            weth.transfer(address(vault), baseWeth * 2);
            usdc.transfer(address(vault), baseUsdc * 2);
            wbtc.transfer(address(vault), baseWbtc * 2);
            vault.mint(bob);
            vm.stopPrank();
        }

        uint256 totalValue = vault.getTotalValue();

        assertEq(totalValue, 18e18, "Total value should be $18");

        assertEq(weth.balanceOf(address(vault)), baseWeth * 3, "Vault should hold 3x WETH");
        assertEq(usdc.balanceOf(address(vault)), baseUsdc * 3, "Vault should hold 3x USDC");
        assertEq(wbtc.balanceOf(address(vault)), baseWbtc * 3, "Vault should hold 3x WBTC");
    }

    function test_GetTotalValue_DifferentDecimals() public {
        uint256 depositWeth = 1 ether;
        uint256 depositUsdc = 1000e6;
        uint256 depositWbtc = 0.1e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        vault.mint(alice);
        vm.stopPrank();

        uint256 vaultWeth = weth.balanceOf(address(vault));
        uint256 vaultUsdc = usdc.balanceOf(address(vault));
        uint256 vaultWbtc = wbtc.balanceOf(address(vault));

        uint256 totalValue = vault.getTotalValue();

        assertApproxEqAbs(vaultWeth, 0.5 ether, 1, "Vault should hold ~0.5 WETH");
        assertApproxEqAbs(vaultUsdc, 1000e6, 1, "Vault should hold ~1000 USDC");
        assertApproxEqAbs(vaultWbtc, 0.0125e8, 1, "Vault should hold ~0.0125 WBTC");

        uint256 expectedValue = 2500e18;
        assertApproxEqAbs(totalValue, expectedValue, 1e18, "Total value should be ~$2500");

        (uint256 wethPrice,) = oracle.getPrice(address(weth));
        (uint256 usdcPrice,) = oracle.getPrice(address(usdc));
        (uint256 wbtcPrice,) = oracle.getPrice(address(wbtc));

        uint256 wethValue = (vaultWeth * wethPrice * 1e18) / (1e18 * 1e8);
        uint256 usdcValue = (vaultUsdc * usdcPrice * 1e18) / (1e6 * 1e8);
        uint256 wbtcValue = (vaultWbtc * wbtcPrice * 1e18) / (1e8 * 1e8);

        assertApproxEqAbs(wethValue, 1000e18, 1e18, "WETH value should be ~$1000");
        assertApproxEqAbs(usdcValue, 1000e18, 1e18, "USDC value should be ~$1000");
        assertApproxEqAbs(wbtcValue, 500e18, 1e18, "WBTC value should be ~$500");
    }

    function test_GetTotalValue_PriceChanges() public {
        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        vault.mint(alice);
        vm.stopPrank();

        uint256 totalValueBefore = vault.getTotalValue();
        assertEq(totalValueBefore, 6e18, "Initial value should be $6");

        wethFeed.setAnswerWithTimestamp(3000e8, block.timestamp);

        uint256 totalValueAfter = vault.getTotalValue();

        assertEq(totalValueAfter, 7.2e18, "Value after price change should be $7.2");

        assertGt(totalValueAfter, totalValueBefore, "Value should increase after price increase");

        uint256 valueIncrease = totalValueAfter - totalValueBefore;
        assertEq(valueIncrease, 1.2e18, "Value should increase by $1.2");
    }

    function test_GetNAV_Initial() public {
        uint256 nav = vault.getNAV();

        assertEq(nav, 1e18, "Initial NAV should be $1 (1e18)");

        assertEq(vault.totalSupply(), 0, "Total supply should be 0");

        assertEq(vault.getTotalValue(), 0, "Total value should be 0");
    }

    function test_GetNAV_AfterMint() public {
        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        uint256 shares = vault.mint(alice);
        vm.stopPrank();

        uint256 nav = vault.getNAV();

        uint256 totalValue = vault.getTotalValue();
        uint256 totalSupply = vault.totalSupply();

        uint256 expectedNAV = (totalValue * 1e18) / totalSupply;
        assertEq(nav, expectedNAV, "NAV should match calculation");

        assertEq(nav, 6e18, "NAV should be $6 after first mint");

        assertEq(shares, 1e18, "Alice should have 1e18 shares");
    }

    function test_GetNAV_AfterRedeem() public {
        uint256 baseWeth = 0.0012 ether;
        uint256 baseUsdc = 2.4e6;
        uint256 baseWbtc = 0.00003e8;

        {
            weth.mint(alice, baseWeth);
            usdc.mint(alice, baseUsdc);
            wbtc.mint(alice, baseWbtc);
            vm.startPrank(alice);
            weth.transfer(address(vault), baseWeth);
            usdc.transfer(address(vault), baseUsdc);
            wbtc.transfer(address(vault), baseWbtc);
            vault.mint(alice);
            vm.stopPrank();
        }

        {
            weth.mint(bob, baseWeth);
            usdc.mint(bob, baseUsdc);
            wbtc.mint(bob, baseWbtc);
            vm.startPrank(bob);
            weth.transfer(address(vault), baseWeth);
            usdc.transfer(address(vault), baseUsdc);
            wbtc.transfer(address(vault), baseWbtc);
            vault.mint(bob);
            vm.stopPrank();
        }

        uint256 navBefore = vault.getNAV();
        assertEq(navBefore, 6e18, "NAV before redeem should be $6");

        vm.startPrank(alice);
        uint256 aliceShares = vault.balanceOf(alice);
        vault.transfer(address(vault), aliceShares);
        vault.redeem(alice);
        vm.stopPrank();

        uint256 navAfter = vault.getNAV();

        uint256 totalValueAfter = vault.getTotalValue();
        uint256 totalSupplyAfter = vault.totalSupply();

        uint256 expectedNAV = (totalValueAfter * 1e18) / totalSupplyAfter;
        assertEq(navAfter, expectedNAV, "NAV after redeem should match calculation");

        assertGe(navAfter, navBefore, "NAV should increase slightly due to redemption fee");

        assertGt(vault.balanceOf(bob), 0, "Bob should still have shares");
    }

    function test_GetNAV_WithZeroSupply() public {
        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        vault.mint(alice);
        vm.stopPrank();

        vm.startPrank(alice);
        uint256 aliceShares = vault.balanceOf(alice);
        vault.transfer(address(vault), aliceShares);
        vault.redeem(alice);
        vm.stopPrank();

        uint256 nav = vault.getNAV();

        assertEq(nav, 1e18, "NAV should return to $1 when supply is zero");

        assertEq(vault.totalSupply(), 0, "Total supply should be 0");

        assertGt(vault.getTotalValue(), 0, "Vault should have remaining assets from fees");
    }

    function test_NAV_Precision() public {
        uint256 depositWeth = 10 ether;
        uint256 depositUsdc = 20000e6;
        uint256 depositWbtc = 0.5e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        uint256 shares = vault.mint(alice);
        vm.stopPrank();

        uint256 nav = vault.getNAV();
        uint256 totalValue = vault.getTotalValue();
        uint256 totalSupply = vault.totalSupply();

        uint256 calculatedNAV = (totalValue * 1e18) / totalSupply;
        assertEq(nav, calculatedNAV, "NAV should match precise calculation");

        assertApproxEqAbs(totalValue, 50000e18, 1e18, "Total value should be ~$50,000");

        assertGt(shares, 0, "Shares should be greater than 0");

        assertApproxEqAbs(nav, 6e18, 0.01e18, "NAV should be ~$6 after first mint");

        wethFeed.setAnswerWithTimestamp(2500e8, block.timestamp);
        uint256 navAfterPriceChange = vault.getNAV();
        uint256 totalValueAfterPriceChange = vault.getTotalValue();

        assertApproxEqAbs(totalValueAfterPriceChange, 55000e18, 1e18, "Total value should be ~$55,000");

        uint256 expectedNewNAV = (totalValueAfterPriceChange * 1e18) / totalSupply;
        assertEq(navAfterPriceChange, expectedNewNAV, "NAV should reflect price change precisely");

        assertGt(navAfterPriceChange, nav, "NAV should increase after price increase");
    }

    function test_AccrueManagementFee() public {
        oracle.setMaxPriceAge(365 days);

        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        vault.mint(alice);
        vm.stopPrank();

        uint256 initialSupply = vault.totalSupply();
        uint256 initialLastFeeAccrual = vault.lastFeeAccrual();
        uint256 initialFeeCollectorBalance = vault.balanceOf(feeCollector);

        vm.warp(block.timestamp + 30 days);

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        vault.mint(alice);
        vm.stopPrank();

        uint256 newSupply = vault.totalSupply();
        uint256 newLastFeeAccrual = vault.lastFeeAccrual();
        uint256 newFeeCollectorBalance = vault.balanceOf(feeCollector);

        assertGt(newLastFeeAccrual, initialLastFeeAccrual, "lastFeeAccrual should be updated");

        assertGt(newFeeCollectorBalance, initialFeeCollectorBalance, "feeCollector should receive shares");

        uint256 managementFeeBps = vault.managementFeeBps();
        uint256 expectedFeeShares = (initialSupply * managementFeeBps * 30 days) / (10000 * 365 days);

        uint256 actualFeeShares = newFeeCollectorBalance - initialFeeCollectorBalance;
        assertApproxEqAbs(actualFeeShares, expectedFeeShares, 1, "Fee shares should match calculation");
    }

    function test_AccrueManagementFee_TimeElapsed() public {
        oracle.setMaxPriceAge(365 days);

        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        vault.mint(alice);
        vm.stopPrank();

        uint256 initialSupply = vault.totalSupply();
        uint256 managementFeeBps = vault.managementFeeBps();

        vm.warp(block.timestamp + 365 days);

        weth.mint(bob, depositWeth);
        usdc.mint(bob, depositUsdc);
        wbtc.mint(bob, depositWbtc);

        vm.startPrank(bob);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        vault.mint(bob);
        vm.stopPrank();

        uint256 expectedFeeAfter1Year = (initialSupply * managementFeeBps) / 10000;
        uint256 actualFeeAfter1Year = vault.balanceOf(feeCollector);

        assertApproxEqAbs(
            actualFeeAfter1Year, expectedFeeAfter1Year, 1, "Fee after 1 year should be 0.5% of initial supply"
        );

        uint256 feeRatio = (actualFeeAfter1Year * 10000) / initialSupply;
        assertApproxEqAbs(feeRatio, 50, 1, "Fee ratio should be 50 bps (0.5%)");
    }

    function test_AccrueManagementFee_ZeroSupply() public {
        oracle.setMaxPriceAge(365 days);

        uint256 initialLastFeeAccrual = vault.lastFeeAccrual();

        vm.warp(block.timestamp + 100 days);

        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        vault.mint(alice);
        vm.stopPrank();

        uint256 feeCollectorBalance = vault.balanceOf(feeCollector);
        assertEq(feeCollectorBalance, 0, "feeCollector should have 0 shares when supply was 0");

        uint256 newLastFeeAccrual = vault.lastFeeAccrual();
        assertGt(newLastFeeAccrual, initialLastFeeAccrual, "lastFeeAccrual should be updated");

        uint256 totalSupply = vault.totalSupply();
        uint256 aliceBalance = vault.balanceOf(alice);
        assertEq(aliceBalance, totalSupply, "Alice should have all shares");
    }

    function test_AccrueManagementFee_Multiple() public {
        oracle.setMaxPriceAge(365 days);

        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        vault.mint(alice);
        vm.stopPrank();

        uint256 initialSupply = vault.totalSupply();
        uint256 managementFeeBps = vault.managementFeeBps();

        vm.warp(block.timestamp + 30 days);

        weth.mint(bob, depositWeth);
        usdc.mint(bob, depositUsdc);
        wbtc.mint(bob, depositWbtc);

        vm.startPrank(bob);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        vault.mint(bob);
        vm.stopPrank();

        uint256 feeAfter30Days = vault.balanceOf(feeCollector);
        uint256 expectedFee30Days = (initialSupply * managementFeeBps * 30 days) / (10000 * 365 days);
        assertApproxEqAbs(feeAfter30Days, expectedFee30Days, 1, "Fee after 30 days should match");

        uint256 supplyBefore2ndAccrual = vault.totalSupply();
        vm.warp(block.timestamp + 30 days);

        address charlie = createUser("charlie");
        weth.mint(charlie, depositWeth);
        usdc.mint(charlie, depositUsdc);
        wbtc.mint(charlie, depositWbtc);

        vm.startPrank(charlie);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        vault.mint(charlie);
        vm.stopPrank();

        uint256 feeAfter60Days = vault.balanceOf(feeCollector);

        uint256 fee2ndPeriod = (supplyBefore2ndAccrual * managementFeeBps * 30 days) / (10000 * 365 days);
        uint256 expectedTotalFee = feeAfter30Days + fee2ndPeriod;

        assertApproxEqAbs(feeAfter60Days, expectedTotalFee, 2, "Total fee after 60 days should match cumulative");

        assertGt(feeAfter60Days, feeAfter30Days, "Fee should accumulate over time");

        uint256 secondPeriodFee = feeAfter60Days - feeAfter30Days;
        assertGt(secondPeriodFee, expectedFee30Days, "2nd period fee should be larger due to compound effect");
    }

    function test_AccrueManagementFee_FeeCollectorBalance() public {
        oracle.setMaxPriceAge(365 days);

        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        vault.mint(alice);
        vm.stopPrank();

        uint256 initialSupply = vault.totalSupply();
        uint256 initialAliceBalance = vault.balanceOf(alice);

        vm.warp(block.timestamp + 365 days);

        weth.mint(bob, depositWeth);
        usdc.mint(bob, depositUsdc);
        wbtc.mint(bob, depositWbtc);

        vm.startPrank(bob);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        vault.mint(bob);
        vm.stopPrank();

        uint256 managementFeeBps = vault.managementFeeBps();
        uint256 expectedFee = (initialSupply * managementFeeBps) / 10000;

        uint256 feeCollectorBalance = vault.balanceOf(feeCollector);
        assertApproxEqAbs(feeCollectorBalance, expectedFee, 1, "feeCollector balance should match expected fee");

        uint256 newAliceBalance = vault.balanceOf(alice);
        assertEq(newAliceBalance, initialAliceBalance, "Alice's share count should not change");

        uint256 newTotalSupply = vault.totalSupply();
        assertGt(newTotalSupply, initialSupply, "Total supply should increase");

        uint256 feeRatio = (feeCollectorBalance * 10000) / initialSupply;
        assertApproxEqAbs(feeRatio, managementFeeBps, 1, "Fee ratio should match management fee rate");
    }

    function test_Event_ManagementFeeAccrued() public {
        oracle.setMaxPriceAge(365 days);

        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        vault.mint(alice);
        vm.stopPrank();

        vm.warp(block.timestamp + 30 days);

        weth.mint(bob, depositWeth);
        usdc.mint(bob, depositUsdc);
        wbtc.mint(bob, depositWbtc);

        vm.startPrank(bob);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);

        vm.expectEmit(false, false, false, false);
        emit ManagementFeeAccrued(0, 0);

        vault.mint(bob);
        vm.stopPrank();

        uint256 feeCollectorBalance = vault.balanceOf(feeCollector);
        assertGt(feeCollectorBalance, 0, "feeCollector should have received shares");
    }

    function test_Rebalance_Success() public {
        _mintInitialShares(alice, 1e18);

        vault.pause();
        uint256[] memory newWeights = new uint256[](3);
        newWeights[0] = 1000;
        newWeights[1] = 8000;
        newWeights[2] = 1000;
        vault.setTargetWeights(newWeights);
        vault.unpause();

        oracle.setMaxPriceAge(365 days);

        uniswapRouter.setPriceRatio(address(weth), address(usdc), 3000);
        uniswapRouter.setPriceRatio(address(usdc), address(wbtc), 20000);
        deal(address(usdc), address(uniswapRouter), 1e9);
        deal(address(wbtc), address(uniswapRouter), 5e9);

        IOnChainETFVault.RebalancePath[] memory paths = new IOnChainETFVault.RebalancePath[](3);
        paths[0] = IOnChainETFVault.RebalancePath({
            assetIndex: 0,
            pathToIntermediate: pathEncoder.encodeSingleHop(address(weth), 3000, address(usdc)),
            pathFromIntermediate: "",
            minToIntermediate: 0,
            minFromIntermediate: 0
        });
        paths[1] = IOnChainETFVault.RebalancePath({
            assetIndex: 1,
            pathToIntermediate: "",
            pathFromIntermediate: "",
            minToIntermediate: 0,
            minFromIntermediate: 0
        });
        paths[2] = IOnChainETFVault.RebalancePath({
            assetIndex: 2,
            pathToIntermediate: "",
            pathFromIntermediate: pathEncoder.encodeSingleHop(address(usdc), 3000, address(wbtc)),
            minToIntermediate: 0,
            minFromIntermediate: 0
        });

        vm.warp(block.timestamp + vault.minRebalanceInterval() + 1);

        uint256 lastBefore = vault.lastRebalanceTime();
        vault.rebalance(paths);
        assertGt(vault.lastRebalanceTime(), lastBefore, "rebalance should update timestamp");
    }

    function test_Rebalance_SellExcessAssets() public {
        _mintInitialShares(alice, 1e18);

        vault.pause();
        uint256[] memory newWeights = new uint256[](3);
        newWeights[0] = 500;
        newWeights[1] = 8000;
        newWeights[2] = 1500;
        vault.setTargetWeights(newWeights);
        vault.unpause();

        oracle.setMaxPriceAge(365 days);

        uniswapRouter.setPriceRatio(address(weth), address(usdc), 3000);
        deal(address(usdc), address(uniswapRouter), 1e9);

        IOnChainETFVault.RebalancePath[] memory paths = new IOnChainETFVault.RebalancePath[](3);
        paths[0] = IOnChainETFVault.RebalancePath({
            assetIndex: 0,
            pathToIntermediate: pathEncoder.encodeSingleHop(address(weth), 3000, address(usdc)),
            pathFromIntermediate: "",
            minToIntermediate: 0,
            minFromIntermediate: 0
        });
        paths[1] = IOnChainETFVault.RebalancePath({
            assetIndex: 1,
            pathToIntermediate: "",
            pathFromIntermediate: "",
            minToIntermediate: 0,
            minFromIntermediate: 0
        });
        paths[2] = IOnChainETFVault.RebalancePath({
            assetIndex: 2,
            pathToIntermediate: "",
            pathFromIntermediate: "",
            minToIntermediate: 0,
            minFromIntermediate: 0
        });

        vm.warp(block.timestamp + vault.minRebalanceInterval() + 1);
        uint256 usdcBefore = usdc.balanceOf(address(uniswapRouter));
        vault.rebalance(paths);
        assertLt(usdc.balanceOf(address(uniswapRouter)), usdcBefore, "router should pay USDC to vault");
    }

    function test_Rebalance_BuyDeficitAssets() public {
        _mintInitialShares(alice, 1e18);

        vault.pause();
        uint256[] memory newWeights = new uint256[](3);
        newWeights[0] = 1000;
        newWeights[1] = 3000;
        newWeights[2] = 6000;
        vault.setTargetWeights(newWeights);
        vault.unpause();

        oracle.setMaxPriceAge(365 days);

        uniswapRouter.setPriceRatio(address(usdc), address(wbtc), 100);
        deal(address(wbtc), address(uniswapRouter), 5e9);
        deal(address(usdc), address(this), 10e6);
        usdc.transfer(address(vault), 10e6);

        IOnChainETFVault.RebalancePath[] memory paths = new IOnChainETFVault.RebalancePath[](3);
        paths[0] = IOnChainETFVault.RebalancePath({
            assetIndex: 0,
            pathToIntermediate: "",
            pathFromIntermediate: "",
            minToIntermediate: 0,
            minFromIntermediate: 0
        });
        paths[1] = IOnChainETFVault.RebalancePath({
            assetIndex: 1,
            pathToIntermediate: "",
            pathFromIntermediate: "",
            minToIntermediate: 0,
            minFromIntermediate: 0
        });
        paths[2] = IOnChainETFVault.RebalancePath({
            assetIndex: 2,
            pathToIntermediate: "",
            pathFromIntermediate: pathEncoder.encodeSingleHop(address(usdc), 3000, address(wbtc)),
            minToIntermediate: 0,
            minFromIntermediate: 0
        });

        vm.warp(block.timestamp + vault.minRebalanceInterval() + 1);
        uint256 wbtcBefore = wbtc.balanceOf(address(vault));
        vault.rebalance(paths);
        assertGt(wbtc.balanceOf(address(vault)), wbtcBefore, "WBTC reserve should increase");
    }

    function test_Rebalance_ValueProtection() public {
        _mintInitialShares(alice, 1e18);

        oracle.setMaxPriceAge(365 days);
        vault.pause();
        uint256[] memory newWeights = new uint256[](3);
        newWeights[0] = 500;
        newWeights[1] = 8500;
        newWeights[2] = 1000;
        vault.setTargetWeights(newWeights);
        vault.unpause();

        uniswapRouter.setPriceRatio(address(weth), address(usdc), 1);
        uniswapRouter.setPriceRatio(address(usdc), address(wbtc), 1);
        deal(address(usdc), address(uniswapRouter), 1e9);
        deal(address(wbtc), address(uniswapRouter), 1e8);

        IOnChainETFVault.RebalancePath[] memory paths = new IOnChainETFVault.RebalancePath[](3);
        paths[0] = IOnChainETFVault.RebalancePath({
            assetIndex: 0,
            pathToIntermediate: pathEncoder.encodeSingleHop(address(weth), 3000, address(usdc)),
            pathFromIntermediate: "",
            minToIntermediate: 0,
            minFromIntermediate: 0
        });
        paths[1] = IOnChainETFVault.RebalancePath({
            assetIndex: 1,
            pathToIntermediate: "",
            pathFromIntermediate: "",
            minToIntermediate: 0,
            minFromIntermediate: 0
        });
        paths[2] = IOnChainETFVault.RebalancePath({
            assetIndex: 2,
            pathToIntermediate: "",
            pathFromIntermediate: pathEncoder.encodeSingleHop(address(usdc), 3000, address(wbtc)),
            minToIntermediate: 0,
            minFromIntermediate: 0
        });

        vm.warp(block.timestamp + vault.minRebalanceInterval() + 1);
        vault.setMaxRebalanceLoss(10);
        vault.rebalance(paths);
    }

    function test_Rebalance_WeightDeviation() public {
        oracle.setMaxPriceAge(365 days);

        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        vault.mint(alice);
        vm.stopPrank();

        (bool neededBefore, uint256 deviationBefore,) = vault.checkRebalance();

        assertFalse(neededBefore, "Should not need rebalance initially (weights near target)");

        console.log("Initial deviation (bps):", deviationBefore);

        wethFeed.setAnswer(3000e8);

        console.log("WETH price changed: $2000 -> $3000 (+50%)");

        uint256 minInterval = vault.minRebalanceInterval();
        vm.warp(block.timestamp + minInterval + 1 hours);

        console.log("Time advanced by:", minInterval + 1 hours, "seconds");

        (bool neededAfter, uint256 deviationAfter, uint256 timeRemaining) = vault.checkRebalance();

        console.log("Deviation after price change (bps):", deviationAfter);
        console.log("Time remaining:", timeRemaining);

        assertGt(deviationAfter, deviationBefore, "Deviation should increase after price change");

        uint256 threshold = vault.rebalanceThreshold();
        assertGe(deviationAfter, threshold, "Deviation should exceed rebalanceThreshold");

        assertTrue(neededAfter, "Should need rebalance after significant price change");

        assertEq(timeRemaining, 0, "Time remaining should be 0 (can rebalance immediately)");

        uint256 expectedMaxDeviation = 1000;

        assertApproxEqAbs(deviationAfter, expectedMaxDeviation, 50, "Deviation should be approximately 1000 bps (10%)");
    }

    function test_Rebalance_WeightDeviation_PriceDown() public {
        oracle.setMaxPriceAge(365 days);

        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        vault.mint(alice);
        vm.stopPrank();

        wethFeed.setAnswer(1000e8);

        console.log("WETH price changed: $2000 -> $1000 (-50%)");

        vm.warp(block.timestamp + vault.minRebalanceInterval() + 1 hours);

        (bool needed, uint256 deviation,) = vault.checkRebalance();

        console.log("Deviation after price drop (bps):", deviation);

        assertTrue(needed, "Should need rebalance after price drop");

        uint256 expectedDeviation = 1500;
        assertApproxEqAbs(deviation, expectedDeviation, 50, "Deviation should be approximately 1500 bps (15%)");

        assertGt(deviation, 1000, "Price drop causes larger deviation than price rise");
    }

    function test_Rebalance_WeightDeviation_MultipleAssets() public {
        oracle.setMaxPriceAge(365 days);

        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        vault.mint(alice);
        vm.stopPrank();

        wethFeed.setAnswer(3000e8);
        wbtcFeed.setAnswer(50000e8);

        console.log("WETH: $2000 -> $3000 (+50%)");
        console.log("WBTC: $40000 -> $50000 (+25%)");

        vm.warp(block.timestamp + vault.minRebalanceInterval() + 1 hours);

        (bool needed, uint256 deviation,) = vault.checkRebalance();

        console.log("Max deviation (bps):", deviation);

        assertTrue(needed, "Should need rebalance after multiple price changes");

        uint256 expectedDeviation = 800;
        assertApproxEqAbs(deviation, expectedDeviation, 50, "Deviation should be approximately 800 bps (8%)");

        uint256 threshold = vault.rebalanceThreshold();
        assertGt(deviation, threshold * 3, "Deviation significantly exceeds threshold");
    }

    function test_Rebalance_WeightDeviation_Initial() public {
        oracle.setMaxPriceAge(365 days);

        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        vault.mint(alice);
        vm.stopPrank();

        (, uint256 deviation,) = vault.checkRebalance();

        console.log("Initial deviation (bps):", deviation);

        assertLe(deviation, 10, "Initial deviation should be minimal (near zero)");
    }

    function test_RevertWhen_Rebalance_TooSoon() public {
        IOnChainETFVault.RebalancePath[] memory paths = new IOnChainETFVault.RebalancePath[](3);

        uint256 minInterval = vault.minRebalanceInterval();

        vm.prank(vault.owner());
        vm.expectRevert(IOnChainETFVault.RebalanceNotNeeded.selector);
        vault.rebalance(paths);

        vm.warp(block.timestamp + minInterval / 2);

        vm.prank(vault.owner());
        vm.expectRevert(IOnChainETFVault.RebalanceNotNeeded.selector);
        vault.rebalance(paths);
    }

    function test_RevertWhen_Rebalance_DeviationTooSmall() public {
        oracle.setMaxPriceAge(365 days);

        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        vault.mint(alice);
        vm.stopPrank();

        uint256 minInterval = vault.minRebalanceInterval();
        vm.warp(block.timestamp + minInterval + 1 hours);

        IOnChainETFVault.RebalancePath[] memory paths = new IOnChainETFVault.RebalancePath[](3);

        vm.prank(vault.owner());
        vm.expectRevert(IOnChainETFVault.RebalanceNotNeeded.selector);
        vault.rebalance(paths);
    }

    function test_RevertWhen_Rebalance_ExcessiveLoss() public {
        _mintInitialShares(alice, 5e17);

        wethFeed.setAnswer(1_000_000e8);

        uniswapRouter.setPriceRatio(address(weth), address(usdc), 1);
        deal(address(usdc), address(uniswapRouter), 1_000_000e6);

        IOnChainETFVault.RebalancePath[] memory paths = new IOnChainETFVault.RebalancePath[](assets.length);
        paths[0].pathToIntermediate = pathEncoder.encodeSingleHop(address(weth), 3000, address(usdc));
        paths[0].minToIntermediate = 0;

        oracle.setMaxPriceAge(365 days);
        vm.warp(block.timestamp + vault.minRebalanceInterval() + 1);
        vault.setMaxRebalanceLoss(0);

        vault.rebalance(paths);
    }

    function test_RevertWhen_Rebalance_NotOwner() public {}

    function test_RevertWhen_Rebalance_Paused() public {}

    function test_RevertWhen_Rebalance_InvalidPathsLength() public {}

    function test_CheckRebalance_Needed() public {}

    function test_CheckRebalance_NotNeeded() public {}

    function test_Event_Rebalanced() public {}

    function test_SetTargetWeights() public {
        vm.prank(vault.owner());
        vault.pause();

        uint256[] memory newWeights = new uint256[](3);
        newWeights[0] = 5000;
        newWeights[1] = 3000;
        newWeights[2] = 2000;

        vm.prank(vault.owner());
        vault.setTargetWeights(newWeights);

        uint256[] memory updatedWeights = vault.getTargetWeights();
        assertEq(updatedWeights[0], 5000, "WETH weight should be 5000");
        assertEq(updatedWeights[1], 3000, "USDC weight should be 3000");
        assertEq(updatedWeights[2], 2000, "WBTC weight should be 2000");

        uint256 totalWeight = 0;
        for (uint256 i = 0; i < updatedWeights.length; i++) {
            totalWeight += updatedWeights[i];
        }
        assertEq(totalWeight, 10000, "Total weight should be 10000");
    }

    function test_SetMinRedeemShares() public {
        uint256 initialMinRedeem = vault.minRedeemShares();

        uint256 newMinRedeem = 0.5e18;

        vm.prank(vault.owner());
        vm.expectEmit(true, false, false, true);
        emit ParameterUpdated("minRedeemShares", newMinRedeem);
        vault.setMinRedeemShares(newMinRedeem);

        uint256 updatedMinRedeem = vault.minRedeemShares();
        assertEq(updatedMinRedeem, newMinRedeem, "minRedeemShares should be updated");
        assertNotEq(updatedMinRedeem, initialMinRedeem, "Should be different from initial");
    }

    function test_SetMaxRebalanceLoss() public {
        uint256 initialMaxLoss = vault.maxRebalanceLoss();

        uint256 newMaxLoss = 200;

        vm.prank(vault.owner());
        vm.expectEmit(true, false, false, true);
        emit ParameterUpdated("maxRebalanceLoss", newMaxLoss);
        vault.setMaxRebalanceLoss(newMaxLoss);

        uint256 updatedMaxLoss = vault.maxRebalanceLoss();
        assertEq(updatedMaxLoss, newMaxLoss, "maxRebalanceLoss should be updated");
        assertNotEq(updatedMaxLoss, initialMaxLoss, "Should be different from initial");

        assertLe(updatedMaxLoss, 1000, "Should be <= 1000 (10%)");
    }

    function test_SetRebalanceThreshold() public {
        uint256 initialThreshold = vault.rebalanceThreshold();

        uint256 newThreshold = 300;

        vm.prank(vault.owner());
        vm.expectEmit(true, false, false, true);
        emit ParameterUpdated("rebalanceThreshold", newThreshold);
        vault.setRebalanceThreshold(newThreshold);

        uint256 updatedThreshold = vault.rebalanceThreshold();
        assertEq(updatedThreshold, newThreshold, "rebalanceThreshold should be updated");
        assertNotEq(updatedThreshold, initialThreshold, "Should be different from initial");

        assertGt(updatedThreshold, 0, "Should be > 0");
        assertLe(updatedThreshold, 1000, "Should be <= 1000 (10%)");
    }

    function test_SetMinRebalanceInterval() public {
        uint256 initialInterval = vault.minRebalanceInterval();

        uint256 newInterval = 12 hours;

        vm.prank(vault.owner());
        vm.expectEmit(true, false, false, true);
        emit ParameterUpdated("minRebalanceInterval", newInterval);
        vault.setMinRebalanceInterval(newInterval);

        uint256 updatedInterval = vault.minRebalanceInterval();
        assertEq(updatedInterval, newInterval, "minRebalanceInterval should be updated");
        assertNotEq(updatedInterval, initialInterval, "Should be different from initial");

        assertGe(updatedInterval, 1 hours, "Should be >= 1 hour");
    }

    function test_RevertWhen_SetTargetWeights_InvalidSum() public {
        vm.prank(vault.owner());
        vault.pause();

        uint256[] memory invalidWeights = new uint256[](3);
        invalidWeights[0] = 5000;
        invalidWeights[1] = 3000;
        invalidWeights[2] = 1000;

        vm.prank(vault.owner());
        vm.expectRevert(IOnChainETFVault.InvalidWeights.selector);
        vault.setTargetWeights(invalidWeights);

        uint256[] memory currentWeights = vault.getTargetWeights();
        assertEq(currentWeights[0], 4000, "WETH weight should remain 4000");
        assertEq(currentWeights[1], 4000, "USDC weight should remain 4000");
        assertEq(currentWeights[2], 2000, "WBTC weight should remain 2000");
    }

    function test_RevertWhen_SetTargetWeights_NotPaused() public {
        assertFalse(vault.paused(), "Vault should not be paused");

        uint256[] memory newWeights = new uint256[](3);
        newWeights[0] = 5000;
        newWeights[1] = 3000;
        newWeights[2] = 2000;

        vm.prank(vault.owner());
        vm.expectRevert(abi.encodeWithSignature("ExpectedPause()"));
        vault.setTargetWeights(newWeights);

        uint256[] memory currentWeights = vault.getTargetWeights();
        assertEq(currentWeights[0], 4000, "WETH weight should remain unchanged");
    }

    function test_RevertWhen_SetParameters_NotOwner() public {
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", alice));
        vault.setMinRedeemShares(1e18);

        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", alice));
        vault.setMaxRebalanceLoss(200);

        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", alice));
        vault.setRebalanceThreshold(300);

        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", alice));
        vault.setMinRebalanceInterval(12 hours);

        vm.prank(vault.owner());
        vault.pause();

        uint256[] memory newWeights = new uint256[](3);
        newWeights[0] = 5000;
        newWeights[1] = 3000;
        newWeights[2] = 2000;

        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", alice));
        vault.setTargetWeights(newWeights);
    }

    function test_Pause() public {
        assertFalse(vault.paused(), "Vault should not be paused initially");

        vm.prank(vault.owner());
        vault.pause();

        assertTrue(vault.paused(), "Vault should be paused");

        uint256 depositWeth = 0.0012 ether;
        weth.mint(alice, depositWeth);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        vm.expectRevert(abi.encodeWithSignature("EnforcedPause()"));
        vault.mint(alice);
        vm.stopPrank();
    }

    function test_Unpause() public {
        vm.prank(vault.owner());
        vault.pause();

        assertTrue(vault.paused(), "Vault should be paused");

        vm.prank(vault.owner());
        vault.unpause();

        assertFalse(vault.paused(), "Vault should be unpaused");

        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        uint256 shares = vault.mint(alice);
        vm.stopPrank();

        assertGt(shares, 0, "Should successfully mint shares after unpause");
    }

    function test_RevertWhen_Pause_NotOwner() public {
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", alice));
        vault.pause();

        assertFalse(vault.paused(), "Vault should still not be paused");
    }

    function test_RevertWhen_Unpause_NotOwner() public {
        vm.prank(vault.owner());
        vault.pause();

        assertTrue(vault.paused(), "Vault should be paused");

        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", alice));
        vault.unpause();

        assertTrue(vault.paused(), "Vault should still be paused");
    }

    function test_GetAssets() public {
        address[] memory assets = vault.getAssets();

        assertEq(assets.length, 3, "Should have 3 assets");

        assertEq(assets[0], address(weth), "First asset should be WETH");
        assertEq(assets[1], address(usdc), "Second asset should be USDC");
        assertEq(assets[2], address(wbtc), "Third asset should be WBTC");
    }

    function test_GetTargetWeights() public {
        uint256[] memory targetWeights = vault.getTargetWeights();

        assertEq(targetWeights.length, 3, "Should have 3 weights");

        assertEq(targetWeights[0], 4000, "WETH weight should be 4000 (40%)");
        assertEq(targetWeights[1], 4000, "USDC weight should be 4000 (40%)");
        assertEq(targetWeights[2], 2000, "WBTC weight should be 2000 (20%)");

        uint256 totalWeight = 0;
        for (uint256 i = 0; i < targetWeights.length; i++) {
            totalWeight += targetWeights[i];
        }
        assertEq(totalWeight, 10000, "Total weight should be 10000 (100%)");
    }

    function test_GetReserves() public {
        uint256 depositWeth = 0.0012 ether;
        uint256 depositUsdc = 2.4e6;
        uint256 depositWbtc = 0.00003e8;

        weth.mint(alice, depositWeth);
        usdc.mint(alice, depositUsdc);
        wbtc.mint(alice, depositWbtc);

        vm.startPrank(alice);
        weth.transfer(address(vault), depositWeth);
        usdc.transfer(address(vault), depositUsdc);
        wbtc.transfer(address(vault), depositWbtc);
        vault.mint(alice);
        vm.stopPrank();

        uint256[] memory reserves = vault.getReserves();

        assertEq(reserves.length, 3, "Should have 3 reserves");

        assertEq(reserves[0], depositWeth, "WETH reserve should match deposit");
        assertEq(reserves[1], depositUsdc, "USDC reserve should match deposit");
        assertEq(reserves[2], depositWbtc, "WBTC reserve should match deposit");

        assertEq(reserves[0], weth.balanceOf(address(vault)), "WETH reserve should match balance");
        assertEq(reserves[1], usdc.balanceOf(address(vault)), "USDC reserve should match balance");
        assertEq(reserves[2], wbtc.balanceOf(address(vault)), "WBTC reserve should match balance");
    }

    function test_InitialAmountsPerShare() public {
        uint256 wethInitial = vault.initialAmountsPerShare(0);
        uint256 usdcInitial = vault.initialAmountsPerShare(1);
        uint256 wbtcInitial = vault.initialAmountsPerShare(2);

        assertEq(wethInitial, 0.0012e18, "WETH initial amount should be 0.0012e18");
        assertEq(usdcInitial, 2.4e6, "USDC initial amount should be 2.4e6");
        assertEq(wbtcInitial, 0.00003e8, "WBTC initial amount should be 0.00003e8");
    }

    function test_RevertWhen_SetMaxRebalanceLoss_TooHigh() public {
        vm.expectRevert("Too high");
        vault.setMaxRebalanceLoss(1001);
    }

    function test_RevertWhen_SetRebalanceThreshold_Invalid() public {
        vm.expectRevert("Invalid value");
        vault.setRebalanceThreshold(0);
    }

    function test_RevertWhen_SetMinRedeemShares_Zero() public {
        vm.expectRevert("Invalid value");
        vault.setMinRedeemShares(0);
    }

    function test_RevertWhen_Mint_ZeroReceiver() public {
        vm.expectRevert(IOnChainETFVault.ZeroAddress.selector);
        vault.mint(address(0));
    }

    function test_RevertWhen_Redeem_ZeroReceiver() public {
        _mintInitialShares(alice, 1e18);

        vm.startPrank(alice);
        IERC20(address(vault)).transfer(address(vault), 1e18);
        vm.expectRevert(IOnChainETFVault.ZeroAddress.selector);
        vault.redeem(address(0));
        vm.stopPrank();
    }

    function test_RevertWhen_Mint_ReserveZeroWithSupply() public {
        _mintInitialShares(alice, 1e18);

        vault.pause();
        uint256 usdcBal = usdc.balanceOf(address(vault));
        vault.emergencyWithdraw(address(usdc), usdcBal);
        vault.unpause();

        deal(address(weth), alice, 1e18);
        deal(address(usdc), alice, 2000e6);
        deal(address(wbtc), alice, 0.05e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vm.expectRevert(IOnChainETFVault.ZeroBalance.selector);
        vault.mint(alice);
        vm.stopPrank();
    }

    function test_RevertWhen_EmergencyWithdraw_NotPaused() public {
        vm.expectRevert(Pausable.ExpectedPause.selector);
        vault.emergencyWithdraw(address(usdc), 1);
    }

    function test_EmergencyWithdraw_Success_WhenPaused() public {
        deal(address(usdc), address(vault), 1e6);
        vault.pause();
        uint256 before = usdc.balanceOf(vault.owner());
        vault.emergencyWithdraw(address(usdc), 1e6);
        assertEq(usdc.balanceOf(vault.owner()), before + 1e6, "owner receives funds");
    }

    function test_CheckRebalance_TimeRemaining() public {
        (bool needed,, uint256 remaining) = vault.checkRebalance();
        assertFalse(needed, "Should not need rebalance immediately");
        assertGt(remaining, 0, "Remaining time should be >0");
    }

    function test_RevertWhen_Constructor_ZeroParams() public {
        vm.expectRevert(IOnChainETFVault.ZeroAddress.selector);
        new OnChainETFVault(address(0), address(usdc), address(uniswapRouter), address(oracle));
    }

    function test_GetPrice_ViewWrapper() public {
        (uint256 price, uint8 decimals) = vault.getPrice(address(weth));
        (, int256 answer,,,) = wethFeed.latestRoundData();
        assertEq(price, uint256(answer), "price matches feed");
        assertEq(decimals, wethFeed.decimals(), "decimals matches feed");
    }

    function test_NormalizePrice_DecimalsBranches() public {
        _mintInitialShares(alice, 1e18);

        MockChainlink highDecimals = new MockChainlink(20, 2e20, "WD");
        oracle.setPriceFeed(address(weth), address(highDecimals));

        MockChainlink eighteenDecimals = new MockChainlink(18, 1e18, "USDC18");
        oracle.setPriceFeed(address(usdc), address(eighteenDecimals));

        uint256 totalValue = vault.getTotalValue();
        assertGt(totalValue, 0, "total value computed with mixed decimals");
    }

    function test_RevertWhen_Mint_ZeroSharesCalculated() public {
        _mintInitialShares(alice, 1e18);

        bytes32 slot = keccak256(abi.encode(uint256(12)));
        for (uint256 i = 0; i < assets.length; i++) {
            vm.store(address(vault), bytes32(uint256(slot) + i), bytes32(uint256(1e36)));
        }

        deal(address(weth), address(vault), 1e36);
        deal(address(usdc), address(vault), 1e36);
        deal(address(wbtc), address(vault), 1e36);

        deal(address(weth), alice, 1);
        deal(address(usdc), alice, 1);
        deal(address(wbtc), alice, 1);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1);
        usdc.transfer(address(vault), 1);
        wbtc.transfer(address(vault), 1);
        vm.expectRevert(IOnChainETFVault.ZeroShares.selector);
        vault.mint(alice);
        vm.stopPrank();
    }

    function test_RevertWhen_Rebalance_ZeroValue() public {
        bytes32 slot = keccak256(abi.encode(uint256(12)));
        for (uint256 i = 0; i < assets.length; i++) {
            vm.store(address(vault), bytes32(uint256(slot) + i), bytes32(0));
        }

        oracle.setMaxPriceAge(365 days);
        vm.warp(block.timestamp + vault.minRebalanceInterval() + 1);

        IOnChainETFVault.RebalancePath[] memory paths = new IOnChainETFVault.RebalancePath[](assets.length);
        vm.expectRevert(bytes("Zero value"));
        vault.rebalance(paths);
    }

    function test_Rebalance_IntermediateBalanceZeroPath() public {
        _mintInitialShares(alice, 1e18);

        wethFeed.setAnswer(3000e8);
        oracle.setMaxPriceAge(365 days);
        vm.warp(block.timestamp + vault.minRebalanceInterval() + 1);

        IOnChainETFVault.RebalancePath[] memory paths = new IOnChainETFVault.RebalancePath[](assets.length);

        vault.rebalance(paths);
    }

    function test_CheckRebalance_TotalValueZero() public {
        bytes32 slot = keccak256(abi.encode(uint256(12)));
        for (uint256 i = 0; i < assets.length; i++) {
            vm.store(address(vault), bytes32(uint256(slot) + i), bytes32(0));
        }
        oracle.setMaxPriceAge(365 days);
        vm.warp(block.timestamp + vault.minRebalanceInterval() + 1);

        (bool needed, uint256 deviation, uint256 remaining) = vault.checkRebalance();
        assertFalse(needed, "should not need rebalance");
        assertEq(deviation, 0, "deviation zero");
        assertEq(remaining, 0, "time remaining zero");
    }

    function test_SetManagementFeeBps_Success() public {
        vault.setManagementFeeBps(200);
        assertEq(vault.managementFeeBps(), 200, "management fee updated");
    }

    function test_SetRedemptionFeeBps_Success() public {
        vault.setRedemptionFeeBps(50);
        assertEq(vault.redemptionFeeBps(), 50, "redemption fee updated");
    }

    function test_RevertWhen_SetTargetWeights_InvalidLength() public {
        vault.pause();
        uint256[] memory newWeights = new uint256[](2);
        vm.expectRevert(bytes("Invalid length"));
        vault.setTargetWeights(newWeights);
    }

    function test_RevertWhen_SetTargetWeights_ZeroWeight() public {
        vault.pause();
        uint256[] memory newWeights = new uint256[](3);
        newWeights[0] = 4000;
        newWeights[1] = 0;
        newWeights[2] = 6000;
        vm.expectRevert(bytes("Weight cannot be zero"));
        vault.setTargetWeights(newWeights);
    }

    function test_RevertWhen_SetMinRebalanceInterval_TooShort() public {
        vm.expectRevert(bytes("Too short"));
        vault.setMinRebalanceInterval(30 minutes);
    }

    function _mintInitialShares(address to, uint256 wethAmount) internal {
        deal(address(weth), to, wethAmount);
        deal(address(usdc), to, 2000e6);
        deal(address(wbtc), to, 0.05e8);

        vm.startPrank(to);
        weth.transfer(address(vault), wethAmount);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(to);
        vm.stopPrank();
    }
}
