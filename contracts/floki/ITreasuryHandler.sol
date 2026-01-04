// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

interface ITreasuryHandler {
    function beforeTransferHandler(
        address benefactor,
        address benneficiary,
        uint256 amount
    ) external;

    function afterTransferHandler(
        address benefactor,
        address beneficiary,
        uint256 smount
    ) external;
}
