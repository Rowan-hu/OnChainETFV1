# Mock 合约说明文档

## 📋 概述

本目录包含所有用于测试的 Mock 合约，用于模拟外部依赖（Chainlink、Uniswap、ERC20 等），使测试可以在隔离环境中运行。

## 🎯 设计原则

### Mock 合约的目的
1. **隔离外部依赖** - 不依赖真实的 Chainlink、Uniswap 等服务
2. **控制测试环境** - 可以任意设置价格、时间、兑换比率等
3. **加快测试速度** - 避免真实网络调用和复杂计算
4. **降低测试成本** - 不需要真实代币和 Gas 费用
5. **可预测性** - 测试结果确定，不受外部因素影响

### 设计原则
- **最小化原则** - 只模拟必要的功能
- **真实性原则** - 行为尽量接近真实合约
- **可控性原则** - 可以轻松设置各种状态
- **可验证原则** - 可以验证调用是否正确

---

## 📦 Mock 合约清单

### 1. MockERC20.sol

**用途：** 模拟 ERC20 代币

**功能特点：**
- ✅ 支持自定义精度（6, 8, 18 位等）
- ✅ 可以任意铸造和销毁代币
- ✅ 实现完整的 ERC20 接口
- ✅ 无需权限控制，方便测试

**使用示例：**

```solidity

MockERC20 usdc = new MockERC20("USD Coin", "USDC", 6);


usdc.mint(alice, 1000e6); 


usdc.burn(alice, 100e6);


usdc.setBalance(alice, 500e6);
```

**关键方法：**
- `mint(address to, uint256 amount)` - 铸造代币
- `burn(address from, uint256 amount)` - 销毁代币
- `setBalance(address account, uint256 amount)` - 直接设置余额
- `decimals()` - 返回精度

---

### 2. MockChainlink.sol

**用途：** 模拟 Chainlink 价格预言机

**功能特点：**
- ✅ 模拟 AggregatorV3Interface 接口
- ✅ 可以设置任意价格和更新时间
- ✅ 支持模拟过期价格、无效价格等异常情况
- ✅ 完全可控，方便测试各种场景

**使用示例：**

```solidity

MockChainlink ethOracle = new MockChainlink(8, 2000e8, "ETH/USD");


ethOracle.setAnswer(2100e8); 


ethOracle.setAnswerWithTimestamp(2000e8, block.timestamp - 2 days);


ethOracle.setRoundData(
    2000e8,           
    block.timestamp,  
    100,              
    100               
);


ethOracle.setStalePrice();


(
    uint80 roundId,
    int256 answer,
    uint256 startedAt,
    uint256 updatedAt,
    uint80 answeredInRound
) = ethOracle.latestRoundData();
```

**关键方法：**
- `setAnswer(int256 answer)` - 设置新价格（自动更新时间）
- `setAnswerWithTimestamp(int256 answer, uint256 updatedAt)` - 设置价格和时间
- `setRoundData(...)` - 设置完整轮次数据
- `setStalePrice()` - 模拟过期价格
- `latestRoundData()` - 获取最新数据

**测试场景：**
```solidity

ethOracle.setAnswer(2000e8);


ethOracle.setAnswer(-1);


ethOracle.setAnswer(0);


ethOracle.setAnswerWithTimestamp(2000e8, block.timestamp - 25 hours);


ethOracle.setStalePrice();
```

---

### 3. MockUniswapV3Router.sol

**用途：** 模拟 Uniswap V3 Router

**功能特点：**
- ✅ 模拟 ISwapRouter 接口
- ✅ 可以设置代币间的兑换比率
- ✅ 支持 exactInput 和 exactOutput
- ✅ 验证路径编码和滑点保护
- ✅ 简化版实现，不涉及真实流动性池

**使用示例：**

```solidity

MockUniswapV3Router router = new MockUniswapV3Router(address(weth));



router.setPriceRatio(address(usdc), address(weth), 5000);


ISwapRouter.ExactInputSingleParams memory params = ISwapRouter.ExactInputSingleParams({
    tokenIn: address(usdc),
    tokenOut: address(weth),
    fee: 3000,
    recipient: alice,
    deadline: block.timestamp,
    amountIn: 1000e6,  
    amountOutMinimum: 0,
    sqrtPriceLimitX96: 0
});

uint256 amountOut = router.exactInputSingle(params);



bytes memory path = abi.encodePacked(
    address(usdc),
    uint24(3000),
    address(weth),
    uint24(3000),
    address(wbtc)
);

ISwapRouter.ExactInputParams memory paramsMulti = ISwapRouter.ExactInputParams({
    path: path,
    recipient: alice,
    deadline: block.timestamp,
    amountIn: 1000e6,
    amountOutMinimum: 0
});

amountOut = router.exactInput(paramsMulti);
```

