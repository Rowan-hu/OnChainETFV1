# OnChain ETF V1

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![Foundry](https://img.shields.io/badge/Built%20with-Foundry-FFDB1C.svg)](https://getfoundry.sh/)
[![Solidity](https://img.shields.io/badge/Solidity-%5E0.8.20-363636.svg)](https://soliditylang.org/)

**OnChainETFV1** 是一个基于以太坊的去中心化多资产投资组合管理协议，允许用户通过单一代币份额投资多种加密资产组合，并支持自动再平衡功能。

## 📋 目录

- [概述](#-概述)
- [核心特性](#-核心特性)
- [系统架构](#-系统架构)
- [安装与部署](#-安装与部署)
- [许可证](#-许可证)

## 🎯 概述

OnChainETF 协议实现了链上版本的交易所交易基金（ETF），用户可以：

- **一键投资多资产组合**：使用单一代币（如 USDC）铸造包含多种资产（WETH、WBTC、DAI 等）的 ETF 份额
- **自动再平衡**：协议根据目标权重自动调整资产配置，维持投资组合平衡
- **灵活赎回**：随时将 ETF 份额赎回为底层资产或单一代币
- **透明定价**：使用 Chainlink 价格预言机提供实时准确的资产定价

该协议特别适合：

- 希望分散风险的加密货币投资者
- 寻求被动投资策略的 DeFi 用户
- 需要自动化投资组合管理的机构

## ✨ 核心特性

### 1. 多资产管理

- 支持任意 ERC20 代币作为底层资产
- 可配置的资产权重（基点表示，总和 10000）

### 2. 便捷铸造与赎回

- **单币铸造**：使用 USDC 等稳定币一键铸造 ETF 份额
- **多币铸造**：直接使用多种底层资产铸造份额
- **灵活赎回**：可赎回为底层资产包或单一代币（如 USDC）

### 3. 自动再平衡

- 基于阈值的触发机制
- 通过 Uniswap V3 进行链上资产交换
- 滑点保护和最大损失限制


### 4. 费用机制

- **管理费**：年化 0.5%（可配置），自动计提
- **赎回费**：0.1%（可配置）
- 费用通过铸造新份额的方式收取

## 🏗 系统架构

```
┌─────────────────────────────────────────────────────────┐
│                        用户层                            │
│  (钱包/DApp 交互)                                        │
└────────────┬────────────────────────────────────────────┘
             │
             ▼
┌─────────────────────────────────────────────────────────┐
│                   OnChainETFRouter                       │
│  • 单币铸造/赎回                                          │
│  • Uniswap V3 集成                                       │
│  • 预估与报价                                            │
└────────────┬────────────────────────────────────────────┘
             │
             ▼
┌─────────────────────────────────────────────────────────┐
│                   OnChainETFVault                        │
│  • ERC20 份额代币                                        │
│  • 多资产管理                                            │
│  • 自动再平衡                                            │
│  • NAV 计算                                              │
└────────────┬────────────────┬────────────────────────────┘
             │                │
             ▼                ▼
    ┌────────────────┐  ┌─────────────────┐
    │  PriceOracle   │  │  Uniswap V3     │
    │  (Chainlink)   │  │  Router         │
    └────────────────┘  └─────────────────┘
```


## 🚀 安装与部署

### 环境要求

- [Foundry](https://book.getfoundry.sh/getting-started/installation) (包含 Forge, Cast, Anvil)
- Node.js >= 16.x (可选，用于前端集成)
- Git

### 安装依赖

```bash
# 克隆仓库
git clone https://github.com/yourusername/OnChainETFV1.git
cd OnChainETFV1

# 安装 Foundry 依赖
forge install

# 编译合约
forge build
```

### 配置环境变量

创建 `.env` 文件：

```bash
# 部署者私钥
PRIVATE_KEY=your_private_key_here

# 网络 RPC URL (以 Sepolia 为例)
RPC_URL=https://sepolia.infura.io/v3/your_infura_key

# 区块链浏览器 API Key (用于验证)
ETHERSCAN_API_KEY=your_etherscan_api_key

# 可选：外部合约地址
WETH_ADDR=0x7b79995e5f793A07Bc00c21412e50Ecae098E7f9  # Sepolia WETH

# 可选：价格有效期（秒）
MAX_PRICE_AGE=3600  # 1小时，测试网建议放宽
```

### 部署到测试网

```bash
# 部署到 Sepolia
source .env
forge script script/Deploy.s.sol:Deploy \
  --rpc-url $RPC_URL \
  --broadcast \
  --verify \
  --slow

# 查看部署地址
cat deployments/11155111-latest.json
```

部署脚本特点：

- **幂等性**：可重复执行，跳过已部署合约
- **增量部署**：失败后可继续未完成的步骤
- **自动配置**：自动设置价格源和初始化 Vault
- **Mock 代币**：自动部署 Mock ERC20 代币用于测试

### 本地测试网部署

```bash
# 终端 1：启动 Anvil 本地节点
anvil

# 终端 2：部署合约
forge script script/Deploy.s.sol:Deploy \
  --fork-url http://localhost:8545 \
  --broadcast
```

## 📄 许可证

本项目采用 [MIT License](LICENSE) 开源协议。

---

**免责声明**: 本项目仅供学习和研究使用，未经审计，请勿在生产环境或主网使用。使用本代码导致的任何损失，开发者不承担责任。
