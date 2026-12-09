// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity 0.8.28;

interface ISafeExec {
    function execTransactionFromModule(address to, uint256 value, bytes calldata data, uint8 operation)
        external
        returns (bool success);
}

/// A second module enabled on the Safe, to test what the HEIR module cannot see: owner and threshold changes made
/// through another module do not bump the Safe nonce. Anyone may call it; it is test-only.
contract MockOtherModule {
    error ModuleCallFailed();

    function exec(address safe, address to, bytes calldata data) external {
        if (!ISafeExec(safe).execTransactionFromModule(to, 0, data, 0)) revert ModuleCallFailed();
    }
}