**关键方法：**
- `setPriceRatio(address tokenIn, address tokenOut, uint256 ratio)` - 设置兑换比率（基点，10000 = 1:1）
- `exactInputSingle(params)` - 单跳精确输入交换
- `exactInput(params)` - 多跳精确输入交换
- `exactOutputSingle(params)` - 单跳精确输出交换
- `exactOutput(params)` - 多跳精确输出交换

**比率计算：**
```
比率以基点表示，10000 = 1:1

示例：
- 10000 = 1:1   (1 tokenIn = 1 tokenOut)
- 5000  = 1:0.5 (1 tokenIn = 0.5 tokenOut)
- 20000 = 1:2   (1 tokenIn = 2 tokenOut)

输出计算：
amountOut = amountIn * ratio / 10000 * 10^(decimalsOut - decimalsIn)
```

---

### 4. MockQuoterV2.sol

**用途：** 模拟 Uniswap V3 QuoterV2

**功能特点：**
- ✅ 模拟 IQuoterV2 接口
- ✅ 返回 4 个值（符合 view-quoter-v3 规范）
- ✅ 支持 quoteExactInput 和 quoteExactOutput
- ✅ 可以设置价格比率
- ✅ 真正的 view 函数，可在链上调用

**使用示例：**

```solidity

MockQuoterV2 quoter = new MockQuoterV2();


quoter.setPriceRatio(address(usdc), address(weth), 5000);


IQuoterV2.QuoteExactInputSingleParams memory params = IQuoterV2.QuoteExactInputSingleParams({
    tokenIn: address(usdc),
    tokenOut: address(weth),
    amountIn: 1000e6,
    fee: 3000,
    sqrtPriceLimitX96: 0
});

(
    uint256 amountOut,
    uint160 sqrtPriceX96After,
    uint32 initializedTicksCrossed,
    uint256 gasEstimate
) = quoter.quoteExactInputSingle(params);


bytes memory path = abi.encodePacked(
    address(usdc),
    uint24(3000),
    address(weth)
);

(amountOut, , , gasEstimate) = quoter.quoteExactInput(path, 1000e6);


(
    uint256 amountIn,
    ,
    ,
    gasEstimate
) = quoter.quoteExactOutput(path, 500 ether); 
```

**关键方法：**
- `setPriceRatio(address tokenIn, address tokenOut, uint256 ratio)` - 设置报价比率
- `quoteExactInputSingle(params)` - 报价单跳精确输入
- `quoteExactInput(path, amountIn)` - 报价多跳精确输入
- `quoteExactOutputSingle(params)` - 报价单跳精确输出
- `quoteExactOutput(path, amountOut)` - 报价多跳精确输出

**返回值：**
- `amountOut` / `amountIn` - 输出/输入数量
- `sqrtPriceX96AfterList` - 交换后的价格列表（简化返回空数组）
- `initializedTicksCrossedList` - 穿越的 tick 列表（简化返回空数组）
- `gasEstimate` - Gas 估算（固定返回 100000 * 跳数）

---

### 5. MockWETH.sol

**用途：** 模拟 WETH (Wrapped Ether)

**功能特点：**
- ✅ 继承 MockERC20，拥有完整 ERC20 功能
- ✅ 支持 deposit() - 将 ETH 换成 WETH
- ✅ 支持 withdraw() - 将 WETH 换回 ETH
- ✅ 实现 IWETH 接口
- ✅ 精度固定为 18

**使用示例：**

```solidity

MockWETH weth = new MockWETH();


weth.deposit{value: 10 ether}();



weth.withdraw(5 ether);



(bool success, ) = address(weth).call{value: 1 ether}("");



uint256 balance = weth.balanceOf(alice);
```

**关键方法：**
- `deposit()` payable - 存入 ETH，铸造等量 WETH
- `withdraw(uint256 wad)` - 销毁 WETH，提取等量 ETH
- `receive()` - 接收 ETH 自动转换为 WETH

---

## 🧪 测试示例

### 完整的测试设置

