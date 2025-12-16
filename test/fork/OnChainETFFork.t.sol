// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "forge-std/StdJson.sol";
import "forge-std/console2.sol";

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {OnChainETFRouter} from "../../src/OnChainETFRouter.sol";
import {OnChainETFVault} from "../../src/OnChainETFVault.sol";
import {PriceOracle} from "../../src/PriceOracle.sol";
import {IQuoterV2} from "../../src/interfaces/IQuoterV2.sol";
import {ISwapRouter} from "../../src/interfaces/IUniswapV3Router.sol";
import {IOnChainETFVault} from "../../src/interfaces/IOnChainETFVault.sol";

contract OnChainETFForkTest is Test {
    using stdJson for string;

    string internal constant DEPLOY_PATH = "deployments/11155111-latest.json";
    uint256 internal constant DEFAULT_FORK_BLOCK = 0;

    address internal constant SWAP_ROUTER02 = 0x3bFA4769FB09eefC5a80d6E87c3B9C650f7Ae48E;
    address internal constant QUOTER_V2 = 0xf0c802DCb0cF1C4f7B953756b49D940EED190221;

    uint24 internal constant FEE_MEDIUM = 3_000;
    uint24 internal constant FEE_LOW = 500;

    OnChainETFRouter internal router;
    OnChainETFVault internal vault;
    PriceOracle internal oracle;
    IQuoterV2 internal quoter;

    address internal WETH;
    address internal USDC;
    address internal WBTC;
    address internal DAI;

    address internal routerOwner;
    address internal vaultOwner;
    address internal oracleOwner;

    address internal user = address(0xBEEF);

    function setUp() public {
        string memory rpcUrl = vm.envOr("SEPOLIA_RPC_URL", string(""));
        if (bytes(rpcUrl).length == 0) {
            console2.log("[skip] SEPOLIA_RPC_URL missing, fork tests skipped");
            vm.skip(true);
            return;
        }

        uint256 forkBlock = vm.envOr("SEPOLIA_FORK_BLOCK", DEFAULT_FORK_BLOCK);
        uint256 forkId;
        if (forkBlock == 0) {
            forkId = vm.createSelectFork(rpcUrl);
        } else {
            forkId = vm.createSelectFork(rpcUrl, forkBlock);
        }
        vm.selectFork(forkId);

        string memory json = vm.readFile(DEPLOY_PATH);
        router = OnChainETFRouter(payable(json.readAddress(".router")));
        vault = OnChainETFVault(json.readAddress(".vault"));
        oracle = PriceOracle(json.readAddress(".oracle"));
        quoter = IQuoterV2(QUOTER_V2);

        WETH = json.readAddress(".weth");
        USDC = json.readAddress(".usdc");
        WBTC = json.readAddress(".wbtc");
        DAI = json.readAddress(".dai");

        routerOwner = router.owner();
        vaultOwner = vault.owner();
        oracleOwner = oracle.owner();

        vm.deal(routerOwner, 1 ether);
        vm.deal(vaultOwner, 1 ether);
        vm.deal(oracleOwner, 1 ether);

        vm.startPrank(oracleOwner);
        oracle.setMaxPriceAge(30 days);
        vm.stopPrank();

        deal(USDC, user, 80_000e6);
        deal(address(vault), user, 0);
        vm.deal(user, 1 ether);

        vm.startPrank(user);
        IERC20(USDC).approve(address(router), type(uint256).max);
        IERC20(address(vault)).approve(address(router), type(uint256).max);
        IERC20(address(vault)).approve(address(vault), type(uint256).max);
        vm.stopPrank();
    }

    function _buildExactOutputPaths() internal view returns (bytes[] memory paths) {
        paths = new bytes[](3);

        paths[0] = abi.encodePacked(WETH, FEE_MEDIUM, USDC);
        paths[1] = abi.encodePacked(WBTC, FEE_MEDIUM, USDC);
        paths[2] = abi.encodePacked(DAI, FEE_LOW, USDC);
    }

    function _buildExactInputPathsUSDC() internal view returns (bytes[] memory paths) {
        paths = new bytes[](3);

        paths[0] = abi.encodePacked(WETH, FEE_MEDIUM, USDC);
        paths[1] = abi.encodePacked(WBTC, FEE_MEDIUM, USDC);
        paths[2] = abi.encodePacked(DAI, FEE_LOW, USDC);
    }

    function _buildExactInputPathsWETH() internal view returns (bytes[] memory paths) {
        paths = new bytes[](3);

        paths[0] = bytes("");

        paths[1] = abi.encodePacked(WBTC, FEE_MEDIUM, USDC, FEE_MEDIUM, WETH);

        paths[2] = abi.encodePacked(DAI, FEE_LOW, USDC, FEE_MEDIUM, WETH);
    }

    function _rebalancePaths() internal view returns (IOnChainETFVault.RebalancePath[] memory paths) {
        paths = new IOnChainETFVault.RebalancePath[](3);

        paths[0] = IOnChainETFVault.RebalancePath({
            assetIndex: 0,
            pathToIntermediate: abi.encodePacked(WETH, FEE_MEDIUM, USDC),
            pathFromIntermediate: abi.encodePacked(USDC, FEE_MEDIUM, WETH),
            minToIntermediate: 0,
            minFromIntermediate: 0
        });
        paths[1] = IOnChainETFVault.RebalancePath({
            assetIndex: 1,
            pathToIntermediate: abi.encodePacked(WBTC, FEE_MEDIUM, USDC),
            pathFromIntermediate: abi.encodePacked(USDC, FEE_MEDIUM, WBTC),
            minToIntermediate: 0,
            minFromIntermediate: 0
        });
        paths[2] = IOnChainETFVault.RebalancePath({
            assetIndex: 2,
            pathToIntermediate: abi.encodePacked(DAI, FEE_LOW, USDC),
            pathFromIntermediate: abi.encodePacked(USDC, FEE_LOW, DAI),
            minToIntermediate: 0,
            minFromIntermediate: 0
        });
    }

    function test_Fork_PricesArePositive() public view {
        if (address(router) == address(0)) return;

        (uint256 pEth,) = oracle.getPrice(WETH);
        (uint256 pBtc,) = oracle.getPrice(WBTC);
        (uint256 pDai,) = oracle.getPrice(DAI);
        (uint256 pUsdc,) = oracle.getPrice(USDC);

        assertGt(pEth, 0, "WETH price");
        assertGt(pBtc, 0, "WBTC price");
        assertGt(pDai, 0, "DAI price");
        assertGt(pUsdc, 0, "USDC price");
    }

    function test_Fork_RouterMintAndRedeem() public {
        if (address(router) == address(0)) return;

        bytes[] memory exactOutputPaths = _buildExactOutputPaths();
        uint256[] memory maxPerSwap = new uint256[](3);
        maxPerSwap[0] = 15_000e6;
        maxPerSwap[1] = 15_000e6;
        maxPerSwap[2] = 15_000e6;

        uint256 userUsdcBefore = IERC20(USDC).balanceOf(user);
        uint256 sharesBefore = IERC20(address(vault)).balanceOf(user);

        vm.startPrank(user);
        (uint256 spent, uint256 refund) =
            router.mintExactShares(0.1e18, 45_000e6, exactOutputPaths, maxPerSwap, block.timestamp + 1 hours);
        vm.stopPrank();

        uint256 sharesAfter = IERC20(address(vault)).balanceOf(user);
        uint256 userUsdcAfter = IERC20(USDC).balanceOf(user);

        assertGt(sharesAfter, sharesBefore, "shares minted");
        assertLe(spent, 45_000e6, "spent cap");
        assertLt(userUsdcAfter, userUsdcBefore, "USDC spent");

        bytes[] memory redeemUsdcPaths = _buildExactInputPathsUSDC();
        uint256 sharesToRedeem = sharesAfter / 2;
        vm.startPrank(user);
        IERC20(address(vault)).approve(address(router), type(uint256).max);
        uint256 usdcBeforeRedeem = IERC20(USDC).balanceOf(user);
        uint256[] memory minSwapOutsUsdc = new uint256[](3);
        router.redeemToToken(sharesToRedeem, USDC, 0, redeemUsdcPaths, minSwapOutsUsdc, block.timestamp + 1 hours);
        vm.stopPrank();
        uint256 usdcAfterRedeem = IERC20(USDC).balanceOf(user);
        assertGt(usdcAfterRedeem, usdcBeforeRedeem, "USDC received");

        bytes[] memory toEthPaths = _buildExactInputPathsWETH();
        uint256[] memory minSwapOutsEth = new uint256[](3);
        uint256 ethBefore = user.balance;
        vm.startPrank(user);
        router.redeemToToken(
            IERC20(address(vault)).balanceOf(user), address(0), 0, toEthPaths, minSwapOutsEth, block.timestamp + 1 hours
        );
        vm.stopPrank();
        assertGt(user.balance, ethBefore, "ETH received");
    }

    function test_Fork_VaultDirectMintRedeemAndRebalance() public {
        if (address(router) == address(0)) return;

        bytes[] memory exactOutputPaths = _buildExactOutputPaths();
        uint256[] memory maxPerSwap = new uint256[](3);
        maxPerSwap[0] = 15_000e6;
        maxPerSwap[1] = 15_000e6;
        maxPerSwap[2] = 15_000e6;
        vm.prank(user);
        router.mintExactShares(0.1e18, 45_000e6, exactOutputPaths, maxPerSwap, block.timestamp + 1 hours);

        uint256 supply = vault.totalSupply();
        uint256[] memory reserves = vault.getReserves();
        address[] memory assets = vault.getAssets();
        uint256 directShares = 0.1e18;
        uint256 len = assets.length;

        vm.startPrank(user);
        for (uint256 i = 0; i < len; i++) {
            uint256 depositAmount = (reserves[i] * directShares) / supply;
            if (depositAmount == 0) {
                depositAmount = 1;
            }
            deal(assets[i], user, IERC20(assets[i]).balanceOf(user) + depositAmount);
            IERC20(assets[i]).transfer(address(vault), depositAmount);
        }
        uint256 minted = vault.mint(user);
        vm.stopPrank();
        assertGt(minted, 0, "direct mint minted shares");

        vm.startPrank(user);
        IERC20(address(vault)).transfer(address(vault), minted);
        uint256[] memory redeemed = vault.redeem(user);
        vm.stopPrank();
        uint256 totalRedeemed;
        for (uint256 i = 0; i < redeemed.length; i++) {
            totalRedeemed += redeemed[i];
        }
        assertGt(totalRedeemed, 0, "redeem returned assets");

        uint256[] memory newWeights = new uint256[](len);
        newWeights[0] = 5000;
        newWeights[1] = 4000;
        newWeights[2] = 1000;

        vm.startPrank(vaultOwner);
        vault.pause();
        vault.setTargetWeights(newWeights);
        vault.unpause();
        vm.warp(block.timestamp + vault.minRebalanceInterval() + 1);
        IOnChainETFVault.RebalancePath[] memory paths = _rebalancePaths();
        vault.rebalance(paths);
        vm.stopPrank();

        assertEq(vault.lastRebalanceTime(), block.timestamp, "rebalance timestamp");
    }
}
