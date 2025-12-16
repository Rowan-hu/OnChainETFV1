// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/utils/Pausable.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "./interfaces/IOnChainETFVault.sol";
import "./interfaces/IOnChainETFRouter.sol";
import {ISwapRouter, IWETH} from "./interfaces/IUniswapV3Router.sol";
import {IQuoterV2} from "./interfaces/IQuoterV2.sol";
import "./libraries/FullMath.sol";

/**
 * @title OnChainETFRouter
 * @notice ETF便捷路由合约 - MVP版本（ExactOutput模式）
 * @dev 无状态设计，动态读取vault数据，解决资产退款问题
 */
contract OnChainETFRouter is IOnChainETFRouter, ReentrancyGuard, Pausable, Ownable {
    using SafeERC20 for IERC20;
    using FullMath for uint256;

    IOnChainETFVault public immutable vault;
    address public immutable WETH;
    address public immutable USDC;
    ISwapRouter public immutable swapRouter;
    IQuoterV2 public immutable quoter;

    /// @notice 份额验证的容忍度（基点）
    uint256 public toleranceBps = 100;

    /// @notice 最小容忍度（wei）
    uint256 public minTolerance = 100;

    /**
     * @notice 构造函数
     * @param _vault Vault 合约地址
     * @param _weth WETH 地址
     * @param _usdc USDC 地址
     * @param _swapRouter Uniswap V3 路由地址
     * @param _quoter Uniswap V3 QuoterV2 地址（view-quoter-v3）
     */
    constructor(address _vault, address _weth, address _usdc, address _swapRouter, address _quoter)
        Ownable(msg.sender)
    {
        require(_vault != address(0), "Invalid vault");
        require(_weth != address(0), "Invalid WETH");
        require(_usdc != address(0), "Invalid USDC");
        require(_swapRouter != address(0), "Invalid router");
        require(_quoter != address(0), "Invalid quoter");

        vault = IOnChainETFVault(_vault);
        vault.getAssets();

        WETH = _weth;
        USDC = _usdc;
        swapRouter = ISwapRouter(_swapRouter);
        quoter = IQuoterV2(_quoter);
    }

    /**
     * @notice 预估铸造份额需要的资产数量
     * @param sharesToMint 要铸造的份额
     * @return assets 资产地址数组
     * @return amounts 需要的资产数量
     * @dev 基于上次同步的 reserves，可能与实际需求略有差异
     *      建议在调用 mint 前再次查询以获取最新数据
     */
    function previewMint(uint256 sharesToMint)
        external
        view
        returns (address[] memory assets, uint256[] memory amounts)
    {
        return _calculateNeededAssets(sharesToMint);
    }

    /**
     * @notice 预估铸造份额需要的 USDC 成本
     * @param sharesToMint 要铸造的份额数量
     * @param swapPaths swap 路径数组（与 mintExactShares 相同格式）
     * @return estimatedUsdcCost 预估的 USDC 成本
     * @dev 使用 Uniswap view-quoter-v3 进行报价，结果为估算值
     *      实际成本可能因滑点、价格波动而不同
     *      view 函数，查询完全免费，无需 gas
     */
    function quoteMintCost(uint256 sharesToMint, bytes[] calldata swapPaths)
        external
        view
        returns (uint256 estimatedUsdcCost)
    {
        (address[] memory assets, uint256[] memory amounts) = _calculateNeededAssets(sharesToMint);
        require(swapPaths.length == assets.length, "Invalid paths length");

        for (uint256 i = 0; i < assets.length; i++) {
            if (assets[i] == USDC) {
                estimatedUsdcCost += amounts[i];
            } else {
                require(swapPaths[i].length > 0, "Missing swap path");
                (uint256 usdcNeeded,,,) = quoter.quoteExactOutput(swapPaths[i], amounts[i]);
                estimatedUsdcCost += usdcNeeded;
            }
        }
    }

    /**
     * @notice 预估赎回份额能获得的目标代币数量
     * @param sharesToRedeem 要赎回的份额数量
     * @param tokenOut 目标代币地址（address(0) = ETH）
     * @param swapPaths swap 路径数组（与 redeemToToken 相同格式）
     * @return estimatedOutput 预估的目标代币数量
     * @dev 使用 Uniswap view-quoter-v3 进行报价，结果为估算值
     *      实际输出可能因滑点、价格波动而不同
     *      view 函数，查询完全免费，无需 gas
     */
    function quoteRedeemOutput(uint256 sharesToRedeem, address tokenOut, bytes[] calldata swapPaths)
        external
        view
        returns (uint256 estimatedOutput)
    {
        require(sharesToRedeem > 0, "Zero shares");

        address[] memory assets = vault.getAssets();
        uint256[] memory reserves = vault.getReserves();
        uint256 totalSupply = IERC20(address(vault)).totalSupply();

        require(swapPaths.length == assets.length, "Invalid paths length");
        require(totalSupply > 0, "No shares");

        uint256 redemptionFeeBps = vault.redemptionFeeBps();
        uint256 redemptionFee = sharesToRedeem.mulDiv(redemptionFeeBps, 10000);
        uint256 effectiveShares = sharesToRedeem - redemptionFee;

        for (uint256 i = 0; i < assets.length; i++) {
            uint256 assetAmount = reserves[i].mulDiv(effectiveShares, totalSupply);
            if (assetAmount == 0) continue;

            address targetToken = tokenOut == address(0) ? WETH : tokenOut;

            if (assets[i] == targetToken) {
                estimatedOutput += assetAmount;
            } else {
                require(swapPaths[i].length > 0, "Missing swap path");
                (uint256 outputAmount,,,) = quoter.quoteExactInput(swapPaths[i], assetAmount);
                estimatedOutput += outputAmount;
            }
        }
    }

    /**
     * @notice 计算铸造指定份额需要的精确资产数量
     * @param sharesToMint 要铸造的份额数量
     * @return assets 资产地址数组
     * @return amounts 需要的精确资产数量数组
     */
    function _calculateNeededAssets(uint256 sharesToMint)
        internal
        view
        returns (address[] memory assets, uint256[] memory amounts)
    {
        require(sharesToMint > 0, "Zero shares");

        assets = vault.getAssets();
        require(assets.length > 0, "Vault not initialized");

        amounts = new uint256[](assets.length);
        uint256 totalSupply = IERC20(address(vault)).totalSupply();

        if (totalSupply == 0) {
            for (uint256 i = 0; i < assets.length; i++) {
                amounts[i] = sharesToMint.mulDivRoundingUp(vault.initialAmountsPerShare(i), 1e18);
            }
        } else {
            uint256[] memory reserves = vault.getReserves();
            for (uint256 i = 0; i < assets.length; i++) {
                require(reserves[i] > 0, "Zero reserve");
                amounts[i] = sharesToMint.mulDivRoundingUp(reserves[i], totalSupply);
            }
        }
    }

    /**
     * @notice 校验 ExactOutput 路径（反向编码）
     * @dev Uniswap V3 ExactOutput 路径格式：tokenOut | fee | ... | tokenIn
     * @param path ExactOutput 路径
     * @param expectedTokenIn 期望的输入代币（路径末尾）
     * @param expectedTokenOut 期望的输出代币（路径开头）
     */
    function _validateExactOutputPath(bytes calldata path, address expectedTokenIn, address expectedTokenOut)
        internal
        pure
    {
        require(path.length >= 43, "Path too short");
        require((path.length - 20) % 23 == 0, "Invalid path length");

        address pathTokenOut;
        address pathTokenIn;

        assembly {
            pathTokenOut := shr(96, calldataload(path.offset))
            pathTokenIn := shr(96, calldataload(add(path.offset, sub(path.length, 20))))
        }

        require(pathTokenOut == expectedTokenOut, "Invalid tokenOut in path");
        require(pathTokenIn == expectedTokenIn, "Invalid tokenIn in path");
    }

    /**
     * @notice 校验 ExactInput 路径（正向编码）
     * @dev Uniswap V3 ExactInput 路径格式：tokenIn | fee | ... | tokenOut
     * @param path ExactInput 路径
     * @param expectedTokenIn 期望的输入代币（路径开头）
     * @param expectedTokenOut 期望的输出代币（路径末尾）
     */
    function _validateExactInputPath(bytes calldata path, address expectedTokenIn, address expectedTokenOut)
        internal
        pure
    {
        require(path.length >= 43, "Path too short");
        require((path.length - 20) % 23 == 0, "Invalid path length");

        address pathTokenIn;
        address pathTokenOut;

        assembly {
            pathTokenIn := shr(96, calldataload(path.offset))
            pathTokenOut := shr(96, calldataload(add(path.offset, sub(path.length, 20))))
        }

        require(pathTokenIn == expectedTokenIn, "Invalid tokenIn in path");
        require(pathTokenOut == expectedTokenOut, "Invalid tokenOut in path");
    }

    /**
     * @notice 使用USDC铸造精确数量的份额 (ExactOutput模式)
     * @param sharesToMint 想要铸造的份额数量（精确）
     * @param maxUsdcIn 愿意支付的最大USDC数量（滑点保护）
     * @param swapPaths ExactOutput路径数组（反向编码）
     * @param maxUsdcPerSwap 每个swap的最大USDC输入
     * @param deadline 交易截止时间（Unix时间戳）
     * @return usdcSpent 实际花费的USDC
     * @return usdcRefund 退还的USDC
     */
    function mintExactShares(
        uint256 sharesToMint,
        uint256 maxUsdcIn,
        bytes[] calldata swapPaths,
        uint256[] calldata maxUsdcPerSwap,
        uint256 deadline
    ) external nonReentrant whenNotPaused returns (uint256 usdcSpent, uint256 usdcRefund) {
        require(block.timestamp <= deadline, "Transaction expired");
        require(sharesToMint > 0, "Zero shares");
        require(maxUsdcIn > 0, "Zero amount");

        (address[] memory assets, uint256[] memory neededAmounts) = _calculateNeededAssets(sharesToMint);
        require(swapPaths.length == assets.length && maxUsdcPerSwap.length == assets.length, "Invalid array lengths");

        uint256 usdcBefore = IERC20(USDC).balanceOf(address(this));
        IERC20(USDC).safeTransferFrom(msg.sender, address(this), maxUsdcIn);

        {
            uint256 totalMaxSwap = 0;
            for (uint256 i = 0; i < maxUsdcPerSwap.length; i++) {
                totalMaxSwap += maxUsdcPerSwap[i];
            }
            require(totalMaxSwap <= maxUsdcIn, "Invalid max amounts");
        }

        for (uint256 i = 0; i < assets.length; i++) {
            if (neededAmounts[i] == 0) continue;

            if (assets[i] == USDC) {
                IERC20(USDC).safeTransfer(address(vault), neededAmounts[i]);
            } else {
                if (swapPaths[i].length == 0) {
                    revert("Missing swap path");
                }
                _validateExactOutputPath(swapPaths[i], USDC, assets[i]);
                IERC20(USDC).forceApprove(address(swapRouter), maxUsdcPerSwap[i]);
                swapRouter.exactOutput(
                    ISwapRouter.ExactOutputParams({
                        path: swapPaths[i],
                        recipient: address(this),
                        amountOut: neededAmounts[i],
                        amountInMaximum: maxUsdcPerSwap[i]
                    })
                );
                IERC20(USDC).forceApprove(address(swapRouter), 0);
                IERC20(assets[i]).safeTransfer(address(vault), neededAmounts[i]);
            }
        }

        uint256 usdcAfter = IERC20(USDC).balanceOf(address(this));
        usdcSpent = usdcBefore + maxUsdcIn - usdcAfter;
        require(usdcSpent <= maxUsdcIn, "Excessive slippage");

        {
            uint256 sharesReceived = vault.mint(msg.sender);
            uint256 tolerance = sharesToMint / (10000 / toleranceBps);
            if (tolerance < minTolerance) tolerance = minTolerance;
            uint256 diff = sharesReceived > sharesToMint ? sharesReceived - sharesToMint : sharesToMint - sharesReceived;
            require(diff <= tolerance, "Shares mismatch");
            emit MintedWithUSDC(msg.sender, usdcSpent, sharesReceived);
        }

        usdcRefund = IERC20(USDC).balanceOf(address(this)) - usdcBefore;
        if (usdcRefund > 0) {
            IERC20(USDC).safeTransfer(msg.sender, usdcRefund);
        }
    }

    /**
     * @notice 赎回份额为指定代币
     * @param sharesToRedeem 要赎回的份额数量
     * @param tokenOut 输出代币地址（address(0) = ETH）
     * @param minAmountOut 最小输出数量（滑点保护）
     * @param swapPaths swap路径数组（ExactInput模式）
     * @param minSwapOuts 每个swap的最小输出
     * @param deadline 交易截止时间（Unix时间戳）
     * @return amountOut 获得的代币数量
     */
    function redeemToToken(
        uint256 sharesToRedeem,
        address tokenOut,
        uint256 minAmountOut,
        bytes[] calldata swapPaths,
        uint256[] calldata minSwapOuts,
        uint256 deadline
    ) external nonReentrant whenNotPaused returns (uint256 amountOut) {
        require(block.timestamp <= deadline, "Transaction expired");
        require(sharesToRedeem > 0, "Zero shares");

        address[] memory assets = vault.getAssets();
        require(swapPaths.length == assets.length && minSwapOuts.length == assets.length, "Invalid array lengths");

        IERC20(address(vault)).safeTransferFrom(msg.sender, address(vault), sharesToRedeem);
        vault.redeem(address(this));

        address targetToken = (tokenOut == address(0)) ? WETH : tokenOut;
        uint256 balanceBefore = IERC20(targetToken).balanceOf(address(this));

        for (uint256 i = 0; i < assets.length; i++) {
            uint256 balance = IERC20(assets[i]).balanceOf(address(this));
            if (balance == 0) continue;

            if (assets[i] == targetToken) {
                continue;
            }

            if (swapPaths[i].length == 0) {
                revert("Missing swap path");
            }

            _validateExactInputPath(swapPaths[i], assets[i], targetToken);
            IERC20(assets[i]).forceApprove(address(swapRouter), balance);
            swapRouter.exactInput(
                ISwapRouter.ExactInputParams({
                    path: swapPaths[i], recipient: address(this), amountIn: balance, amountOutMinimum: minSwapOuts[i]
                })
            );
            IERC20(assets[i]).forceApprove(address(swapRouter), 0);
        }

        amountOut = IERC20(targetToken).balanceOf(address(this)) - balanceBefore;
        require(amountOut >= minAmountOut, "Insufficient output");

        if (tokenOut == address(0)) {
            IWETH(WETH).withdraw(amountOut);
            (bool success,) = payable(msg.sender).call{value: amountOut}("");
            require(success, "ETH transfer failed");
        } else {
            IERC20(tokenOut).safeTransfer(msg.sender, amountOut);
        }

        emit SwappedFromETF(msg.sender, sharesToRedeem, tokenOut, amountOut);
    }

    /**
     * @notice 暂停合约（仅owner）
     * @dev 暂停后无法进行 mint 和 redeem 操作
     */
    function pause() external onlyOwner {
        _pause();
    }

    /**
     * @notice 恢复合约（仅owner）
     */
    function unpause() external onlyOwner {
        _unpause();
    }

    /**
     * @notice 恢复卡住的代币（仅owner）
     * @param token 代币地址
     * @param amount 恢复数量
     * @param to 接收地址
     */
    function recoverToken(address token, uint256 amount, address to) external onlyOwner {
        require(token != address(0), "Invalid token");
        require(to != address(0), "Invalid recipient");
        require(amount > 0, "Zero amount");
        IERC20(token).safeTransfer(to, amount);
        emit TokenRecovered(token, to, amount);
    }

    /**
     * @notice 设置份额验证的容忍度
     * @param _toleranceBps 新的容忍度（基点）
     */
    function setToleranceBps(uint256 _toleranceBps) external onlyOwner {
        require(_toleranceBps <= 1000, "Too high");
        toleranceBps = _toleranceBps;
        emit ParameterUpdated("toleranceBps", _toleranceBps);
    }

    /**
     * @notice 设置最小容忍度
     * @param _minTolerance 新的最小容忍度（wei）
     */
    function setMinTolerance(uint256 _minTolerance) external onlyOwner {
        require(_minTolerance > 0, "Invalid value");
        minTolerance = _minTolerance;
        emit ParameterUpdated("minTolerance", _minTolerance);
    }

    /**
     * @notice 接收 ETH（仅允许 WETH 合约）
     * @dev 只有在 redeemToToken 中 unwrap WETH 时才会接收 ETH
     *      限制发送者为 WETH 合约以防止意外转账
     */
    receive() external payable {
        require(msg.sender == WETH, "Only WETH");
    }
}
