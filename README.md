# MetaNodeMemeDemo 合约项目技术方案

## 摘要

本方案面向 `MetaNodeMemeDemo/contracts` 下的合约集合，覆盖 2 个 Meme ERC20 代币示例与 1 个 NFT 铸造示例：

- `FLOKI.sol`：带“可插拔税费 + 金库钩子 + 治理委托/投票快照”的 ERC20（自实现 IERC20）。
- `PEPE.sol`：基于 OpenZeppelin ERC20 的黑名单与持仓限制示例，支持销毁。
- `mint.sol`：基于 OpenZeppelin ERC721 的白名单/权限铸造、单地址铸造上限、可配置元数据示例。

方案目标是拉齐合约侧业务价值、总体/模块/详细设计、关键风险与上线计划，便于研发、产品与安全评审协作。

## 项目背景

- Meme 代币常见诉求：固定供给发行、交易税费、风控/统计钩子、治理委托投票等能力。
- NFT 常见诉求：白名单铸造（Merkle）、权限铸造、单地址限购、收费与提现、可扩展元数据。

上下文与业务价值：

- 通过“代币合约 + 可插拔外部策略”形态（FLOKI 的 Tax/Treasury Handler），将频繁变化的税费/风控策略外置，减少对核心 ERC20 状态的改动范围。
- 通过“最小可用示例合约集合”，为后续产品化（DEX 上线、空投、活动铸造、治理）提供可复用基座与风险清单。

## 目标

- 提供一套可运行的合约集合，支撑 Meme 代币基础发行/转账/授权、可插拔税费与金库钩子、治理委托与历史投票快照查询。
- 提供 NFT 铸造基础能力：白名单/权限校验、收费铸造、单地址铸造上限、可配置 tokenURI 与属性扩展点。
- 可审计与可演进：关键外部依赖与权限边界明确，可将安全审计与上线核对清单固化到本方案中，降低上线风险。

## 非目标

- 不提供完整的 DEX 上线、加池、回购分红、自动做市、流动性锁仓等业务合约。
- 不提供完整的税费策略/金库处理器实现（FLOKI 仅定义接口与在代币层调用钩子）。
- 不提供可升级（Proxy）架构；当前合约均为一次部署、不可升级形态。
- 不承诺“抗 MEV、抗女巫、抗机器人”能力；相关风控只能通过外置 Handler 或链下策略补齐。
- 不覆盖链下索引、数据看板与运营后台实现，仅描述应观测指标与事件来源。

## 名词解释

- Handler：外置策略/钩子合约。FLOKI 通过 `ITaxHandler`/`ITreasuryHandler` 在转账流程中回调外部逻辑。
- 税费（Tax）：FLOKI 转账时从 `amount` 中扣除的一部分代币，转入金库地址（`treasuryHandler` 合约地址）。
- 委托（Delegate）：治理场景中将投票权委托给其他地址；FLOKI 内置 checkpoint 记录投票权变动。
- Merkle 白名单：用 Merkle Root 表示允许铸造地址集合，用户提交证明 `proof` 通过校验即可铸造。

## 总体设计

### 竞品调研

- ERC20 基础实现：
  - OpenZeppelin `ERC20`/`ERC20Votes`：成熟、审计充分、生态兼容度高；`ERC20Votes` 提供标准化的投票快照实现。
  - 本项目 FLOKI：自实现 `IERC20` 并内置委托/快照逻辑，优势是可插拔税费/钩子更直观，劣势是需要额外审计关注 ERC20 兼容细节与边界条件。
- 税费/风控扩展：
  - 行业内常见做法：在 Token 内写死税费与白名单，或通过 Router/Pair 侧控制；修改成本高，安全面更大。
  - 本项目做法（FLOKI）：税费计算与风控/统计通过外部 Handler 插拔，优势是策略可替换、核心 Token 更稳定；劣势是外部合约可导致转账全局不可用（revert/耗气）。
- NFT 铸造：
  - thirdweb / manifold / OpenZeppelin ERC721 + Merkle 白名单：成熟模式；本项目与之类似，但实现较精简。

### 流程模型

#### FLOKI 转账时序（含税费与钩子）

