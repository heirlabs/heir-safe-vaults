// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity 0.8.28;

/// A contract that answers the Safe views the module reads, with a VERSION the test chooses. It is not a Safe: it
/// exists only so a test can show that `configure` refuses anything that does not report Safe 1.5.x.
contract FakeSafe {
    string public VERSION;
    address[] private _owners;

    constructor(string memory version) {
        VERSION = version;
        _owners.push(address(0xA11CE));
    }

    function isModuleEnabled(address) external pure returns (bool) {
        return true;
    }

    function getStorageAt(uint256, uint256 length) external pure returns (bytes memory) {
        return new bytes(length * 32);
    }

    function getOwners() external view returns (address[] memory) {
        return _owners;
    }

    function getThreshold() external pure returns (uint256) {
        return 1;
    }

    function nonce() external pure returns (uint256) {
        return 0;
    }

    function call(address target, bytes calldata data) external returns (bool ok, bytes memory ret) {
        (ok, ret) = target.call(data);
    }
}
