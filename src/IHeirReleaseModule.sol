// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity 0.8.28;

/// @title IHeirReleaseModule
/// @notice Draft interface of the HEIR release module for Safe 1.5.x (build spec v2.2). PR-3a fixes only what
/// the setup library and the app depend on; PR-3b adds the rest of the surface and may extend it.
/// @dev Privacy (Lex ruling, 9 Dec 2026): heirs appear in no event and in no calldata before
/// `finalizeRelease`. The module stores `keccak256(abi.encode(heirs, heirThreshold, salt))` only.
interface IHeirReleaseModule {
    /// @notice `startRelease` cannot start a release now. `reason` is a bit set of `BlockReason` flags.
    /// @dev A custom error, not an event: events of a reverted call are discarded, so an event could never be
    /// seen. State does not change on a blocked start. Apps must poll `blockers` instead of waiting for this
    /// error: it is raised after day 180, which is too late to warn living owners.
    error ReleaseBlocked(uint8 reason);

    /// @notice Store a new commitment for the calling Safe (a threshold action). Starts a new cycle, clears
    /// any pending release, counts as a check-in. Only the Safe itself (directly, through a module, or in its
    /// setup delegatecall) can call it.
    function configure(bytes32 commitment) external;

    /// @notice Threshold check-in from the Safe, or from any module enabled on it.
    /// @dev App requirement A6: HEIR's user-operation builder appends `checkIn()` to every user operation it
    /// builds for a configured, enabled vault, so that ordinary 4337 spending counts as activity. It must never
    /// revert for a configured and enabled vault (a Foundry property in PR-3b), or a spend would fail.
    function checkIn() external;

    /// @notice Bit set of `BlockReason` flags that would make `startRelease(safe)` revert with `ReleaseBlocked`
    /// if the inactivity time had passed. 0 means nothing blocks. Apps poll this weekly from configure onwards.
    function blockers(address safe) external view returns (uint8 reasons);

    /// @notice The one source of truth for heir validity: the same rules `finalizeRelease` enforces.
    /// @dev Call with `eth_call` before every `configure` and never broadcast, so the heirs stay off chain.
    /// @return commitment `keccak256(abi.encode(heirs, heirThreshold, salt))`, the value to pass to `configure`
    /// @return reason 0 when valid, otherwise a `HeirReveal` reason code
    function validateReveal(address safe, address[] calldata heirs, uint256 heirThreshold, bytes32 salt)
        external
        view
        returns (bytes32 commitment, uint8 reason);
}

/// @notice Flags of `IHeirReleaseModule.blockers` and `ReleaseBlocked`.
library BlockReason {
    uint8 internal constant NOT_CONFIGURED = 1; // no commitment stored (never configured, or released)
    uint8 internal constant MODULE_DISABLED = 2; // the module is not enabled on the Safe
    uint8 internal constant MODULE_GUARD_SET = 4; // a module guard is set: module transactions may revert
    uint8 internal constant TOO_MANY_OWNERS = 8; // more owners than the 32 the finalize swap supports
}