```mermaid
sequenceDiagram
  autonumber
  participant U as 用户(from)
  participant T as FLOKI Token
  participant TH as TaxHandler
  participant TR as TreasuryHandler
  participant R as 接收方(to)

  U->>T: transfer(to, amount)
  T->>TR: beforeTransferHandler(from,to,amount)
  T->>TH: getTax(from,to,amount)
  TH-->>T: tax
  T->>T: balances[from]-=amount
  T->>T: balances[to]+=amount-tax
  alt tax > 0
    T->>T: balances[treasuryHandler]+=tax
    T-->>TR: Transfer(from, treasuryHandler, tax)
  end
  T->>TR: afterTransferHandler(from,to,amount)
  T-->>R: Transfer(from, to, amount-tax)
```

#### AdvancedMintingSystem 铸造流程

```mermaid
flowchart TD
  A["调用 mint(proof, initialAttributes)"] --> B{"支付 >= mintPrice ?"}
  B -- 否 --> X["revert"]
  B -- 是 --> C{"minter 或 Merkle 白名单 ?"}
  C -- 否 --> X
  C -- 是 --> D{"mintedCount < maxMintPerAddress ?"}
  D -- 否 --> X
  D -- 是 --> E["分配 tokenId 并 _safeMint"]
  E --> F{"initialAttributes 非空 ?"}
  F -- 是 --> G["写入 tokenAttributes[tokenId]"]
  F -- 否 --> H["结束"]
  G --> H
```

### 数据模型

本项目主要是链上状态（无链下数据库）。关键存储结构如下：

