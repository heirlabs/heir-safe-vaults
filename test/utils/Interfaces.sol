// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity 0.8.28;

// Minimal interfaces for the pinned fixtures. Signatures are copied from the sources at the tags:
// safe-smart-account v1.5.0 (commit dc437e8), safe-modules 4337 v0.3.0 and passkey v0.2.1,
// account-abstraction v0.7.0. We do not compile those sources; tests run against the deployed bytecode.

interface ISafe {
    function setup(
        address[] calldata owners,
        uint256 threshold,
        address to,
        bytes calldata data,
        address fallbackHandler,
        address paymentToken,
        uint256 payment,
        address payable paymentReceiver
    ) external;

    function execTransaction(
        address to,
        uint256 value,
        bytes calldata data,
        uint8 operation,
        uint256 safeTxGas,
        uint256 baseGas,
        uint256 gasPrice,
        address gasToken,
        address payable refundReceiver,
        bytes memory signatures
    ) external payable returns (bool success);

    function getTransactionHash(
        address to,
        uint256 value,
        bytes calldata data,
        uint8 operation,
        uint256 safeTxGas,
        uint256 baseGas,
        uint256 gasPrice,
        address gasToken,
        address refundReceiver,
        uint256 _nonce
    ) external view returns (bytes32);

    function nonce() external view returns (uint256);
    function getOwners() external view returns (address[] memory);
    function getThreshold() external view returns (uint256);
    function isOwner(address owner) external view returns (bool);
    function isModuleEnabled(address module) external view returns (bool);
    function VERSION() external view returns (string memory);
    function addOwnerWithThreshold(address owner, uint256 threshold) external;
    function changeThreshold(uint256 threshold) external;
}

interface ISafeProxyFactory {
    function createProxyWithNonce(address singleton, bytes memory initializer, uint256 saltNonce)
        external
        returns (address proxy);
    function proxyCreationCode() external pure returns (bytes memory);
}

interface ISafeModuleSetup {
    function enableModules(address[] calldata modules) external;
}

// account-abstraction v0.7.0 interfaces/PackedUserOperation.sol
struct PackedUserOperation {
    address sender;
    uint256 nonce;
    bytes initCode;
    bytes callData;
    bytes32 accountGasLimits;
    uint256 preVerificationGas;
    bytes32 gasFees;
    bytes paymasterAndData;
    bytes signature;
}

interface IEntryPointV07 {
    function handleOps(PackedUserOperation[] calldata ops, address payable beneficiary) external;
    function getNonce(address sender, uint192 key) external view returns (uint256 nonce);
}

interface ISafe4337Module {
    function SUPPORTED_ENTRYPOINT() external view returns (address);
    function getOperationHash(PackedUserOperation calldata userOp) external view returns (bytes32);
    function executeUserOp(address to, uint256 value, bytes memory data, uint8 operation) external;
}

// safe-modules passkey v0.2.1: P256.Verifiers is uint176 = (precompile << 160) | fallback verifier.
interface ISafeWebAuthnSignerFactory {
    function getSigner(uint256 x, uint256 y, uint176 verifiers) external view returns (address);
    function createSigner(uint256 x, uint256 y, uint176 verifiers) external returns (address);
    function SINGLETON() external view returns (address);
}

interface IERC1271 {
    function isValidSignature(bytes32 message, bytes calldata signature) external view returns (bytes4);
}
