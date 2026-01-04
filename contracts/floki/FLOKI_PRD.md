# PRD：FLOKI Token（合约需求文档）

## 1. 文档信息

| 字段 | 内容 |
| --- | --- |
| 产品/合约名称 | FLOKI Token |
| 合约范围 | `contracts/floki/FLOKI.sol`、`ITaxHandler.sol`、`ITreasuryHandler.sol`、`IGovernanceToken.sol` |
| 文档来源 | 由代码反推（以合约实现为准） |
| 版本 | v1.0 |
| 状态 | Draft |

## 2. 背景与目标

### 2.1 背景

需要一个 Meme ERC20 代币合约，包含基础转账/授权能力，并支持可插拔的交易税费与金库钩子机制；同时提供治理委托与历史投票快照查询能力。

### 2.2 产品目标

- 发行固定总量代币，部署后一次性全量分配给部署者。
- 所有转账在代币层统一接入：
  - 交易税费计算（由外部 `taxHandler` 提供）。
  - 转账前后钩子（由外部 `treasuryHandler` 提供）。
  - 税费代币进入金库地址（即 `treasuryHandler` 合约地址）。
- 提供治理委托（含签名委托）与历史区块投票数查询。

## 3. 范围

### 3.1 In Scope

- ERC20：余额、转账、授权、代扣转账。
- Allowance 增减：`increaseAllowance` / `decreaseAllowance`。
- 税费：转账时按 `taxHandler.getTax` 计算并扣除。
- 金库钩子：`beforeTransferHandler` / `afterTransferHandler`。
- 治理：委托、签名委托（EIP-712）、checkpoint 投票快照、按区块查询投票数。
- 管理权限：Owner 可更新 `taxHandler` 与 `treasuryHandler`。

### 3.2 Out of Scope（本版本不包含）

- 增发/销毁（无 `mint`/`burn`）。
- 暂停交易、白名单、黑名单、持仓限制等（只能由 `treasuryHandler` 钩子外置实现）。
- DEX 交易对创建、流动性管理、回购分红等业务逻辑（需外置合约实现）。

## 4. 角色与权限

### 4.1 角色

- Owner：合约管理员。
- User：普通持币用户。
- TaxHandler：外部税费计算合约（策略组件）。
- TreasuryHandler：外部金库/风控/统计合约（钩子组件），同时作为税费代币接收地址。

### 4.2 权限矩阵

| 功能 | Owner | User | 说明 |
| --- | --- | --- | --- |
| `setTaxHandler` | ✅ | ❌ | 更新税费策略组件 |
| `setTreasuryHandler` | ✅ | ❌ | 更新金库钩子组件 |
| `transfer/approve/transferFrom` | ✅ | ✅ | 标准 ERC20 行为 |
| `delegate/delegateBySig` | ✅ | ✅ | 治理委托行为 |

## 5. 核心指标（可选）

- 转账成功率：满足钩子与税费约束下的转账成功比例。
- 税费累计：进入金库地址的税费代币总量（链上可通过 Transfer 事件与余额计算）。
- 治理参与度：委托发生次数、委托覆盖率（链上事件统计）。

## 6. 代币规格（Token Spec）

### 6.1 元信息

- `name`：部署时参数 `name_`。
- `symbol`：部署时参数 `symbol_`。
- `decimals`：固定为 9。

### 6.2 供给与初始分配

- `totalSupply`：固定为 `1e13 * 1e9 = 1e22`。
- 初始铸造：部署时将全量 `totalSupply` 记到部署者地址余额，并触发 `Transfer(0x0, deployer, totalSupply)`。

## 7. 功能需求

### 7.1 ERC20 基础

#### 7.1.1 查询

- `balanceOf(account)` 返回 `account` 的余额。
- `allowance(owner, spender)` 返回授权额度。

#### 7.1.2 授权

- `approve(spender, amount)`：
  - 约束：`owner != 0`、`spender != 0`。
  - 结果：写入 allowance，并触发 `Approval(owner, spender, amount)`。
- `increaseAllowance(spender, addedValue)`：在现有 allowance 上累加。
- `decreaseAllowance(spender, subtractedValue)`：
  - 约束：当前 allowance 必须 `>= subtractedValue`。
  - 结果：扣减 allowance。

#### 7.1.3 转账

- `transfer(to, amount)`：从 `msg.sender` 向 `to` 转账。
- `transferFrom(from, to, amount)`：
  - 先执行转账逻辑。
  - 约束：`allowance(from, msg.sender) >= amount`。
  - 结果：扣减 allowance。

### 7.2 税费与金库钩子

#### 7.2.1 转账前置约束

- `_transfer(from, to, amount)` 基础校验：
  - `from != 0`。
  - `to != 0`。
  - `amount > 0`。
  - `amount <= balance[from]`。

#### 7.2.2 转账执行流程（必须顺序一致）

1. 调用 `treasuryHandler.beforeTransferHandler(from, to, amount)`。
2. 调用 `taxHandler.getTax(from, to, amount)` 计算税费 `tax`。
3. 计算 `taxedAmount = amount - tax`。
4. 余额更新：
   - 发送方余额减少 `amount`。
   - 接收方余额增加 `taxedAmount`。
5. 若 `tax > 0`：
   - 金库地址（即 `address(treasuryHandler)`）余额增加 `tax`。
   - 触发 `Transfer(from, address(treasuryHandler), tax)`。
6. 调用 `treasuryHandler.afterTransferHandler(from, to, amount)`。
7. 触发 `Transfer(from, to, taxedAmount)`。

