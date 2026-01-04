// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/token/ERC20/ERC20.sol";

contract PepeToekn is Ownable, ERC20 {
    // 是否启用持仓限制规则
    bool public limited;
    // 单个地址允许持有 的最大代币数量，（仅在limited为true时且从交易对买入时生效）
    uint256 public maxHoldingAmount;
    // 单个地址允许持有的最小代币数量，条件同上
    uint256 public minHoldingAmount;
    // 交易对地址
    address public uniswapV2Pair;
    // 黑名单地址映射
    mapping(address => bool) public blackLists;

    // 构造函数
    constructor(uint256 _totalSupply) ERC20("Pepe", "PEPE") {
        _mint(msg.sender, _totalSupply);
    }

    function blackList(
        address _address,
        bool _isBlackListing
    ) external onlyOwner {
        blackLists[_address] = _isBlackListing;
    }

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

    function _beforeTokenTransfer(
        address from,
        address to,
        uint256 amount
    ) internal virtual override {
        require(!blackLists[to] && !blackLists[from], "BlackListed");
        if (uniswapV2Pair == address(0)) {
            require(from == owner() || to == owner(), "trading is not started");
            return;
        }
        if (limited && from == uniswapV2Pair) {
            require(
                super.balanceOf(to) + amount <= maxHoldingAmount &&
                    super.balanceOf(to) + amount >= minHoldingAmount,
                "Forbid"
            );
        }
    }

    function burn(uint256 value) external {
        _burn(msg.sender, value);
    }
}
