// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Script.sol";
import "forge-std/console2.sol";
import "forge-std/StdJson.sol";

import {OnChainETFVault} from "../src/OnChainETFVault.sol";
import {OnChainETFRouter} from "../src/OnChainETFRouter.sol";
import {PriceOracle} from "../src/PriceOracle.sol";
import {AggregatorV3Interface} from "../src/interfaces/IChainlinkAggregator.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {MockERC20} from "../test/mocks/MockERC20.sol";

contract Deploy is Script {
    using stdJson for string;

    string internal constant DEPLOY_PATH = "deployments/11155111-latest.json";
    uint256 internal constant SHARE_VALUE_USD = 100e18;

    address internal constant UNISWAP_V3_ROUTER = 0x3bFA4769FB09eefC5a80d6E87c3B9C650f7Ae48E;
    address internal constant UNISWAP_V3_QUOTER_V2 = 0xf0c802DCb0cF1C4f7B953756b49D940EED190221;

    address internal constant FEED_ETH_USD = 0x694AA1769357215DE4FAC081bf1f309aDC325306;
    address internal constant FEED_BTC_USD = 0x1b44F3514812d835EB1BDB0acB33d3fA3351Ee43;
    address internal constant FEED_DAI_USD = 0x14866185B1962B63C3Ea9E03Bc1da838bab34C19;
    address internal constant FEED_USDC_USD = 0xA2F78ab2355fe2f984D808B5CeE7FD0A93D5270E;

    uint256[3] internal TARGET_WEIGHTS = [uint256(4000), 4000, 2000];

    struct Addresses {
        address weth;
        address wbtc;
        address dai;
        address usdc;
        address oracle;
        address vault;
        address router;
    }

    struct Flags {
        bool wethDeployed;
        bool wbtcDeployed;
        bool daiDeployed;
        bool usdcDeployed;
        bool oracleDeployed;
        bool vaultDeployed;
        bool routerDeployed;
        bool vaultInitialized;
        bool feedsConfigured;
    }

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        Addresses memory addrs = _sanitize(_loadAddresses());
        Flags memory flags;

        vm.startBroadcast(deployerPrivateKey);

        {
            address envWeth = _envOrAddress("WETH_ADDR");
            if (envWeth != address(0)) {
                addrs.weth = envWeth;
            }
            require(addrs.weth != address(0), "WETH_ADDR required or set in deployments file");
        }

        (addrs.wbtc, flags.wbtcDeployed) = _getOrDeployMock(
            addrs.wbtc,
            _envOrAddress("WBTC_ADDR"),
            "MockWBTC",
            abi.encodePacked(type(MockERC20).creationCode, abi.encode("Mock Wrapped BTC", "WBTC", 8))
        );
        (addrs.dai, flags.daiDeployed) = _getOrDeployMock(
            addrs.dai,
            _envOrAddress("DAI_ADDR"),
            "MockDAI",
            abi.encodePacked(type(MockERC20).creationCode, abi.encode("Mock DAI", "DAI", 18))
        );
        (addrs.usdc, flags.usdcDeployed) = _getOrDeployMock(
            addrs.usdc,
            _envOrAddress("USDC_ADDR"),
            "MockUSDC",
            abi.encodePacked(type(MockERC20).creationCode, abi.encode("Mock USDC", "USDC", 6))
        );

        if (addrs.oracle == address(0)) {
            addrs.oracle = address(new PriceOracle());
            flags.oracleDeployed = true;
        }

        PriceOracle oracle = PriceOracle(addrs.oracle);
        if (oracle.owner() == deployer) {
            oracle.setPriceFeed(addrs.weth, FEED_ETH_USD);
            oracle.setPriceFeed(addrs.wbtc, FEED_BTC_USD);
            oracle.setPriceFeed(addrs.dai, FEED_DAI_USD);
            oracle.setPriceFeed(addrs.usdc, FEED_USDC_USD);
            uint256 maxAge = vm.envOr("MAX_PRICE_AGE", oracle.maxPriceAge());
            if (maxAge != oracle.maxPriceAge()) {
                oracle.setMaxPriceAge(maxAge);
            }
            flags.feedsConfigured = true;
        } else {
            console2.log("skip price feeds: deployer not owner (%s)", oracle.owner());
        }

        if (addrs.vault == address(0)) {
            addrs.vault = address(new OnChainETFVault(addrs.weth, addrs.usdc, UNISWAP_V3_ROUTER, addrs.oracle));
            flags.vaultDeployed = true;
        }
        OnChainETFVault vault = OnChainETFVault(addrs.vault);

        if (vm.envOr("MINT_MOCKS", true)) {
            _mintIfMock(addrs, deployer);
        }

        if (addrs.router == address(0)) {
            addrs.router = address(
                new OnChainETFRouter(addrs.vault, addrs.weth, addrs.usdc, UNISWAP_V3_ROUTER, UNISWAP_V3_QUOTER_V2)
            );
            flags.routerDeployed = true;
        }

        address[] memory assetsCurrent = vault.getAssets();
        if (assetsCurrent.length == 0) {
            address[] memory assets = new address[](3);
            assets[0] = addrs.weth;
            assets[1] = addrs.wbtc;
            assets[2] = addrs.dai;

            address[] memory feeds = new address[](3);
            feeds[0] = FEED_ETH_USD;
            feeds[1] = FEED_BTC_USD;
            feeds[2] = FEED_DAI_USD;

            bool allowStale = vm.envOr("ALLOW_STALE_PRICE", true);
            uint256[] memory initialAmounts = _calcInitialAmounts(assets, feeds, TARGET_WEIGHTS, allowStale);

            vault.initialize(assets, initialAmounts, _toDynamic(TARGET_WEIGHTS), deployer);
            flags.vaultInitialized = true;
        }

        vm.stopBroadcast();

        _writeAddresses(addrs);
        _log(addrs, flags, deployer);
    }

    function _getOrDeployMock(address recorded, address fromEnv, string memory label, bytes memory creationCode)
        internal
        returns (address addr, bool deployed)
    {
        if (fromEnv != address(0)) {
            addr = fromEnv;
        } else if (recorded != address(0)) {
            addr = recorded;
        } else {
            bytes memory bytecode = creationCode;
            bytes32 salt = keccak256(abi.encodePacked(label));
            assembly {
                addr := create2(0, add(bytecode, 0x20), mload(bytecode), salt)
            }
            require(addr != address(0), "deploy failed");
            deployed = true;
        }
    }

    function _calcInitialAmounts(
        address[] memory assets,
        address[] memory feeds,
        uint256[3] memory weights,
        bool allowStale
    ) internal view returns (uint256[] memory amounts) {
        amounts = new uint256[](assets.length);

        for (uint256 i = 0; i < assets.length; i++) {
            AggregatorV3Interface feed = AggregatorV3Interface(feeds[i]);
            (, int256 answer,, uint256 updatedAt,) = feed.latestRoundData();
            require(answer > 0, "invalid price");
            if (!allowStale) {
                require(block.timestamp - updatedAt < 1 hours, "stale price");
            }

            uint8 priceDecimals = feed.decimals();
            uint8 tokenDecimals = IERC20Metadata(assets[i]).decimals();

            uint256 price18 = _to18(uint256(answer), priceDecimals);
            uint256 assetUsd = (SHARE_VALUE_USD * weights[i]) / 10000;

            amounts[i] = (assetUsd * (10 ** tokenDecimals)) / price18;
        }
    }

    function _to18(uint256 value, uint8 decimals_) internal pure returns (uint256) {
        if (decimals_ == 18) return value;
        if (decimals_ < 18) return value * (10 ** (18 - decimals_));
        return value / (10 ** (decimals_ - 18));
    }

    function _toDynamic(uint256[3] memory data) internal pure returns (uint256[] memory out) {
        out = new uint256[](3);
        for (uint256 i = 0; i < 3; i++) {
            out[i] = data[i];
        }
    }

    function _loadAddresses() internal view returns (Addresses memory a) {
        if (!vm.isFile(DEPLOY_PATH)) {
            return a;
        }
        string memory json = vm.readFile(DEPLOY_PATH);

        a.weth = _readOptionalAddress(json, ".weth");
        if (a.weth == address(0)) {
            a.weth = _readOptionalAddress(json, ".addrs.weth");
        }

        a.wbtc = _readOptionalAddress(json, ".wbtc");
        if (a.wbtc == address(0)) {
            a.wbtc = _readOptionalAddress(json, ".addrs.wbtc");
        }

        a.dai = _readOptionalAddress(json, ".dai");
        if (a.dai == address(0)) {
            a.dai = _readOptionalAddress(json, ".addrs.dai");
        }

        a.usdc = _readOptionalAddress(json, ".usdc");
        if (a.usdc == address(0)) {
            a.usdc = _readOptionalAddress(json, ".addrs.usdc");
        }

        a.oracle = _readOptionalAddress(json, ".oracle");
        if (a.oracle == address(0)) {
            a.oracle = _readOptionalAddress(json, ".addrs.oracle");
        }

        a.vault = _readOptionalAddress(json, ".vault");
        if (a.vault == address(0)) {
            a.vault = _readOptionalAddress(json, ".addrs.vault");
        }

        a.router = _readOptionalAddress(json, ".router");
        if (a.router == address(0)) {
            a.router = _readOptionalAddress(json, ".addrs.router");
        }
    }

    function _writeAddresses(Addresses memory a) internal {
        string memory json = vm.serializeAddress("addrs", "weth", a.weth);
        json = vm.serializeAddress("addrs", "wbtc", a.wbtc);
        json = vm.serializeAddress("addrs", "dai", a.dai);
        json = vm.serializeAddress("addrs", "usdc", a.usdc);
        json = vm.serializeAddress("addrs", "oracle", a.oracle);
        json = vm.serializeAddress("addrs", "vault", a.vault);
        json = vm.serializeAddress("addrs", "router", a.router);
        vm.writeJson(json, DEPLOY_PATH);
    }

    function _readOptionalAddress(string memory json, string memory path) internal pure returns (address result) {
        try vm.parseJsonAddress(json, path) returns (address parsed) {
            result = parsed;
        } catch {
            result = address(0);
        }
    }

    function _envOrAddress(string memory key) internal view returns (address) {
        return vm.envOr(key, address(0));
    }

    function _log(Addresses memory a, Flags memory f, address deployer) internal view {
        console2.log("=== Deployment Summary (idempotent) ===");
        console2.log("Deployer:           %s", deployer);
        console2.log("WETH (external):    %s", a.weth);
        console2.log("MockWBTC:           %s %s", a.wbtc, f.wbtcDeployed ? "(new)" : "(reuse)");
        console2.log("MockDAI:            %s %s", a.dai, f.daiDeployed ? "(new)" : "(reuse)");
        console2.log("MockUSDC:           %s %s", a.usdc, f.usdcDeployed ? "(new)" : "(reuse)");
        console2.log("PriceOracle:        %s %s", a.oracle, f.oracleDeployed ? "(new)" : "(reuse)");
        console2.log("OnChainETFVault:    %s %s", a.vault, f.vaultDeployed ? "(new)" : "(reuse)");
        console2.log("OnChainETFRouter:   %s %s", a.router, f.routerDeployed ? "(new)" : "(reuse)");
        console2.log("Feeds configured:   %s", f.feedsConfigured ? "yes" : "no (not owner)");
        console2.log("Vault initialized:  %s", f.vaultInitialized ? "yes" : "skip (already)");
        console2.log("Saved to:           %s", DEPLOY_PATH);
    }

    function _sanitize(Addresses memory a) internal view returns (Addresses memory s) {
        s = a;
        if (a.weth.code.length == 0) s.weth = address(0);
        if (a.wbtc.code.length == 0) s.wbtc = address(0);
        if (a.dai.code.length == 0) s.dai = address(0);
        if (a.usdc.code.length == 0) s.usdc = address(0);
        if (a.oracle.code.length == 0) s.oracle = address(0);
        if (a.vault.code.length == 0) s.vault = address(0);
        if (a.router.code.length == 0) s.router = address(0);
    }

    function _mintIfMock(Addresses memory a, address to) internal {
        uint256 wethAmt = 1_000 ether;
        uint256 daiAmt = 100_000 ether;
        uint256 usdcAmt = 100_000 * 1e6;
        uint256 wbtcAmt = 100 * 1e8;

        try MockERC20(a.weth).mint(to, wethAmt) {} catch {}
        try MockERC20(a.dai).mint(to, daiAmt) {} catch {}
        try MockERC20(a.usdc).mint(to, usdcAmt) {} catch {}
        try MockERC20(a.wbtc).mint(to, wbtcAmt) {} catch {}
    }
}