#### 7.2.3 税费约束

- `taxHandler.getTax` 返回值必须满足：`0 <= tax <= amount`。
- 若 `tax > amount` 将导致 `taxedAmount` 下溢并回滚（Solidity 0.8+）。

#### 7.2.4 插拔性要求

- `taxHandler` 与 `treasuryHandler` 由 Owner 可随时更新。
- 更新时分别触发：
  - `TaxHandlerChanged(oldAddress, newAddress)`。
  - `TreasuryHandlerChanged(oldAddress, newAddress)`。

### 7.3 治理委托与投票快照

#### 7.3.1 委托

- `delegate(delegatee)`：直接委托。
- `delegateBySig(delegatee, nonce, expiry, v, r, s)`：
  - 使用 EIP-712 结构签名。
  - 约束：
    - 签名恢复地址不为 0。
    - `block.timestamp <= expiry`。
    - `nonce == nonces[signatory]`，并在成功后自增。

#### 7.3.2 投票权计算

- 投票权以“委托后的余额”计入被委托人（delegate）。
- 发生以下动作时，需要同步投票权：
  - 委托变更（delegator 改 delegate）。
  - 转账导致余额变化（包含税费分流到金库地址）。

#### 7.3.3 Checkpoint 快照

- 每个 delegate 地址维护 checkpoint 序列：`Checkpoint { blockNumber, votes }`。
- 规则：同一区块内多次更新时复用最后一个 checkpoint（覆盖 votes）。
- 触发事件：`DelegateVotesChanged(delegatee, oldVotes, newVotes)`。

#### 7.3.4 历史投票数查询

- `getVotesAtBlock(account, blockNumber)`：
  - 约束：`blockNumber < block.number`。
  - 行为：对 checkpoint 做二分查找，返回指定区块时的 `votes`。

## 8. 外部接口契约（合约间约定）

### 8.1 ITaxHandler

- 文件：`contracts/floki/ITaxHandler.sol`
- 方法：`getTax(benefactor, beneficiary, amount) -> uint256`
- 语义：根据转账双方与金额计算本次税费数量。

### 8.2 ITreasuryHandler

- 文件：`contracts/floki/ITreasuryHandler.sol`
- 方法：
  - `beforeTransferHandler(benefactor, benneficiary, amount)`
  - `afterTransferHandler(benefactor, beneficiary, smount)`
- 语义：
  - `beforeTransferHandler`：转账前钩子，可校验/统计/限制。
  - `afterTransferHandler`：转账后钩子，用于统计/联动等。

## 9. 事件（Events）

- `Transfer(from, to, value)`：
  - 普通转账：`value = taxedAmount`。
  - 税费入库：`to = address(treasuryHandler)`，`value = tax`。
- `Approval(owner, spender, value)`。
- `TaxHandlerChanged(oldAddress, newAddress)`。
- `TreasuryHandlerChanged(oldAddress, newAddress)`。
- `DelegateChanged(delegator, currentDelegate, newDelegate)`。
- `DelegateVotesChanged(delegatee, oldVotes, newVotes)`。

## 10. 验收标准（Acceptance Criteria）

### 10.1 基础发行

- 部署完成后：
  - `totalSupply()` 为固定值 `1e22`。
  - 部署者余额等于 `totalSupply()`。
  - `Transfer(0x0, deployer, totalSupply)` 事件存在。

### 10.2 转账与税费

- 当 `taxHandler.getTax` 返回 `tax = 0`：
  - 接收方实际到账 `amount`。
  - 不产生税费入库 Transfer 事件。
- 当 `taxHandler.getTax` 返回 `tax > 0`：
  - 接收方实际到账 `amount - tax`。
  - 金库地址余额增加 `tax`，并产生 `Transfer(from, treasuryHandler, tax)`。
- 每次转账都必须按顺序调用 `beforeTransferHandler` 与 `afterTransferHandler`。

### 10.3 授权与代扣

- `approve` 后 `allowance` 与 `Approval` 事件匹配。
- `transferFrom` 成功后 allowance 扣减等于 `amount`。
- `decreaseAllowance` 在不足时必须回滚。

### 10.4 治理

- `delegate` 后，`DelegateChanged` 事件正确发出。
- 转账导致余额变化时，相关 delegate 的投票权 checkpoint 被更新。
- `getVotesAtBlock`：
  - 查询未来区块必须回滚。
  - 查询历史区块返回值与 checkpoint 变化一致。

## 11. 风险与约束

- `taxHandler`/`treasuryHandler` 为外部合约，若其实现中包含 revert，将影响所有转账可用性。
- 由于税费代币直接累加到 `address(treasuryHandler)` 的余额，金库地址必须可接收并管理代币。
- 签名委托依赖 EIP-712 域分隔与链 ID，跨链/分叉环境需重新签名。

## 12. 关联实现（代码定位）

- 代币规格与初始分配：`contracts/floki/FLOKI.sol:35-65`
- ERC20 转账与授权：`contracts/floki/FLOKI.sol:67-138`、`contracts/floki/FLOKI.sol:288-336`
- 税费与金库钩子：`contracts/floki/FLOKI.sol:318-335`
- 委托与签名委托：`contracts/floki/FLOKI.sol:140-180`
- 投票快照与查询：`contracts/floki/FLOKI.sol:182-286`
- 外部接口：`contracts/floki/ITaxHandler.sol`、`contracts/floki/ITreasuryHandler.sol`、`contracts/floki/IGovernanceToken.sol`