- FLOKI（[FLOKI.sol](file:///home/lhy/codespace/web3/MetaNodeMemeDemo/contracts/floki/FLOKI.sol)）
  - `mapping(address => uint256) _balances`
  - `mapping(address => mapping(address => uint256)) _allowances`
  - `ITaxHandler taxHandler` / `ITreasuryHandler treasuryHandler`
  - 治理：
    - `mapping(address => address) delegates`
    - `mapping(address => uint32) numCheckpoints`
    - `mapping(address => mapping(uint32 => Checkpoint)) checkpoints`
    - `mapping(address => uint256) nonces`（签名委托防重放）
- PepeToekn（[PEPE.sol](file:///home/lhy/codespace/web3/MetaNodeMemeDemo/contracts/PEPE.sol)）
  - `bool limited`
  - `uint256 maxHoldingAmount` / `minHoldingAmount`
  - `address uniswapV2Pair`
  - `mapping(address => bool) blackLists`
- AdvancedMintingSystem（[mint.sol](file:///home/lhy/codespace/web3/MetaNodeMemeDemo/contracts/mint.sol)）
  - `_tokennIdCounter`（tokenId 计数器）
  - `mapping(address => bool) _minters`
  - `bytes32 merkleRoot`
  - `mapping(address => uint256) _mintedCount`
  - `uint256 maxMintPerAddress` / `uint256 mintPrice`
  - `string _baseTokenURI`
  - `mapping(uint256 => string) _tokenAttributes`

### 设计概述

整体思路是“核心资产合约 + 外部策略扩展点”：

- FLOKI 在代币层统一接入“税费计算 + 转账前后钩子”，并将策略外置到 Handler，避免代币频繁改动；同时内置治理委托/快照，便于治理投票统计。
- PEPE 以 OpenZeppelin `ERC20` 为底座，用 `_beforeTokenTransfer` 提供最基础的“黑名单 + 交易开关 + 买入时持仓限制”，适合作为控制逻辑参考。
- mint.sol 以 OpenZeppelin `ERC721` 为底座，提供白名单/权限校验与收费铸造示例，便于对接前端 mint 页与链下白名单生成。

### 模块设计

```mermaid
flowchart LR
  subgraph ERC20
    F[FLOKI Token]
    P[PEPE Token]
  end
  subgraph Handlers
    TH[ITaxHandler<br/>税费策略]
    TR[ITreasuryHandler<br/>金库/风控钩子]
  end
  subgraph ERC721
    M[AdvancedMintingSystem]
  end

  F --> TH
  F --> TR
```

模块职责：

- FLOKI：余额/授权/转账、治理委托/签名委托、投票快照；提供 `setTaxHandler`/`setTreasuryHandler` 管理接口。
- TaxHandler：定义 `getTax(from,to,amount)` 税费策略（外部实现）。
- TreasuryHandler：定义 `beforeTransferHandler`/`afterTransferHandler` 钩子（外部实现），并作为税费代币接收地址。
- PEPE：提供黑名单、交易开关、买入持仓限制、销毁。
- AdvancedMintingSystem：提供 mint 权限、Merkle 白名单、限购、收费与提现、元数据拼接与属性扩展。

## 详细设计

### API 设计

#### FLOKI（核心接口）

代码位置：[FLOKI.sol](file:///home/lhy/codespace/web3/MetaNodeMemeDemo/contracts/floki/FLOKI.sol)

- ERC20
  - `name() -> string`

    ```solidity
    function name() public view returns (string memory) {
        return _name;
    }
    ```

  - `symbol() -> string`

    ```solidity
    function symbol() external view returns (string memory) {
        return _symbol;
    }
    ```

  - `decimals() -> uint8`

    ```solidity
    function decimals() external pure returns (uint8) {
        return 9;
    }
    ```

  - `totalSupply() -> uint256`（固定 `1e22`）

    ```solidity
    function totalSupply() public pure override returns (uint256) {
        return 1e13 * 1e9;
    }
    ```

  - `balanceOf(account)` / `allowance(owner,spender)`

    ```solidity
    function balanceOf(
        address account
    ) external view override returns (uint256) {
        return _balances[account];
    }

    function allowance(
        address owner,
        address spender
    ) external view override returns (uint256) {
        return _allowances[owner][spender];
    }
    ```

  - `transfer(to, amount)`

    ```solidity
    function transfer(
        address recipient,
        uint256 amount
    ) external override returns (bool) {
        _transfer(_msgSender(), recipient, amount);
        return true;
    }
    ```

  - `approve(spender, amount)`

    ```solidity
    function approve(
        address spender,
        uint256 amount
    ) external override returns (bool) {
        _approve(_msgSender(), spender, amount);
        return true;
    }
    ```

  - `transferFrom(from,to,amount)`

    ```solidity
    function transferFrom(
        address sender,
        address recipient,
        uint256 amount
    ) external override returns (bool) {
        _transfer(sender, recipient, amount);
        uint256 currentAllowance = _allowances[sender][_msgSender()];
        require(
            currentAllowance >= amount,
            "FLOKI:transferFrom:ALLOWANCE_EXCEEDED: Transfer amount exceeds allowance."
        );
        unchecked {
            _approve(sender, _msgSender(), currentAllowance - amount);
        }
        return true;
    }
    ```

  - `increaseAllowance` / `decreaseAllowance`

    ```solidity
    function increaseAllowance(
        address spender,
        uint256 addedValue
    ) external returns (bool) {
        _approve(
            _msgSender(),
            spender,
            _allowances[_msgSender()][spender] + addedValue
        );
        return true;
    }

    function decreaseAllowance(
        address spender,
        uint256 subtractedValue
    ) external returns (bool) {
        uint256 currentAllowance = _allowances[_msgSender()][spender];
        require(
            currentAllowance >= subtractedValue,
            "FLOKI:decreaseAllowance:ALLOWANCE_UNDERFLOW: Subtraction results in sub-zero allowance."
        );
        unchecked {
            _approve(_msgSender(), spender, currentAllowance - subtractedValue);
        }
        return true;
    }
    ```
- 治理
  - `delegate(delegatee)`

    ```solidity
    function delegate(address delegatee) external {
         _delegate(msg.sender, delegatee);
    }
    ```

  - `delegateBySig(...)`（EIP-712 签名委托）

    ```solidity
    function delegateBySig(
        address delegatee,
        uint256 nonce,
        uint256 expiry,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external {
        bytes32 domainSeparator = keccak256(
            abi.encode(
                DOMAIN_TYPEHASH,
                keccak256(bytes(name())),
                block.chainid,
                address(this)
            )
        );
        bytes32 structHash = keccak256(
            abi.encode(DELEGATION_TYPEHASH, delegatee, nonce, expiry)
        );
        bytes32 digest = keccak256(
            abi.encodePacked("\x19\x01", domainSeparator, structHash)
        );
        address signatory = ecrecover(digest, v, r, s);
        require(
            signatory != address(0),
            "FLOKI:delegateBySig:INVALID_SIGNATURE: Received signature was invalid."
        );
        require(
            block.timestamp <= expiry,
            "FLOKI:delegateBySig:EXPIRED_SIGNATURE: Received signature has expired."
        );
        require(
            nonce == nonces[signatory]++,
            "FLoKI:delegateBySig:INVALID_NONCE: Received nonce was invalid."
        );
        return _delegate(signatory, delegatee);
    }
    ```

  - `getVotesAtBlock(account, blockNumber)`（二分查找 checkpoints）

    ```solidity
    function getVotesAtBlock(
        address account,
        uint32 blockNumber
    ) public view returns (uint224) {
        require(
            blockNumber < block.number,
            "FLOKI:getVotesAtBlock:FUTURE_BLOCK: Cannot get votes at a block in the future."
        );
        uint32 nCheckpoints = numCheckpoints[account];
        if (nCheckpoints == 0) {
            return 0;
        }
        if (checkpoints[account][nCheckpoints - 1].blockNumber <= blockNumber) {
            return checkpoints[account][nCheckpoints - 1].votes;
        }
        if (checkpoints[account][0].blockNumber > blockNumber) {
            return 0;
        }
        uint32 lowerBound = 0;
        uint32 upperBound = nCheckpoints - 1;
        while (upperBound > lowerBound) {
            uint32 center = upperBound - (upperBound - lowerBound) / 2;
            Checkpoint memory checkpoint = checkpoints[account][center];
            if (checkpoint.blockNumber == blockNumber) {
                return checkpoint.votes;
            } else if (checkpoint.blockNumber < blockNumber) {
                lowerBound = center;
            } else {
                upperBound = center - 1;
            }
        }
        return checkpoints[account][lowerBound].votes;
    }
    ```
- 管理
  - `setTaxHandler(address)`

    ```solidity
    function setTaxHandler(address taxHandlerAddress) external onlyOwner {
        address oldTaxHandlerAddress = address(taxHandler);
        taxHandler = ITaxHandler(taxHandlerAddress);
        emit TaxHandlerChanged(oldTaxHandlerAddress, taxHandlerAddress);
    }
    ```

  - `setTreasuryHandler(address)`

    ```solidity
    function setTreasuryHandler(
        address treasuryHandlerAddress
    ) external onlyOwner {
        address oldTreasuryHandlerAddress = address(treasuryHandler);
        treasuryHandler = ITreasuryHandler(treasuryHandlerAddress);
        emit TreasuryHandlerChanged(
            oldTreasuryHandlerAddress,
            treasuryHandlerAddress
        );
    }
    ```

#### ITaxHandler / ITreasuryHandler（外部契约）

- 税费策略：[ITaxHandler.sol](file:///home/lhy/codespace/web3/MetaNodeMemeDemo/contracts/floki/ITaxHandler.sol)
  - `getTax(benefactor, beneficiary, amount) -> uint256`
- 金库/风控钩子：[ITreasuryHandler.sol](file:///home/lhy/codespace/web3/MetaNodeMemeDemo/contracts/floki/ITreasuryHandler.sol)
  - `beforeTransferHandler(benefactor, benneficiary, amount)`
  - `afterTransferHandler(benefactor, beneficiary, smount)`

#### PEPE

代码位置：[PEPE.sol](file:///home/lhy/codespace/web3/MetaNodeMemeDemo/contracts/PEPE.sol)

- 管理
  - `blackList(address,bool)`：维护黑名单

    ```solidity
    function blackList(
        address _address,
        bool _isBlackListing
    ) external onlyOwner {
        blackLists[_address] = _isBlackListing;
    }
    ```

  - `setRule(limited, pair, maxHold, minHold)`：设置交易对与限仓参数

    ```solidity
    function setRule(
        bool _limited,
        address _uniswapV2Pair,
        uint256 _maxHoldingAmount,
        uint256 _minHoldingAmount
    ) external onlyOwner {
        limited = _limited;
        uniswapV2Pair = _uniswapV2Pair;
        maxHoldingAmount = _maxHoldingAmount;
        minHoldingAmount = _minHoldingAmount;
    }
    ```
- 约束逻辑
  - `_beforeTokenTransfer`：
    - 黑名单拦截

      ```solidity
      require(!blackLists[to] && !blackLists[from], "BlackListed");
      if (uniswapV2Pair == address(0)) {
          require(from == owner() || to == owner(), "trading is not started");
          return;
      }
      ```

    - 未设置 `uniswapV2Pair` 时，仅允许 owner 与外部转账（交易未开始）

      ```solidity
      if (uniswapV2Pair == address(0)) {
          require(from == owner() || to == owner(), "trading is not started");
          return;
      }
      ```

    - 买入（`from == uniswapV2Pair`）且 `limited == true` 时，限制接收方持仓区间

      ```solidity
      if (limited && from == uniswapV2Pair) {
          require(
              super.balanceOf(to) + amount <= maxHoldingAmount &&
                  super.balanceOf(to) + amount >= minHoldingAmount,
              "Forbid"
          );
      }
      ```
- 用户
  - `burn(value)`：销毁自身代币

    ```solidity
    function burn(uint256 value) external {
        _burn(msg.sender, value);
    }
    ```

#### AdvancedMintingSystem（ERC721）

代码位置：[mint.sol](file:///home/lhy/codespace/web3/MetaNodeMemeDemo/contracts/mint.sol)

- 管理
  - `setMerkleRoot(root)`：更新白名单根

    ```solidity
    function setMerkleRoot(bytes32 root) external onlyOwner {
        merkleRoot = root;
        emit MerkleRootUpdated(root);
    }
    ```

  - `setMinter(minter, allowed)`：授权 minter

    ```solidity
    function setMinter(address minter, bool allowed) external onlyOwner {
        _minters[minter] = allowed;
        emit MintPermissionUpdated(minter, allowed);
    }
    ```

  - `setMaxMintPerAddress(max)`：设置单地址上限

    ```solidity
    function setMaxMintPerAddress(uint256 max) external onlyOwner {
        maxMintPerAddress = max;
    }
    ```

  - `setBaseURI(baseURI)`：设置 baseURI

    ```solidity
    function setBaseURI(string calldata baseURI) external onlyOwner {
        _baseTokenURI = baseURI;
    }
    ```

  - `withdraw()`：提现

    ```solidity
    function withdraw() external onlyOwner {
        payable(msg.sender).transfer(address(this).balance);
    }
    ```
- 用户
  - `mint(proof, initialAttributes)`：付费铸造

    ```solidity
    function mint(
        bytes32[] calldata proof,
        string calldata initialAttributes
    ) external payable onlyMinter(proof) checkMintLimit {
        require(msg.value >= mintPrice, "Insufficient payment");
        uint256 tokenId = _tokennIdCounter.current();
        _tokennIdCounter.increment();
        _safeMint(msg.sender, tokenId);
        if (bytes(initialAttributes).length > 0) {
            _tokenAttributes[tokenId] = initialAttributes;
        }
    }
    ```

  - `setTokenAttributes(tokenId, attributes)`：由 token owner/approved 设置属性

    ```solidity
    function setTokenAttributes(
        uint256 tokenId,
        string calldata attributes
    ) external {
        require(
            _isApprovedOrOwner(msg.sender, tokenId),
            "Not owner nor approved"
        );
        _tokenAttributes[tokenId] = attributes;
        emit MetadataUpdated(tokenId, attributes);
    }
    ```
- 元数据
  - `tokenURI(tokenId)`：`baseURI + tokenId`，如存在 attributes 则拼接 `?attributes=...`

    ```solidity
     function tokenURI(
        uint256 tokenId
    ) public view override returns (string memory) {
        require(_exists(tokenId), "Token does not exist");
        string memory baseURI = _baseURI();
        string memory attributes = _tokenAttributes[tokenId];
        if (bytes(attributes).length > 0) {
            return
                string(
                    abi.encodePacked(
                        baseURI,
                        Strings.toString(tokenId),
                        "?attributes=",
                        attributes
                    )
                );
        }
        return string(abi.encodePacked(baseURI, Strings.toString(tokenId)));
    }
    ```

### 数据库设计

无链下数据库。本项目建议的链下索引与统计来源（可选）：

- ERC20：`Transfer`/`Approval` 事件用于余额流转分析与授权风险扫描。
- FLOKI：`DelegateChanged`/`DelegateVotesChanged` 用于治理委托与投票权变化统计。
- mint.sol：`Transfer(0x0, user, tokenId)` 用于 mint 统计；`MetadataUpdated` 用于属性变化审计。

### 核心状态机

#### PEPE 交易开关与限仓状态机

```mermaid
stateDiagram-v2
  [*] --> NotStarted: uniswapV2Pair == 0
  NotStarted --> Started: setRule(pair!=0)
  Started --> NotStarted: setRule(pair=0)

  state Started {
    [*] --> Unlimited: limited == false
    Unlimited --> Limited: setRule(limited=true)
    Limited --> Unlimited: setRule(limited=false)
  }
```

#### FLOKI 转账“扩展点”状态机（策略由外部实现）

FLOKI 本身无“暂停/黑名单/白名单”等状态，只保证每次转账顺序执行：

1. `treasuryHandler.beforeTransferHandler`
2. `taxHandler.getTax`
3. 余额与投票权更新（含税费入库）
4. `treasuryHandler.afterTransferHandler`

### 性能设计

- Gas 成本热点：
  - FLOKI 转账每次包含 2 次外部调用（before/after）+ 1 次外部 view 调用（getTax），还包含 checkpoint 写入（委托变更）。在高频转账场景中，需要评估 Handler 内部逻辑的 Gas 与失败率。
  - FLOKI 的 `_writeCheckpoint` 会按每个 delegatee 每区块至多写一次 checkpoint（同区块合并写入），但大量地址分散转账仍可能造成较多存储写入。
- 容量评估：
  - `checkpoints[delegatee]` 将随投票权变化累计增长，理论上无上限；需要链下做归档/统计时注意数据量。
- 一致性保障：
  - 关键事件为链上事实来源；链下索引以事件回放重建状态，避免依赖链下缓存作为最终一致。

### 安全设计

#### 存储安全

- 所有权限操作均由 `Ownable` 控制（FLOKI/PEPE/mint.sol 均继承 Ownable），需要明确 owner 托管方式（多签/硬件钱包）与权限变更流程。
- FLOKI 的 `taxHandler` 与 `treasuryHandler` 可被 owner 替换，需要上线前冻结/多签治理以降低管理员风险。

#### 数据传输安全

- `delegateBySig` 使用 EIP-712 域分隔（包含 `chainId` 与 `verifyingContract`），防跨链重放；同时使用 `nonces` 防同链重放。

  ```solidity
  function delegateBySig(
      address delegatee,
      uint256 nonce,
      uint256 expiry,
      uint8 v,
      bytes32 r,
      bytes32 s
  ) external {
      bytes32 domainSeparator = keccak256(
          abi.encode(
              DOMAIN_TYPEHASH,
              keccak256(bytes(name())),
              block.chainid,
              address(this)
          )
      );
      bytes32 structHash = keccak256(
          abi.encode(DELEGATION_TYPEHASH, delegatee, nonce, expiry)
      );
      bytes32 digest = keccak256(
          abi.encodePacked("\x19\x01", domainSeparator, structHash)
      );
      address signatory = ecrecover(digest, v, r, s);
      require(
          signatory != address(0),
          "FLOKI:delegateBySig:INVALID_SIGNATURE: Received signature was invalid."
      );
      require(
          block.timestamp <= expiry,
          "FLOKI:delegateBySig:EXPIRED_SIGNATURE: Received signature has expired."
      );
      require(
          nonce == nonces[signatory]++,
          "FLoKI:delegateBySig:INVALID_NONCE: Received nonce was invalid."
      );
      return _delegate(signatory, delegatee);
  }
  ```

#### 潜在攻击面与防护

- 外部调用风险（FLOKI）：
  - `beforeTransferHandler`/`afterTransferHandler`/`getTax` 任何一个 revert 都会导致转账不可用（DoS 风险）。
  - Handler 可能包含重入风险；虽然 FLOKI 内部只更新自身余额映射，但若 Handler 反向调用 FLOKI（例如再次转账）可能引发复杂路径。建议上线前对 Handler 增加明确的重入与权限策略，并通过测试覆盖。
- mint.sol 提现：
  - `withdraw()` 使用 `transfer`，在部分 EVM 环境可能因 2300 gas 限制导致失败；上线生产建议评估改为 `call` 并处理返回值（本方案将其列为待解决问题）。
- mint.sol 编译一致性：
  - `tokenURI` 使用 `Strings.toString` 但当前未引入 `Strings`（需要修复或在编译配置中补齐依赖），见待解决问题。

### 容错容灾

链上合约不可用时的降级策略（以产品形态描述）：

- 若 FLOKI Handler 不可用（revert/耗气异常）：
  - 降级方案 A：将 `taxHandler` 指向“零税费实现”，将 `treasuryHandler` 指向“空实现”（需要预部署备用实现）。
  - 降级方案 B：业务侧暂停相关入口（前端/后端）并提示用户，待治理与更换 Handler 完成后恢复。
- 若 NFT mint 白名单服务异常：
  - 允许 owner 临时添加 `setMinter(minter,true)` 给运营钱包以继续发放（仍需风控流程）。
- 基建故障（RPC 不可用）：
  - 客户端配置多 RPC 备选；链下索引服务支持断点续扫。

## 项目计划

以“可上线到测试网/主网”的最小闭环为目标的建议计划（可按团队实际调整）：

- 第 1 周
  - 合约功能评审：确认 FLOKI/PEPE/mint 的业务边界与上线参数。
  - 补齐缺失实现：TaxHandler/TreasuryHandler 具体策略合约与单测（若计划上线 FLOKI）。
- 第 2 周
  - 单元测试与场景测试：覆盖转账税费/限仓/黑名单、委托/签名委托、mint 白名单/限购/提现。
  - 安全审计：重点检查外部调用、权限、重入、边界条件与事件一致性。
- 第 3 周（可选）
  - 预发布与演练：测试网部署、压测与监控看板联调。
  - 主网上线窗口与回滚预案演练（更换 Handler、暂停入口等）。

资源与责任人（占位）：

- 合约开发：____
- 安全审计：____（内部/第三方）
- 前端/运营对接：____
- 上线执行：____

## 上线计划

建议分批上线，降低风险面：

- 第 1 批：PEPE（无外部依赖 Handler）
  - 部署参数：`_totalSupply`、`setRule` 初始值（是否开盘、pair 地址、限仓区间）。
  - 观测指标：`Transfer` 成功率、黑名单命中次数、买入限仓失败次数。
- 第 2 批：AdvancedMintingSystem
  - 部署参数：`name`/`symbol`、`mintPrice`（当前为常量变量可在合约内调整需改代码）、`maxMintPerAddress`、`baseURI`、`merkleRoot`。
  - 观测指标：mint 成功率、支付金额累计、`MetadataUpdated` 事件数量。
- 第 3 批：FLOKI（依赖 Handler）
  - 先部署并验证 TaxHandler/TreasuryHandler（含空实现与零税费备用版本）。
  - 再部署 FLOKI 并设置 Handler 地址。
  - 观测指标：转账成功率、税费累计余额、`DelegateVotesChanged` 事件频率、Handler revert 次数（链下统计）。

## 待解决问题

- mint.sol `Strings.toString` 未引入 `Strings`，当前可能无法通过编译；需要补齐 import 并确认 `_baseURI` 行为是否符合预期。

  ```solidity
   function tokenURI(
      uint256 tokenId
  ) public view override returns (string memory) {
      require(_exists(tokenId), "Token does not exist");
      string memory baseURI = _baseURI();
      string memory attributes = _tokenAttributes[tokenId];
      if (bytes(attributes).length > 0) {
          return
              string(
                  abi.encodePacked(
                      baseURI,
                      Strings.toString(tokenId),
                      "?attributes=",
                      attributes
                  )
              );
      }
      return string(abi.encodePacked(baseURI, Strings.toString(tokenId)));
  }
  ```

- mint.sol 的 `withdraw()` 使用 `transfer`，生产建议评估改用 `call` 以兼容更多合约钱包收款场景。

  ```solidity
  function withdraw() external onlyOwner {
      payable(msg.sender).transfer(address(this).balance);
  }
  ```
- FLOKI 缺少 TaxHandler/TreasuryHandler 的参考实现与测试，无法独立验证税费/风控策略的正确性与可用性。
- 本仓库当前未提供针对上述三个合约的系统化测试用例与部署模块（仅有示例工程配置）；如计划上线需补齐测试、部署与验收清单。