```solidity

pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../mocks/MockERC20.sol";
import "../mocks/MockChainlink.sol";
import "../mocks/MockUniswapV3Router.sol";
import "../mocks/MockQuoterV2.sol";
import "../mocks/MockWETH.sol";

contract MockExampleTest is Test {
    
    MockERC20 public usdc;
    MockERC20 public wbtc;
    MockWETH public weth;
    MockChainlink public ethOracle;
    MockChainlink public btcOracle;
    MockUniswapV3Router public router;
    MockQuoterV2 public quoter;
    
    
    address public alice;
    
    function setUp() public {
        
        alice = makeAddr("alice");
        vm.deal(alice, 100 ether);
        
        
        usdc = new MockERC20("USD Coin", "USDC", 6);
        wbtc = new MockERC20("Wrapped BTC", "WBTC", 8);
        weth = new MockWETH();
        
        
        ethOracle = new MockChainlink(8, 2000e8, "ETH/USD");
        btcOracle = new MockChainlink(8, 40000e8, "BTC/USD");
        
        
        router = new MockUniswapV3Router(address(weth));
        quoter = new MockQuoterV2();
        
        
        router.setPriceRatio(address(usdc), address(weth), 5000);  
        quoter.setPriceRatio(address(usdc), address(weth), 5000);
        
        
        usdc.mint(alice, 10000e6);  
        wbtc.mint(alice, 1e8);       
    }
    
    function test_MockSetup() public {
        
        assertEq(usdc.balanceOf(alice), 10000e6);
        assertEq(wbtc.balanceOf(alice), 1e8);
        
        
        (, int256 ethPrice, , , ) = ethOracle.latestRoundData();
        assertEq(ethPrice, 2000e8);
        
        
        vm.startPrank(alice);
        usdc.approve(address(router), type(uint256).max);
        
        ISwapRouter.ExactInputSingleParams memory params = ISwapRouter.ExactInputSingleParams({
            tokenIn: address(usdc),
            tokenOut: address(weth),
            fee: 3000,
            recipient: alice,
            deadline: block.timestamp,
            amountIn: 1000e6,
            amountOutMinimum: 0,
            sqrtPriceLimitX96: 0
        });
        
        uint256 wethReceived = router.exactInputSingle(params);
        vm.stopPrank();
        
        
        assertGt(wethReceived, 0);
        assertEq(weth.balanceOf(alice), wethReceived);
    }
}
```

---

## 📝 注意事项

### 1. 精度处理

Mock 合约会自动处理不同代币的精度差异：

```solidity




```

### 2. 比率设置

Router 和 Quoter 使用基点（Basis Points）表示比率：
- 10000 = 100% = 1:1
- 5000 = 50% = 1:0.5
- 20000 = 200% = 1:2

### 3. 路径编码

使用 PathEncoder 工具编码 Uniswap 路径：

```solidity
import "../utils/PathEncoder.sol";

PathEncoder encoder = new PathEncoder();


bytes memory path = encoder.encodeSingleHop(
    address(usdc),
    3000,  
    address(weth)
);


address[] memory tokens = new address[](3);
tokens[0] = address(usdc);
tokens[1] = address(weth);
tokens[2] = address(wbtc);

uint24[] memory fees = new uint24[](2);
fees[0] = 3000;
fees[1] = 3000;

path = encoder.encodeMultiHop(tokens, fees);
```

### 4. 时间控制

使用 Foundry 的 vm.warp() 控制时间：

```solidity

vm.warp(block.timestamp + 1 days);


skipTime(1 days);
skipDays(1);
```

---

## 🔧 扩展建议

如果需要更复杂的功能，可以扩展 Mock 合约：

### 扩展 MockUniswapV3Router
- 添加滑点模拟
- 添加流动性不足的场景
- 模拟多跳路径的真实计算

### 扩展 MockChainlink
- 添加历史轮次数据
- 模拟价格波动
- 添加电路熔断机制

### 扩展 MockQuoterV2
- 返回真实的 sqrtPriceX96
- 计算真实的 tick 数据
- 更精确的 Gas 估算

---

## 📚 参考资源

- [OpenZeppelin ERC20](https://docs.openzeppelin.com/contracts/4.x/erc20)
- [Chainlink Price Feeds](https://docs.chain.link/data-feeds/price-feeds)
- [Uniswap V3 Docs](https://docs.uniswap.org/contracts/v3/overview)
- [Foundry Testing](https://book.getfoundry.sh/forge/tests)

---

**最后更新：2025-01-18**

