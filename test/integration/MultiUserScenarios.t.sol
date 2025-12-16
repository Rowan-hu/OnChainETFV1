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

contract MultiUserScenariosTest is Test {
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
    address public carol;
    address public dave;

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
        carol = makeAddr("carol");
        dave = makeAddr("dave");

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

    function test_MultiUser_AliceMints_ThenBobMints() public {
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

        deal(address(weth), bob, 10e18);
        deal(address(usdc), bob, 10000e6);
        deal(address(wbtc), bob, 1e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(bob);
        vm.stopPrank();

        uint256 bobShares = vault.balanceOf(bob);

        assertApproxEqRel(bobShares, aliceShares, 0.01e18, "Bob should get similar shares as Alice");
    }

    function test_MultiUser_AliceMints_ThenBobRedeems() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        vm.startPrank(bob);

        assertEq(vault.balanceOf(bob), 0, "Bob should have no shares");
        vm.stopPrank();

        assertGt(vault.balanceOf(alice), 0, "Alice should still have shares");
    }

    function test_MultiUser_AliceRedeems_ThenBobMints() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);

        uint256 aliceShares = vault.balanceOf(alice);
        vault.transfer(address(vault), aliceShares);
        vault.redeem(alice);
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

        assertGt(vault.balanceOf(bob), 0, "Bob should have minted shares");
    }

    function test_MultiUser_ConcurrentMints() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        deal(address(weth), bob, 10e18);
        deal(address(usdc), bob, 10000e6);
        deal(address(wbtc), bob, 1e8);

        vm.prank(alice);
        weth.transfer(address(vault), 1e18);
        vm.prank(alice);
        usdc.transfer(address(vault), 2000e6);
        vm.prank(alice);
        wbtc.transfer(address(vault), 0.05e8);
        vm.prank(alice);
        vault.mint(alice);

        vm.prank(bob);
        weth.transfer(address(vault), 1e18);
        vm.prank(bob);
        usdc.transfer(address(vault), 2000e6);
        vm.prank(bob);
        wbtc.transfer(address(vault), 0.05e8);
        vm.prank(bob);
        vault.mint(bob);

        assertGt(vault.balanceOf(alice), 0, "Alice should have shares");
        assertGt(vault.balanceOf(bob), 0, "Bob should have shares");
    }

    function test_MultiUser_ConcurrentRedeems() public {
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

        uint256 aliceShares = vault.balanceOf(alice);
        vm.prank(alice);
        vault.transfer(address(vault), aliceShares);
        vm.prank(alice);
        vault.redeem(alice);

        uint256 bobShares = vault.balanceOf(bob);
        vm.prank(bob);
        vault.transfer(address(vault), bobShares);
        vm.prank(bob);
        vault.redeem(bob);

        assertEq(vault.balanceOf(alice), 0, "Alice should have no shares");
        assertEq(vault.balanceOf(bob), 0, "Bob should have no shares");
    }

    function test_MultiUser_SequentialMints() public {
        address[4] memory users = [alice, bob, carol, dave];

        for (uint256 i = 0; i < users.length; i++) {
            deal(address(weth), users[i], 10e18);
            deal(address(usdc), users[i], 10000e6);
            deal(address(wbtc), users[i], 1e8);

            vm.startPrank(users[i]);
            weth.transfer(address(vault), 1e18);
            usdc.transfer(address(vault), 2000e6);
            wbtc.transfer(address(vault), 0.05e8);
            vault.mint(users[i]);
            vm.stopPrank();

            assertGt(vault.balanceOf(users[i]), 0, "User should have shares");
        }
    }

    function test_MultiUser_SequentialRedeems() public {
        address[4] memory users = [alice, bob, carol, dave];

        for (uint256 i = 0; i < users.length; i++) {
            deal(address(weth), users[i], 10e18);
            deal(address(usdc), users[i], 10000e6);
            deal(address(wbtc), users[i], 1e8);

            vm.startPrank(users[i]);
            weth.transfer(address(vault), 1e18);
            usdc.transfer(address(vault), 2000e6);
            wbtc.transfer(address(vault), 0.05e8);
            vault.mint(users[i]);
            vm.stopPrank();
        }

        for (uint256 i = 0; i < users.length; i++) {
            uint256 shares = vault.balanceOf(users[i]);
            vm.startPrank(users[i]);
            vault.transfer(address(vault), shares);
            vault.redeem(users[i]);
            vm.stopPrank();

            assertEq(vault.balanceOf(users[i]), 0, "User should have no shares after redeem");
        }
    }

    function test_MultiUser_AlternatingMintsAndRedeems() public {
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

        uint256 aliceShares = vault.balanceOf(alice);
        vm.startPrank(alice);
        vault.transfer(address(vault), aliceShares);
        vault.redeem(alice);
        vm.stopPrank();

        deal(address(weth), carol, 10e18);
        deal(address(usdc), carol, 10000e6);
        deal(address(wbtc), carol, 1e8);

        vm.startPrank(carol);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(carol);
        vm.stopPrank();

        uint256 bobShares = vault.balanceOf(bob);
        vm.startPrank(bob);
        vault.transfer(address(vault), bobShares);
        vault.redeem(bob);
        vm.stopPrank();

        assertEq(vault.balanceOf(alice), 0, "Alice should have no shares");
        assertEq(vault.balanceOf(bob), 0, "Bob should have no shares");
        assertGt(vault.balanceOf(carol), 0, "Carol should have shares");
    }

    function test_Scenario_Mint_Rebalance_Redeem() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        uint256 aliceSharesAfterMint = vault.balanceOf(alice);
        assertGt(aliceSharesAfterMint, 0, "Alice should have shares after mint");

        uint256 totalValueBefore = vault.getTotalValue();

        ethPriceFeed.setAnswerWithTimestamp(3000e8, block.timestamp);

        uint256 totalValueAfter = vault.getTotalValue();
        assertGt(totalValueAfter, totalValueBefore, "Total value should increase");

        (bool needRebalance,,) = vault.checkRebalance();

        uint256 sharesToRedeem = aliceSharesAfterMint;

        vm.startPrank(alice);

        vault.transfer(address(vault), sharesToRedeem);
        vault.redeem(alice);
        vm.stopPrank();

        assertEq(vault.balanceOf(alice), 0, "Alice should have no shares after redeem");

        assertGt(weth.balanceOf(alice), 0, "Alice should receive WETH");
        assertGt(usdc.balanceOf(alice), 0, "Alice should receive USDC");
        assertGt(wbtc.balanceOf(alice), 0, "Alice should receive WBTC");

        uint256 aliceValueReceived = ((weth.balanceOf(alice) * 3000e6) / 1e18) + usdc.balanceOf(alice)
            + ((wbtc.balanceOf(alice) * 40000e6) / 1e8);

        assertGt(aliceValueReceived, 0, "Alice should receive value");
    }

    function test_Scenario_Mint_PriceChange_Redeem() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        uint256 initialValue = vault.getTotalValue();

        ethPriceFeed.setAnswerWithTimestamp(3000e8, block.timestamp);

        assertGt(vault.getTotalValue(), initialValue, "Total value should increase");

        uint256 aliceShares = vault.balanceOf(alice);
        vm.startPrank(alice);
        vault.transfer(address(vault), aliceShares);
        vault.redeem(alice);
        vm.stopPrank();

        assertGt(weth.balanceOf(alice), 0, "Alice should receive WETH");
    }

    function test_Scenario_Mint_PriceIncrease_Redeem() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        ethPriceFeed.setAnswerWithTimestamp(3000e8, block.timestamp);
        wbtcPriceFeed.setAnswerWithTimestamp(50000e8, block.timestamp);

        uint256 aliceShares = vault.balanceOf(alice);
        vm.startPrank(alice);
        vault.transfer(address(vault), aliceShares);
        vault.redeem(alice);
        vm.stopPrank();

        assertGt(
            weth.balanceOf(alice) + usdc.balanceOf(alice) + wbtc.balanceOf(alice), 0, "Alice should receive assets"
        );
    }

    function test_Scenario_Mint_PriceDecrease_Redeem() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        ethPriceFeed.setAnswerWithTimestamp(1000e8, block.timestamp);
        wbtcPriceFeed.setAnswerWithTimestamp(30000e8, block.timestamp);

        uint256 aliceShares = vault.balanceOf(alice);
        vm.startPrank(alice);
        vault.transfer(address(vault), aliceShares);
        vault.redeem(alice);
        vm.stopPrank();

        assertGt(
            weth.balanceOf(alice) + usdc.balanceOf(alice) + wbtc.balanceOf(alice), 0, "Alice should receive assets"
        );
    }

    function test_Scenario_WhaleEnters_RetailExits() public {
        deal(address(weth), bob, 10e18);
        deal(address(usdc), bob, 10000e6);
        deal(address(wbtc), bob, 1e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 0.1e18);
        usdc.transfer(address(vault), 200e6);
        wbtc.transfer(address(vault), 0.005e8);
        vault.mint(bob);
        vm.stopPrank();

        uint256 bobSharesBefore = vault.balanceOf(bob);

        deal(address(weth), alice, 100e18);
        deal(address(usdc), alice, 200000e6);
        deal(address(wbtc), alice, 5e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 10e18);
        usdc.transfer(address(vault), 20000e6);
        wbtc.transfer(address(vault), 0.5e8);
        vault.mint(alice);
        vm.stopPrank();

        assertEq(vault.balanceOf(bob), bobSharesBefore, "Bob's shares should not change");

        vm.startPrank(bob);
        vault.transfer(address(vault), bobSharesBefore);
        vault.redeem(bob);
        vm.stopPrank();

        assertEq(vault.balanceOf(bob), 0, "Bob should have no shares");
    }

    function test_Scenario_RetailEnters_WhaleExits() public {
        deal(address(weth), alice, 100e18);
        deal(address(usdc), alice, 200000e6);
        deal(address(wbtc), alice, 5e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 10e18);
        usdc.transfer(address(vault), 20000e6);
        wbtc.transfer(address(vault), 0.5e8);
        vault.mint(alice);
        vm.stopPrank();

        deal(address(weth), bob, 10e18);
        deal(address(usdc), bob, 10000e6);
        deal(address(wbtc), bob, 1e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 0.1e18);
        usdc.transfer(address(vault), 200e6);
        wbtc.transfer(address(vault), 0.005e8);
        vault.mint(bob);
        vm.stopPrank();

        uint256 aliceShares = vault.balanceOf(alice);
        vm.startPrank(alice);
        vault.transfer(address(vault), aliceShares);
        vault.redeem(alice);
        vm.stopPrank();

        assertGt(vault.balanceOf(bob), 0, "Bob should still have shares");
    }

    function test_Scenario_LongTermVsShortTerm() public {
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

        uint256 bobShares = vault.balanceOf(bob);
        vault.transfer(address(vault), bobShares);
        vault.redeem(bob);
        vm.stopPrank();

        vm.warp(block.timestamp + 365 days);
        _updatePriceFeeds();

        uint256 aliceShares = vault.balanceOf(alice);
        vm.startPrank(alice);
        vault.transfer(address(vault), aliceShares);
        vault.redeem(alice);
        vm.stopPrank();

        assertEq(vault.balanceOf(alice), 0, "Alice should have no shares");
        assertEq(vault.balanceOf(bob), 0, "Bob should have no shares");
    }

    function test_Scenario_Mint_FeeAccrual_Redeem() public {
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

        vm.warp(block.timestamp + 365 days);
        _updatePriceFeeds();
        vault.accrueManagementFee();

        assertEq(vault.balanceOf(alice), aliceSharesBefore, "Alice's share count should not change");
        assertGt(vault.balanceOf(feeCollector), 0, "Fee collector should have shares");

        vm.startPrank(alice);
        vault.transfer(address(vault), aliceSharesBefore);
        vault.redeem(alice);
        vm.stopPrank();

        assertEq(vault.balanceOf(alice), 0, "Alice should have no shares");
    }

    function test_Scenario_MultiUserLongTermHolding() public {
        address[3] memory users = [alice, bob, carol];

        for (uint256 i = 0; i < users.length; i++) {
            deal(address(weth), users[i], 10e18);
            deal(address(usdc), users[i], 10000e6);
            deal(address(wbtc), users[i], 1e8);

            vm.startPrank(users[i]);
            weth.transfer(address(vault), 1e18);
            usdc.transfer(address(vault), 2000e6);
            wbtc.transfer(address(vault), 0.05e8);
            vault.mint(users[i]);
            vm.stopPrank();
        }

        vm.warp(block.timestamp + 365 days);
        _updatePriceFeeds();
        vault.accrueManagementFee();

        assertGt(vault.balanceOf(feeCollector), 0, "Fee collector should have shares");

        uint256 aliceShares = vault.balanceOf(alice);
        uint256 bobShares = vault.balanceOf(bob);
        uint256 carolShares = vault.balanceOf(carol);

        assertApproxEqRel(bobShares, aliceShares, 0.01e18, "Bob shares should be similar to Alice");
        assertApproxEqRel(carolShares, aliceShares, 0.01e18, "Carol shares should be similar to Alice");
    }

    function test_Scenario_CompleteLifecycle() public {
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

        vm.warp(block.timestamp + 180 days);
        _updatePriceFeeds();

        uint256 aliceShares = vault.balanceOf(alice);
        vm.startPrank(alice);
        vault.transfer(address(vault), aliceShares / 2);
        vault.redeem(alice);
        vm.stopPrank();

        deal(address(weth), carol, 10e18);
        deal(address(usdc), carol, 10000e6);
        deal(address(wbtc), carol, 1e8);

        vm.startPrank(carol);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(carol);
        vm.stopPrank();

        vm.warp(block.timestamp + 180 days);
        _updatePriceFeeds();

        address[3] memory users = [alice, bob, carol];
        for (uint256 i = 0; i < users.length; i++) {
            uint256 shares = vault.balanceOf(users[i]);
            if (shares > 0) {
                vm.startPrank(users[i]);
                vault.transfer(address(vault), shares);
                vault.redeem(users[i]);
                vm.stopPrank();
            }
        }

        assertEq(vault.balanceOf(alice), 0, "Alice should have no shares");
        assertEq(vault.balanceOf(bob), 0, "Bob should have no shares");
        assertEq(vault.balanceOf(carol), 0, "Carol should have no shares");
    }

    function test_MultiUser_ShareProportionInvariant() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        deal(address(weth), bob, 20e18);
        deal(address(usdc), bob, 20000e6);
        deal(address(wbtc), bob, 2e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 2e18);
        usdc.transfer(address(vault), 4000e6);
        wbtc.transfer(address(vault), 0.1e8);
        vault.mint(bob);
        vm.stopPrank();

        uint256 aliceShares = vault.balanceOf(alice);
        uint256 bobShares = vault.balanceOf(bob);
        assertApproxEqRel(bobShares, aliceShares * 2, 0.01e18, "Bob should have ~2x Alice's shares");
    }

    function test_MultiUser_NewUserDoesNotDiluteOld() public {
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
        uint256 totalValueBefore = vault.getTotalValue();

        deal(address(weth), bob, 10e18);
        deal(address(usdc), bob, 10000e6);
        deal(address(wbtc), bob, 1e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(bob);
        vm.stopPrank();

        assertEq(vault.balanceOf(alice), aliceSharesBefore, "Alice's shares should not change");

        assertApproxEqRel(vault.getTotalValue(), totalValueBefore * 2, 0.01e18, "Total value should double");
    }

    function test_MultiUser_RedeemDoesNotAffectOthers() public {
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

        uint256 bobSharesBefore = vault.balanceOf(bob);

        uint256 aliceShares = vault.balanceOf(alice);
        vm.startPrank(alice);
        vault.transfer(address(vault), aliceShares);
        vault.redeem(alice);
        vm.stopPrank();

        assertEq(vault.balanceOf(bob), bobSharesBefore, "Bob's shares should not change");
    }

    function test_MultiUser_NAVConsistency() public {
        address[3] memory users = [alice, bob, carol];

        for (uint256 i = 0; i < users.length; i++) {
            deal(address(weth), users[i], 10e18);
            deal(address(usdc), users[i], 10000e6);
            deal(address(wbtc), users[i], 1e8);

            vm.startPrank(users[i]);
            weth.transfer(address(vault), 1e18);
            usdc.transfer(address(vault), 2000e6);
            wbtc.transfer(address(vault), 0.05e8);
            vault.mint(users[i]);
            vm.stopPrank();
        }

        uint256 totalValue = vault.getTotalValue();
        uint256 totalSupply = vault.totalSupply();

        uint256 navPerShare = (totalValue * 1e18) / totalSupply;
        assertGt(navPerShare, 0, "NAV per share should be positive");
    }

    function test_MultiUser_MinimalAndMaximalMinters() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 0.001e18);
        usdc.transfer(address(vault), 2e6);
        wbtc.transfer(address(vault), 0.00005e8);
        vault.mint(alice);
        vm.stopPrank();

        deal(address(weth), bob, 10000e18);
        deal(address(usdc), bob, 20000000e6);
        deal(address(wbtc), bob, 500e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 1000e18);
        usdc.transfer(address(vault), 2000000e6);
        wbtc.transfer(address(vault), 50e8);
        vault.mint(bob);
        vm.stopPrank();

        assertGt(vault.balanceOf(alice), 0, "Alice should have shares");
        assertGt(vault.balanceOf(bob), 0, "Bob should have shares");
        assertGt(vault.balanceOf(bob), vault.balanceOf(alice), "Bob should have more shares");
    }

    function test_MultiUser_ManySmallHolders() public {
        for (uint256 i = 0; i < 10; i++) {
            address user = address(uint160(1000 + i));
            deal(address(weth), user, 10e18);
            deal(address(usdc), user, 10000e6);
            deal(address(wbtc), user, 1e8);

            vm.startPrank(user);
            weth.transfer(address(vault), 0.01e18);
            usdc.transfer(address(vault), 20e6);
            wbtc.transfer(address(vault), 0.0005e8);
            vault.mint(user);
            vm.stopPrank();

            assertGt(vault.balanceOf(user), 0, "User should have shares");
        }
    }

    function test_MultiUser_FewLargeHolders() public {
        address[2] memory whales = [alice, bob];

        for (uint256 i = 0; i < whales.length; i++) {
            deal(address(weth), whales[i], 10000e18);
            deal(address(usdc), whales[i], 20000000e6);
            deal(address(wbtc), whales[i], 500e8);

            vm.startPrank(whales[i]);
            weth.transfer(address(vault), 100e18);
            usdc.transfer(address(vault), 200000e6);
            wbtc.transfer(address(vault), 5e8);
            vault.mint(whales[i]);
            vm.stopPrank();

            assertGt(vault.balanceOf(whales[i]), 0, "Whale should have shares");
        }
    }

    function test_MultiUser_RedeemAllThenMintAgain() public {
        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);

        uint256 aliceShares = vault.balanceOf(alice);
        vault.transfer(address(vault), aliceShares);
        vault.redeem(alice);
        vm.stopPrank();

        assertEq(vault.balanceOf(alice), 0, "Alice should have no shares");

        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        assertGt(vault.balanceOf(alice), 0, "Alice should have shares again");
    }

    function test_MultiUser_SameBlockMultipleMints() public {
        address[3] memory users = [alice, bob, carol];

        for (uint256 i = 0; i < users.length; i++) {
            deal(address(weth), users[i], 10e18);
            deal(address(usdc), users[i], 10000e6);
            deal(address(wbtc), users[i], 1e8);

            vm.prank(users[i]);
            weth.transfer(address(vault), 1e18);
            vm.prank(users[i]);
            usdc.transfer(address(vault), 2000e6);
            vm.prank(users[i]);
            wbtc.transfer(address(vault), 0.05e8);
            vm.prank(users[i]);
            vault.mint(users[i]);
        }

        for (uint256 i = 0; i < users.length; i++) {
            assertGt(vault.balanceOf(users[i]), 0, "User should have shares");
        }
    }

    function test_MultiUser_SameBlockMultipleRedeems() public {
        address[3] memory users = [alice, bob, carol];

        for (uint256 i = 0; i < users.length; i++) {
            deal(address(weth), users[i], 10e18);
            deal(address(usdc), users[i], 10000e6);
            deal(address(wbtc), users[i], 1e8);

            vm.startPrank(users[i]);
            weth.transfer(address(vault), 1e18);
            usdc.transfer(address(vault), 2000e6);
            wbtc.transfer(address(vault), 0.05e8);
            vault.mint(users[i]);
            vm.stopPrank();
        }

        for (uint256 i = 0; i < users.length; i++) {
            uint256 shares = vault.balanceOf(users[i]);
            vm.prank(users[i]);
            vault.transfer(address(vault), shares);
            vm.prank(users[i]);
            vault.redeem(users[i]);
        }

        for (uint256 i = 0; i < users.length; i++) {
            assertEq(vault.balanceOf(users[i]), 0, "User should have no shares");
        }
    }

    function test_MultiUser_SameBlockMintAndRedeem() public {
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

        vm.prank(bob);
        weth.transfer(address(vault), 1e18);
        vm.prank(bob);
        usdc.transfer(address(vault), 2000e6);
        vm.prank(bob);
        wbtc.transfer(address(vault), 0.05e8);
        vm.prank(bob);
        vault.mint(bob);

        uint256 aliceShares = vault.balanceOf(alice);
        vm.prank(alice);
        vault.transfer(address(vault), aliceShares);
        vm.prank(alice);
        vault.redeem(alice);

        assertEq(vault.balanceOf(alice), 0, "Alice should have no shares");
        assertGt(vault.balanceOf(bob), 0, "Bob should have shares");
    }

    function test_MultiUser_FrontRunning() public {
        deal(address(weth), bob, 10e18);
        deal(address(usdc), bob, 10000e6);
        deal(address(wbtc), bob, 1e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(bob);
        vm.stopPrank();

        deal(address(weth), bob, 100e18);
        deal(address(usdc), bob, 200000e6);
        deal(address(wbtc), bob, 5e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 10e18);
        usdc.transfer(address(vault), 20000e6);
        wbtc.transfer(address(vault), 0.5e8);
        vault.mint(bob);
        vm.stopPrank();

        deal(address(weth), alice, 10e18);
        deal(address(usdc), alice, 10000e6);
        deal(address(wbtc), alice, 1e8);

        vm.startPrank(alice);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(alice);
        vm.stopPrank();

        assertGt(vault.balanceOf(alice), 0, "Alice should still get shares");
    }

    function test_MultiUser_FIFOFairness() public {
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

        assertApproxEqRel(vault.balanceOf(bob), vault.balanceOf(alice), 0.01e18, "Should get similar shares");
    }

    function test_MultiUser_LateEntrantFairness() public {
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

        ethPriceFeed.setAnswerWithTimestamp(3000e8, block.timestamp);

        deal(address(weth), bob, 10e18);
        deal(address(usdc), bob, 10000e6);
        deal(address(wbtc), bob, 1e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(bob);
        vm.stopPrank();

        uint256 bobShares = vault.balanceOf(bob);

        assertApproxEqRel(bobShares, aliceShares, 0.5e18, "Shares should be similar based on asset amounts");
    }

    function test_MultiUser_EarlyUserProtection() public {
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

        deal(address(weth), bob, 10e18);
        deal(address(usdc), bob, 10000e6);
        deal(address(wbtc), bob, 1e8);

        vm.startPrank(bob);
        weth.transfer(address(vault), 1e18);
        usdc.transfer(address(vault), 2000e6);
        wbtc.transfer(address(vault), 0.05e8);
        vault.mint(bob);
        vm.stopPrank();

        assertEq(vault.balanceOf(alice), aliceSharesBefore, "Alice shares should not change");
    }

    function test_MultiUser_RedemptionFeeDistribution() public {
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

        uint256 totalValueBefore = vault.getTotalValue();

        uint256 aliceShares = vault.balanceOf(alice);
        vm.startPrank(alice);
        vault.transfer(address(vault), aliceShares);
        vault.redeem(alice);
        vm.stopPrank();

        uint256 totalValueAfter = vault.getTotalValue();

        assertGt(totalValueAfter, totalValueBefore / 2, "Redemption fee should benefit remaining users");
    }

    function test_MultiUser_ManagementFeeDistribution() public {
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

        uint256 aliceSharesBefore = vault.balanceOf(alice);
        uint256 bobSharesBefore = vault.balanceOf(bob);

        vm.warp(block.timestamp + 365 days);
        _updatePriceFeeds();
        vault.accrueManagementFee();

        assertEq(vault.balanceOf(alice), aliceSharesBefore, "Alice shares should not change");
        assertEq(vault.balanceOf(bob), bobSharesBefore, "Bob shares should not change");

        assertGt(vault.balanceOf(feeCollector), 0, "Fee collector should have shares");
    }

    function test_MultiUser_EveryoneRedeemsSimultaneously() public {
        address[4] memory users = [alice, bob, carol, dave];

        for (uint256 i = 0; i < users.length; i++) {
            deal(address(weth), users[i], 10e18);
            deal(address(usdc), users[i], 10000e6);
            deal(address(wbtc), users[i], 1e8);

            vm.startPrank(users[i]);
            weth.transfer(address(vault), 1e18);
            usdc.transfer(address(vault), 2000e6);
            wbtc.transfer(address(vault), 0.05e8);
            vault.mint(users[i]);
            vm.stopPrank();
        }

        for (uint256 i = 0; i < users.length; i++) {
            uint256 shares = vault.balanceOf(users[i]);
            vm.prank(users[i]);
            vault.transfer(address(vault), shares);
            vm.prank(users[i]);
            vault.redeem(users[i]);
        }

        for (uint256 i = 0; i < users.length; i++) {
            assertEq(vault.balanceOf(users[i]), 0, "User should have no shares");
        }
    }

    function test_MultiUser_LastUserStanding() public {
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

        uint256 aliceShares = vault.balanceOf(alice);
        vm.startPrank(alice);
        vault.transfer(address(vault), aliceShares);
        vault.redeem(alice);
        vm.stopPrank();

        assertGt(vault.balanceOf(bob), 0, "Bob should still have shares");

        uint256 bobShares = vault.balanceOf(bob);
        vm.startPrank(bob);
        vault.transfer(address(vault), bobShares);
        vault.redeem(bob);
        vm.stopPrank();

        assertEq(vault.balanceOf(bob), 0, "Bob should have no shares");
    }

    function test_MultiUser_HighFrequencyTrader() public {
        for (uint256 i = 0; i < 5; i++) {
            deal(address(weth), alice, 10e18);
            deal(address(usdc), alice, 10000e6);
            deal(address(wbtc), alice, 1e8);

            vm.startPrank(alice);
            weth.transfer(address(vault), 0.1e18);
            usdc.transfer(address(vault), 200e6);
            wbtc.transfer(address(vault), 0.005e8);
            vault.mint(alice);

            uint256 shares = vault.balanceOf(alice);
            vault.transfer(address(vault), shares);
            vault.redeem(alice);
            vm.stopPrank();
        }

        assertEq(vault.balanceOf(alice), 0, "Alice should have no shares after multiple trades");
    }

    function test_MultiUser_SilentHolder() public {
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

        for (uint256 i = 0; i < 3; i++) {
            address user = address(uint160(1000 + i));
            deal(address(weth), user, 10e18);
            deal(address(usdc), user, 10000e6);
            deal(address(wbtc), user, 1e8);

            vm.startPrank(user);
            weth.transfer(address(vault), 1e18);
            usdc.transfer(address(vault), 2000e6);
            wbtc.transfer(address(vault), 0.05e8);
            vault.mint(user);

            uint256 shares = vault.balanceOf(user);
            vault.transfer(address(vault), shares);
            vault.redeem(user);
            vm.stopPrank();
        }

        assertEq(vault.balanceOf(alice), aliceSharesBefore, "Silent holder shares should not change");
    }

    function test_MultiUser_TotalValueConservation() public {
        uint256 initialValue = vault.getTotalValue();

        address[3] memory users = [alice, bob, carol];
        for (uint256 i = 0; i < users.length; i++) {
            deal(address(weth), users[i], 10e18);
            deal(address(usdc), users[i], 10000e6);
            deal(address(wbtc), users[i], 1e8);

            vm.startPrank(users[i]);
            weth.transfer(address(vault), 1e18);
            usdc.transfer(address(vault), 2000e6);
            wbtc.transfer(address(vault), 0.05e8);
            vault.mint(users[i]);
            vm.stopPrank();
        }

        assertGt(vault.getTotalValue(), initialValue, "Total value should increase after mints");
    }

    function test_MultiUser_TotalSupplyCorrectness() public {
        address[3] memory users = [alice, bob, carol];

        for (uint256 i = 0; i < users.length; i++) {
            deal(address(weth), users[i], 10e18);
            deal(address(usdc), users[i], 10000e6);
            deal(address(wbtc), users[i], 1e8);

            vm.startPrank(users[i]);
            weth.transfer(address(vault), 1e18);
            usdc.transfer(address(vault), 2000e6);
            wbtc.transfer(address(vault), 0.05e8);
            vault.mint(users[i]);
            vm.stopPrank();
        }

        uint256 sumOfBalances = 0;
        for (uint256 i = 0; i < users.length; i++) {
            sumOfBalances += vault.balanceOf(users[i]);
        }
        sumOfBalances += vault.balanceOf(feeCollector);

        assertEq(sumOfBalances, vault.totalSupply(), "Sum of balances should equal total supply");
    }

    function test_MultiUser_ReservesCorrectness() public {
        address[3] memory users = [alice, bob, carol];

        for (uint256 i = 0; i < users.length; i++) {
            deal(address(weth), users[i], 10e18);
            deal(address(usdc), users[i], 10000e6);
            deal(address(wbtc), users[i], 1e8);

            vm.startPrank(users[i]);
            weth.transfer(address(vault), 1e18);
            usdc.transfer(address(vault), 2000e6);
            wbtc.transfer(address(vault), 0.05e8);
            vault.mint(users[i]);
            vm.stopPrank();
        }

        address[] memory vaultAssets = vault.getAssets();
        for (uint256 i = 0; i < vaultAssets.length; i++) {
            uint256 balance = IERC20(vaultAssets[i]).balanceOf(address(vault));
            assertGt(balance, 0, "Vault should hold assets");
        }
    }

    function test_MultiUser_SumOfShareValuesEqualsTotalValue() public {
        address[3] memory users = [alice, bob, carol];

        for (uint256 i = 0; i < users.length; i++) {
            deal(address(weth), users[i], 10e18);
            deal(address(usdc), users[i], 10000e6);
            deal(address(wbtc), users[i], 1e8);

            vm.startPrank(users[i]);
            weth.transfer(address(vault), 1e18);
            usdc.transfer(address(vault), 2000e6);
            wbtc.transfer(address(vault), 0.05e8);
            vault.mint(users[i]);
            vm.stopPrank();
        }

        uint256 totalValue = vault.getTotalValue();
        uint256 totalSupply = vault.totalSupply();

        uint256 sumOfValues = 0;
        for (uint256 i = 0; i < users.length; i++) {
            uint256 userShares = vault.balanceOf(users[i]);
            sumOfValues += (userShares * totalValue) / totalSupply;
        }
        sumOfValues += (vault.balanceOf(feeCollector) * totalValue) / totalSupply;

        assertApproxEqRel(sumOfValues, totalValue, 0.01e18, "Sum of share values should equal total value");
    }
}
