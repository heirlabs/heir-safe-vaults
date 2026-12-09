// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity 0.8.28;

import {IHeirReleaseModule} from "./IHeirReleaseModule.sol";

/// @dev The two Safe functions the setup uses. `enableModule` is `authorized` (only the Safe itself), so it is
/// called on `address(this)` from inside the setup delegatecall, where the caller is the Safe.
interface ISafeModules {
    function enableModule(address module) external;
}

/// @title HeirModuleSetup
/// @notice One setup library that enables every module of a new Safe and configures the HEIR release module in
/// the same transaction (build spec B5, and app rule E1: enable is always paired with configure).
/// @dev Pass it as the `to` and `data` of `Safe.setup`, which delegatecalls it:
///      `setUp(heirModule, otherModules, commitment)`. It follows the pattern of Safe's own `SafeModuleSetup`
///      (safe-modules 4337 v0.3.0), so one delegatecall can also enable `Safe4337Module` and any other module.
///      It has no storage and refuses a direct call, because outside a delegatecall it would only enable
///      modules on itself. It emits no event and sees no heirs: the commitment is all it passes on.
contract HeirModuleSetup {
    /// @dev The address this code was deployed at. In a delegatecall `address(this)` is the Safe, so it differs.
    address private immutable SELF = address(this);

    error OnlyDelegateCall();
    error ZeroCommitment();

    /// @param heirModule the HEIR release module to enable and configure
    /// @param otherModules further modules to enable first, for example `Safe4337Module`
    /// @param commitment `keccak256(abi.encode(heirs, heirThreshold, salt))`, never zero
    function setUp(address heirModule, address[] calldata otherModules, bytes32 commitment) external {
        if (address(this) == SELF) revert OnlyDelegateCall();
        if (commitment == bytes32(0)) revert ZeroCommitment();

        // Safe reverts with GS101 (zero or sentinel) or GS102 (already enabled) for bad or repeated modules.
        for (uint256 i = 0; i < otherModules.length; i++) {
            // forge-lint: disable-next-line(calls-loop)
            ISafeModules(address(this)).enableModule(otherModules[i]);
        }
        ISafeModules(address(this)).enableModule(heirModule);
        // A normal call: inside the delegatecall `address(this)` is the Safe, so the module sees msg.sender == Safe.
        IHeirReleaseModule(heirModule).configure(commitment);
    }
}
