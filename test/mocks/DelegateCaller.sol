// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity 0.8.28;

/// A plain contract that delegatecalls a library and returns the raw result, so a test can read the library's own
/// custom error. Inside `Safe.setup` Safe wraps every setup revert in GS000, which hides the selector.
contract DelegateCaller {
    function run(address lib, bytes calldata data) external returns (bool ok, bytes memory ret) {
        (ok, ret) = lib.delegatecall(data);
    }
}
