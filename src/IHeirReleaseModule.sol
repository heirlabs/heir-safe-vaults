// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity 0.8.28;

/// @title IHeirReleaseModule
/// @notice Interface of the HEIR release module for Safe 1.5.x. PR-3a fixed what the setup library and the app
/// depend on; PR-3b adds the release lifecycle (start, cancel, finalize). Signed check-in and signed cancel follow.
/// @dev Privacy (Lex ruling, 9 Dec 2026): heirs appear in no event and in no calldata before
/// `finalizeRelease`. The module stores `keccak256(abi.encode(heirs, heirThreshold, salt))` only.
interface IHeirReleaseModule {
    /// @notice Why `CheckedIn` was emitted. Only threshold activity is ever a check-in.
    enum CheckInCause {
        RouteA, // a call made by the Safe itself (a Safe tx, a user operation, any other enabled module)
        RouteB, // signatures of a threshold of owners (not in this PR yet)
        Configure,
        Cancel, // a cancel by the Safe, or by an owner when threshold == 1
        NonceChanged, // detected by _sync: the Safe nonce moved
        OwnersChanged // detected by _sync: owners or threshold differ from what the module last saw
    }

    /// @dev `lastCheckIn` is the last threshold activity; `releaseAt` is 0 when nothing is pending.
    struct VaultView {
        uint64 lastCheckIn;
        uint64 releaseAt;
        uint64 startAllowedAt;
        uint32 cycle;
        uint8 soloCancels;
        bool configured;
        bool released;
        bytes32 commitment;
        bytes32 ownersHash;
        uint256 seenSafeNonce;
        uint256 checkInNonce;
        uint256 cancelNonce;
    }

    // Events: `safe` is always indexed. None carries heirs (Lex ruling), and `ReleaseStarted` has no caller.
    event Configured(address indexed safe);
    event CheckedIn(address indexed safe, uint8 cause);
    event ActivityDetected(address indexed safe, uint256 oldNonce, uint256 newNonce, bool ownersChanged);
    event ReleaseStarted(address indexed safe, uint64 releaseAt);
    event ReleaseCancelled(address indexed safe, address indexed by, uint8 soloCancels, uint64 startAllowedAt);
    event Released(address indexed safe, uint8 heirThreshold);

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

    /// @notice Anyone may start a release once the Safe has shown no threshold activity for 180 days. Detected
    /// activity (nonce or owners/threshold changed) is a check-in and returns without starting.
    /// @dev Reverts `ReleaseBlocked(reasons)` when a precondition for the later swap fails.
    function startRelease(address safe) external;

    /// @notice Settle activity for `safe` without starting anything: if the Safe nonce moved or its owners or
    /// threshold differ from what the module last saw, record a check-in (clearing a pending release). Meant for a
    /// weekly relayer call, so activity is stamped at most one relayer period after it happened.
    /// @dev An unconfigured or released address is a no-op returning false, and no blocker is checked. For a real
    /// Safe 1.5.x a normal call does not revert. It does revert as delegatecall code (`DelegateCallRefused`), when
    /// re-entered (`Reentrancy`), and when the configured address is a hostile contract whose `nonce()`,
    /// `getOwners()` or `getThreshold()` reverts (only that contract's own vault). So a relayer calls it once per
    /// Safe, or wraps each call in try/catch, and never batches it (docs/relayer-runbook.md).
    /// @return activity True when activity was found and recorded.
    function sync(address safe) external returns (bool activity);

    /// @notice Cancel a pending release. The Safe, or an owner when threshold == 1, makes a full check-in. Any
    /// other owner makes a solo cancel: once per owner per cycle, at most three per cycle, a 14-day cooldown
    /// before a new start, and no liveness reset (D2).
    function cancelRelease(address safe) external;

    /// @notice Reveal the heirs and swap the Safe's owners to them. Anyone holding the preimage may call it.
    /// @dev Checks-effects-interactions: the vault is marked released before the Safe is called.
    function finalizeRelease(address safe, address[] calldata heirs, uint256 heirThreshold, bytes32 salt) external;

    /// @notice Everything the module stores for `safe`, except the nested solo-cancel flags.
    function vaultOf(address safe) external view returns (VaultView memory);

    /// @notice Whether `owner` still has a solo cancel in the current cycle of `safe`.
    function soloCancelAvailable(address safe, address owner) external view returns (bool);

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
