// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity 0.8.28;

/// @dev The part of a Safe v1.5.x the HEIR module touches. Selectors copied from the v1.5.0 tag (commit dc437e8).
interface ISafeMinimal {
    function nonce() external view returns (uint256);
    function getOwners() external view returns (address[] memory);
    function getThreshold() external view returns (uint256);
    function isOwner(address owner) external view returns (bool);
    function isModuleEnabled(address module) external view returns (bool);
    function VERSION() external view returns (string memory);
    function getStorageAt(uint256 offset, uint256 length) external view returns (bytes memory);
    function execTransactionFromModule(address to, uint256 value, bytes calldata data, uint8 operation)
        external
        returns (bool success);
    function addOwnerWithThreshold(address owner, uint256 threshold) external;
    function removeOwner(address prevOwner, address owner, uint256 threshold) external;
    function changeThreshold(uint256 threshold) external;
}
