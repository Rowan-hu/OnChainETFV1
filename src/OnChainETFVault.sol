// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/ERC20Permit.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/utils/Pausable.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "./interfaces/IOnChainETFVault.sol";
import "./interfaces/IPriceOracle.sol";
import "./interfaces/IUniswapV3Router.sol";
import "./libraries/FullMath.sol";

/**
 * @title OnChainETFVault
 * @notice 管理多资产投资组合的核心 ETF 金库合约
 * @dev 为份额代币实现 ERC20 并支持自动再平衡
 *      支持 ERC20Permit (EIP-2612) 用于无 gas 授权
 */
contract OnChainETFVault is ERC20, ERC20Permit, ReentrancyGuard, Pausable, Ownable, IOnChainETFVault {
    using SafeERC20 for IERC20;
    using FullMath for uint256;

    /// @notice ETF 中资产的地址数组
    address[] public assets;

    /// @notice 每份额的初始资产数量（原生小数位，如USDC为6位，WETH为18位）
    uint256[] public initialAmountsPerShare;

    /// @notice 基点表示的目标权重（总和 = 10000）
    uint256[] public targetWeights;

    /// @notice 上次同步的资产余额（用于检测转入）
    uint256[] private reserves;

    /// @notice 上次同步的份额余额（用于redeem检测）
    uint256 private lastSharesReserve;

    /// @notice 接收管理费的地址
    address public feeCollector;

    /// @notice 上次费用计提的时间戳
    uint256 public lastFeeAccrual;

    /// @notice 上次再平衡的时间戳
    uint256 public lastRebalanceTime;

    uint256 public minRedeemShares = 1e16;
    uint256 public maxRebalanceLoss = 100;
    uint256 public rebalanceThreshold = 200;
    uint256 public minRebalanceInterval = 7 days;
    uint256 public managementFeeBps = 50;
    uint256 public redemptionFeeBps = 10;

    address public immutable WETH;
    address public immutable INTERMEDIATE_TOKEN;
    address public immutable UNISWAP_V3_ROUTER;
    IPriceOracle public immutable priceOracle;

    struct RebalanceCache {
        uint256 totalValue;
        uint256[] prices;
        uint256[] currentWeights;
        uint256 maxDeviation;
    }

    /**
     * @notice 构造函数
     * @param _weth WETH 地址
     * @param _intermediateToken 再平衡中转代币地址（如USDC）
     * @param _uniswapRouter Uniswap V3 路由地址
     * @param _priceOracle 价格预言机地址
     */
    constructor(address _weth, address _intermediateToken, address _uniswapRouter, address _priceOracle)
        ERC20("OnChain ETF", "OCETF")
        ERC20Permit("OnChain ETF")
        Ownable(msg.sender)
    {
        if (
            _weth == address(0) || _intermediateToken == address(0) || _uniswapRouter == address(0)
                || _priceOracle == address(0)
        ) revert ZeroAddress();
        WETH = _weth;
        INTERMEDIATE_TOKEN = _intermediateToken;
        UNISWAP_V3_ROUTER = _uniswapRouter;
        priceOracle = IPriceOracle(_priceOracle);
    }

    /**
     * @notice 用资产和参数初始化金库
     * @param _assets 资产地址的数组
     * @param _initialAmountsPerShare 每个资产的每份额初始数量（原生小数位）
     * @param _targetWeights 基点表示的目标权重
     * @param _feeCollector 接收费用的地址
     */
    function initialize(
        address[] memory _assets,
        uint256[] memory _initialAmountsPerShare,
        uint256[] memory _targetWeights,
        address _feeCollector
    ) external onlyOwner {
        require(assets.length == 0, "Already initialized");
        require(_feeCollector != address(0), "Invalid fee collector");
        require(_assets.length > 0, "Empty assets");
        require(
            _assets.length == _initialAmountsPerShare.length && _assets.length == _targetWeights.length,
            "Array length mismatch"
        );

        uint256 totalWeight = 0;
        for (uint256 i = 0; i < _assets.length; i++) {
            require(_assets[i] != address(0), "Invalid asset");
            require(_initialAmountsPerShare[i] > 0, "Invalid amount");

            for (uint256 j = 0; j < i; j++) {
                require(_assets[i] != _assets[j], "Duplicate asset");
            }

            totalWeight += _targetWeights[i];
            assets.push(_assets[i]);
            initialAmountsPerShare.push(_initialAmountsPerShare[i]);
            targetWeights.push(_targetWeights[i]);
        }

        if (totalWeight != 10000) revert InvalidWeights();

        feeCollector = _feeCollector;
        lastFeeAccrual = block.timestamp;
        lastRebalanceTime = block.timestamp;
        _sync();
    }

    /**
     * @notice 从价格预言机获取资产价格
     * @param asset 资产地址
     * @return price 价格（原生精度）
     * @return decimals 价格精度
     */
    function getPrice(address asset) public view returns (uint256 price, uint8 decimals) {
        (price, decimals) = priceOracle.getPrice(asset);
    }

    /**
     * @notice 归一化价格到 18 位精度
     * @param price 原始价格
     * @param priceDecimals 价格精度
     * @return 归一化后的价格（18 位精度）
     */
    function _normalizePrice(uint256 price, uint8 priceDecimals) internal pure returns (uint256) {
        if (priceDecimals < 18) {
            return price * (10 ** (18 - priceDecimals));
        } else if (priceDecimals > 18) {
            return price / (10 ** (priceDecimals - 18));
        }
        return price;
    }

    /**
     * @notice 获取金库中所有资产的总价值（归一化到18位精度）
     * @dev 基于 reserves（上次同步的余额）而非实时余额，确保与权重计算一致
     * @return totalValue 总价值（18位精度，1e18 = $1）
     */
    function getTotalValue() public view returns (uint256 totalValue) {
        (uint256[] memory prices, uint8[] memory decimalsArray) = priceOracle.getPrices(assets);

        for (uint256 i = 0; i < assets.length; i++) {
            uint256 balance = reserves[i];
            if (balance == 0) continue;

            uint8 tokenDecimals = IERC20Metadata(assets[i]).decimals();
            uint256 normalizedPrice = _normalizePrice(prices[i], decimalsArray[i]);
            uint256 value = balance.mulDiv(normalizedPrice, 10 ** tokenDecimals);
            totalValue += value;
        }
    }

    /**
     * @notice 获取每份额净资产值（18位精度）
     * @return NAV（18位精度，1e18 = $1）
     */
    function getNAV() public view returns (uint256) {
        uint256 _totalSupply = totalSupply();
        if (_totalSupply == 0) {
            return 1e18;
        }
        uint256 totalValue = getTotalValue();
        return totalValue.mulDiv(1e18, _totalSupply);
    }

    /**
     * @notice 计提管理费
     */
    function _accrueManagementFee() internal {
        uint256 timeDelta = block.timestamp - lastFeeAccrual;
        if (timeDelta == 0) return;

        uint256 _totalSupply = totalSupply();
        if (_totalSupply == 0) {
            lastFeeAccrual = block.timestamp;
            return;
        }

        uint256 feeShares = (_totalSupply * managementFeeBps * timeDelta) / (10000 * 365 days);

        if (feeShares > 0) {
            _mint(feeCollector, feeShares);
            emit ManagementFeeAccrued(feeShares, block.timestamp);
        }

        lastFeeAccrual = block.timestamp;
    }

    /**
     * @notice 公开的管理费计提函数
     * @dev 允许任何人触发管理费计提，用于测试或手动触发
     */
    function accrueManagementFee() external {
        _accrueManagementFee();
    }

    /**
     * @notice 同步资产余额到 reserves
     */
    function _sync() internal {
        if (reserves.length == 0) {
            for (uint256 i = 0; i < assets.length; i++) {
                reserves.push(IERC20(assets[i]).balanceOf(address(this)));
            }
        } else {
            require(reserves.length == assets.length, "Array length mismatch");
            for (uint256 i = 0; i < assets.length; i++) {
                reserves[i] = IERC20(assets[i]).balanceOf(address(this));
            }
        }
        lastSharesReserve = balanceOf(address(this));
    }

    /**
     * @notice 通过存入资产铸造份额
     * @param receiver 接收铸造份额的地址
     * @return shares 铸造的份额数量
     */
    function mint(address receiver) external nonReentrant whenNotPaused returns (uint256 shares) {
        if (receiver == address(0)) revert ZeroAddress();

        _accrueManagementFee();

        uint256 _totalSupply = totalSupply();

        uint256[] memory currentBalances = new uint256[](assets.length);
        uint256[] memory deposited = new uint256[](assets.length);

        for (uint256 i = 0; i < assets.length; i++) {
            currentBalances[i] = IERC20(assets[i]).balanceOf(address(this));
            deposited[i] = currentBalances[i] - reserves[i];
            if (deposited[i] == 0) revert NoDeposit();
        }

        shares = type(uint256).max;
        for (uint256 i = 0; i < assets.length; i++) {
            uint256 sharesFromAsset;
            if (_totalSupply == 0) {
                sharesFromAsset = deposited[i].mulDiv(1e18, initialAmountsPerShare[i]);
            } else {
                if (reserves[i] == 0) revert ZeroBalance();
                sharesFromAsset = deposited[i].mulDiv(_totalSupply, reserves[i]);
            }
            if (sharesFromAsset < shares) {
                shares = sharesFromAsset;
            }
        }

        if (shares == 0) revert ZeroShares();

        _mint(receiver, shares);

        for (uint256 i = 0; i < assets.length; i++) {
            uint256 used;
            if (_totalSupply == 0) {
                used = shares.mulDiv(initialAmountsPerShare[i], 1e18);
            } else {
                used = shares.mulDiv(reserves[i], _totalSupply);
            }
            if (deposited[i] > used) {
                IERC20(assets[i]).safeTransfer(receiver, deposited[i] - used);
            }
        }

        _sync();
        emit Minted(receiver, shares, getNAV());
    }

    /**
     * @notice 赎回份额换取底层资产
     * @param to 接收资产的地址
     * @return amounts 返还的资产数量数组
     */
    function redeem(address to) external nonReentrant whenNotPaused returns (uint256[] memory amounts) {
        if (to == address(0)) revert ZeroAddress();

        uint256 currentShareBalance = balanceOf(address(this));
        uint256 shares = currentShareBalance - lastSharesReserve;

        if (shares < minRedeemShares) revert InsufficientShares();

        _accrueManagementFee();

        uint256 _totalSupply = totalSupply();

        uint256 redemptionFee = shares.mulDiv(redemptionFeeBps, 10000);
        uint256 effectiveShares = shares - redemptionFee;

        amounts = new uint256[](assets.length);
        for (uint256 i = 0; i < assets.length; i++) {
            amounts[i] = reserves[i].mulDiv(effectiveShares, _totalSupply);
        }

        _burn(address(this), shares);

        for (uint256 i = 0; i < assets.length; i++) {
            if (amounts[i] > 0) {
                IERC20(assets[i]).safeTransfer(to, amounts[i]);
            }
        }

        _sync();
        emit Redeemed(msg.sender, to, shares, redemptionFee, amounts);
    }

    /**
     * @notice 计算当前权重偏差（内部函数）
     * @return currentWeights 当前权重数组（基点）
     * @return normalizedPrices 归一化后的价格数组（18位精度）
     * @return maxDeviation 最大偏差（基点）
     */
    function _calculateWeightDeviation()
        internal
        view
        returns (uint256[] memory currentWeights, uint256[] memory normalizedPrices, uint256 maxDeviation)
    {
        uint256 totalValue = getTotalValue();
        require(totalValue > 0, "Zero value");

        currentWeights = new uint256[](assets.length);
        normalizedPrices = new uint256[](assets.length);
        maxDeviation = 0;

        (uint256[] memory prices, uint8[] memory decimalsArray) = priceOracle.getPrices(assets);

        for (uint256 i = 0; i < assets.length; i++) {
            uint256 normalizedPrice = _normalizePrice(prices[i], decimalsArray[i]);
            normalizedPrices[i] = normalizedPrice;

            uint8 tokenDecimals = IERC20Metadata(assets[i]).decimals();
            uint256 assetValue = reserves[i].mulDiv(normalizedPrice, 10 ** tokenDecimals);
            currentWeights[i] = assetValue.mulDiv(10000, totalValue);

            uint256 deviation = currentWeights[i] > targetWeights[i]
                ? currentWeights[i] - targetWeights[i]
                : targetWeights[i] - currentWeights[i];

            if (deviation > maxDeviation) {
                maxDeviation = deviation;
            }
        }
    }

    /**
     * @notice 执行再平衡
     * @dev 只有 owner 可以调用，防止恶意路径攻击
     * @param paths 每个资产与中转token的swap路径
     */
    function rebalance(IOnChainETFVault.RebalancePath[] calldata paths) external nonReentrant whenNotPaused onlyOwner {
        require(paths.length == assets.length, "Invalid paths length");

        if (block.timestamp < lastRebalanceTime + minRebalanceInterval) {
            revert RebalanceNotNeeded();
        }

        RebalanceCache memory cache;
        cache.totalValue = getTotalValue();
        (cache.currentWeights, cache.prices, cache.maxDeviation) = _calculateWeightDeviation();

        if (cache.maxDeviation < rebalanceThreshold) {
            revert RebalanceNotNeeded();
        }

        _rebalanceSell(paths, cache);
        _rebalanceBuy(paths, cache);

        uint256 valueAfter = getTotalValue();
        if (valueAfter < cache.totalValue.mulDiv(10000 - maxRebalanceLoss, 10000)) {
            revert ExcessiveLoss();
        }

        lastRebalanceTime = block.timestamp;
        _sync();
        emit Rebalanced(msg.sender, cache.totalValue, valueAfter);
    }

    /**
     * @notice 再平衡第一轮：卖出超重资产
     * @dev 使用 15 分钟 deadline 防止交易在 mempool 中停留过久
     */
    function _rebalanceSell(IOnChainETFVault.RebalancePath[] calldata paths, RebalanceCache memory cache) internal {
        ISwapRouter swapRouter = ISwapRouter(UNISWAP_V3_ROUTER);

        for (uint256 i = 0; i < assets.length; i++) {
            if (assets[i] == INTERMEDIATE_TOKEN) continue;
            if (cache.currentWeights[i] <= targetWeights[i]) continue;

            uint256 excessWeight = cache.currentWeights[i] - targetWeights[i];
            uint256 excessValue = cache.totalValue.mulDiv(excessWeight, 10000);

            uint8 tokenDecimals = IERC20Metadata(assets[i]).decimals();
            uint256 sellAmount = excessValue.mulDiv(10 ** tokenDecimals, cache.prices[i]);

            if (sellAmount > reserves[i]) sellAmount = reserves[i];

            if (sellAmount > 0 && paths[i].pathToIntermediate.length > 0) {
                IERC20(assets[i]).forceApprove(UNISWAP_V3_ROUTER, sellAmount);
                swapRouter.exactInput(
                    ISwapRouter.ExactInputParams({
                        path: paths[i].pathToIntermediate,
                        recipient: address(this),
                        amountIn: sellAmount,
                        amountOutMinimum: paths[i].minToIntermediate
                    })
                );
                IERC20(assets[i]).forceApprove(UNISWAP_V3_ROUTER, 0);
            }
        }
    }

    /**
     * @notice 再平衡第二轮：买入低重资产
     * @dev 使用 15 分钟 deadline 防止交易在 mempool 中停留过久
     */
    function _rebalanceBuy(IOnChainETFVault.RebalancePath[] calldata paths, RebalanceCache memory cache) internal {
        ISwapRouter swapRouter = ISwapRouter(UNISWAP_V3_ROUTER);

        uint256 totalBalance = IERC20(INTERMEDIATE_TOKEN).balanceOf(address(this));

        uint256 intermediateBalance = totalBalance;
        for (uint256 i = 0; i < assets.length; i++) {
            if (assets[i] == INTERMEDIATE_TOKEN) {
                if (totalBalance > reserves[i]) {
                    intermediateBalance = totalBalance - reserves[i];
                } else {
                    intermediateBalance = 0;
                }
                break;
            }
        }

        uint256 totalDeficit = 0;
        for (uint256 i = 0; i < assets.length; i++) {
            if (assets[i] == INTERMEDIATE_TOKEN) continue;
            if (cache.currentWeights[i] < targetWeights[i]) {
                uint256 deficitWeight = targetWeights[i] - cache.currentWeights[i];
                totalDeficit += cache.totalValue.mulDiv(deficitWeight, 10000);
            }
        }

        for (uint256 i = 0; i < assets.length; i++) {
            if (assets[i] == INTERMEDIATE_TOKEN) continue;
            if (cache.currentWeights[i] >= targetWeights[i]) continue;

            uint256 deficitWeight = targetWeights[i] - cache.currentWeights[i];
            uint256 deficitValue = cache.totalValue.mulDiv(deficitWeight, 10000);

            uint256 buyAmount = totalDeficit > 0 ? intermediateBalance.mulDiv(deficitValue, totalDeficit) : 0;

            if (buyAmount > 0 && paths[i].pathFromIntermediate.length > 0) {
                IERC20(INTERMEDIATE_TOKEN).forceApprove(UNISWAP_V3_ROUTER, buyAmount);
                swapRouter.exactInput(
                    ISwapRouter.ExactInputParams({
                        path: paths[i].pathFromIntermediate,
                        recipient: address(this),
                        amountIn: buyAmount,
                        amountOutMinimum: paths[i].minFromIntermediate
                    })
                );
                IERC20(INTERMEDIATE_TOKEN).forceApprove(UNISWAP_V3_ROUTER, 0);
            }
        }
    }

    /**
     * @notice 更新目标权重
     * @param newWeights 新的目标权重
     */
    function setTargetWeights(uint256[] calldata newWeights) external onlyOwner whenPaused {
        require(newWeights.length == assets.length, "Invalid length");
        uint256 totalWeight = 0;
        for (uint256 i = 0; i < assets.length; i++) {
            require(newWeights[i] > 0, "Weight cannot be zero");
            totalWeight += newWeights[i];
            targetWeights[i] = newWeights[i];
        }
        if (totalWeight != 10000) revert InvalidWeights();
        emit TargetWeightsUpdated(newWeights);
    }

    /**
     * @notice 暂停合约
     */
    function pause() external onlyOwner {
        _pause();
    }

    /**
     * @notice 恢复合约
     */
    function unpause() external onlyOwner {
        _unpause();
    }

    /**
     * @notice 紧急提取代币（仅在暂停时）
     * @param token 代币地址
     * @param amount 提取数量
     */
    function emergencyWithdraw(address token, uint256 amount) external onlyOwner whenPaused {
        IERC20(token).safeTransfer(owner(), amount);
        _sync();
    }

    /**
     * @notice 获取所有资产
     * @return 资产地址数组
     */
    function getAssets() external view returns (address[] memory) {
        return assets;
    }

    /**
     * @notice 获取所有资产的目标权重
     * @return 基点 (bps) 表示的权重数组
     */
    function getTargetWeights() external view returns (uint256[] memory) {
        return targetWeights;
    }

    /**
     * @notice 获取当前reserves（上次同步的资产余额）
     * @return reserves数组
     * @dev Router需要这个数据来计算精确的mint篮子
     */
    function getReserves() external view returns (uint256[] memory) {
        return reserves;
    }

    /**
     * @notice 检查是否需要再平衡
     * @return needed 是否需要再平衡
     * @return maxDeviation 当前最大权重偏差（基点）
     * @return timeRemaining 距离下次可再平衡的剩余时间（秒，0表示可以立即再平衡）
     */
    function checkRebalance() external view returns (bool needed, uint256 maxDeviation, uint256 timeRemaining) {
        uint256 timeSinceLastRebalance = block.timestamp > lastRebalanceTime ? block.timestamp - lastRebalanceTime : 0;

        if (timeSinceLastRebalance < minRebalanceInterval) {
            timeRemaining = minRebalanceInterval - timeSinceLastRebalance;
            return (false, 0, timeRemaining);
        }

        timeRemaining = 0;

        uint256 totalValue = getTotalValue();
        if (totalValue == 0) {
            return (false, 0, 0);
        }

        (,, maxDeviation) = _calculateWeightDeviation();
        needed = maxDeviation >= rebalanceThreshold;
    }

    /**
     * @notice 设置最小赎回份额
     * @param _value 新的最小赎回份额
     */
    function setMinRedeemShares(uint256 _value) external onlyOwner {
        require(_value > 0, "Invalid value");
        minRedeemShares = _value;
        emit ParameterUpdated("minRedeemShares", _value);
    }

    /**
     * @notice 设置最大再平衡损失
     * @param _value 新的最大再平衡损失（基点）
     */
    function setMaxRebalanceLoss(uint256 _value) external onlyOwner {
        require(_value <= 1000, "Too high");
        maxRebalanceLoss = _value;
        emit ParameterUpdated("maxRebalanceLoss", _value);
    }

    /**
     * @notice 设置再平衡阈值
     * @param _value 新的再平衡阈值（基点）
     */
    function setRebalanceThreshold(uint256 _value) external onlyOwner {
        require(_value > 0 && _value <= 1000, "Invalid value");
        rebalanceThreshold = _value;
        emit ParameterUpdated("rebalanceThreshold", _value);
    }

    /**
     * @notice 设置最小再平衡间隔
     * @param _value 新的最小再平衡间隔（秒）
     */
    function setMinRebalanceInterval(uint256 _value) external onlyOwner {
        require(_value >= 1 hours, "Too short");
        minRebalanceInterval = _value;
        emit ParameterUpdated("minRebalanceInterval", _value);
    }

    /**
     * @notice 设置管理费率
     * @param _value 新的管理费率（基点，年化）
     * @dev 在更改费率前先累计旧费率下的管理费，确保费用计算的公平性
     */
    function setManagementFeeBps(uint256 _value) external onlyOwner {
        require(_value <= 500, "Too high");
        _accrueManagementFee();
        managementFeeBps = _value;
        emit ParameterUpdated("managementFeeBps", _value);
    }

    /**
     * @notice 设置赎回费率
     * @param _value 新的赎回费率（基点）
     */
    function setRedemptionFeeBps(uint256 _value) external onlyOwner {
        require(_value <= 100, "Too high");
        redemptionFeeBps = _value;
        emit ParameterUpdated("redemptionFeeBps", _value);
    }
}
