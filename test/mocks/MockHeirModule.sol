// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity 0.8.28;

import {ISafe} from "../utils/Interfaces.sol";

/// Test double for the part of the HEIR module that PR-3a touches: `configure`. It checks what the real module
/// will check about the caller and about ordering: the caller is a Safe on which this module is already enabled.
contract MockHeirModule {
    mapping(address safe => bytes32) public commitmentOf;
    mapping(address safe => uint256) public configureCalls;

    error NotEnabledOnCaller();

    function configure(bytes32 commitment) external {
        // Same-transaction ordering (app rule E1): enable first, then configure.
        if (!ISafe(msg.sender).isModuleEnabled(address(this))) revert NotEnabledOnCaller();
        commitmentOf[msg.sender] = commitment;
        configureCalls[msg.sender]++;
    }
}
