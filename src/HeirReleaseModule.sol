// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity 0.8.28;

import {IHeirReleaseModule, BlockReason} from "./IHeirReleaseModule.sol";
import {ISafeMinimal} from "./ISafeMinimal.sol";
import {HeirReveal} from "./HeirReveal.sol";

/// @title HeirReleaseModule
/// @notice A Safe module that lets a Safe's owners name heirs. If the Safe shows no threshold activity for 180
/// days, anyone may start a release; after a 14-day challenge delay, during which any owner may cancel, the
/// revealed heirs become the Safe's owners. One shared, immutable instance per chain: no admin, no pause, no
/// proxy, no funds. Each Safe is independent, and so is each chain.
/// @dev What it does not do (say it plainly in the app): it does not protect against owners who hold the
/// threshold, other enabled modules can check in, and plain 4337 spending is not liveness unless the app appends
/// `checkIn()` (app requirement A6). Supported Safe version: 1.5.x. Heirs are committed as
/// `keccak256(abi.encode(heirs, heirThreshold, salt))` and revealed only in `finalizeRelease`.
/// Everything is model-checked in specs/quint (PR #2) and tested against a real Safe in test/module.
contract HeirReleaseModule is IHeirReleaseModule {
    // ---- constants (build spec 2.1) ----
    uint256 public constant INACTIVITY = 180 days;
    uint256 public constant DELAY = 14 days;
    uint256 public constant COOLDOWN = 14 days;
    uint256 public constant FINALIZE_WINDOW = 30 days;
    uint8 public constant MAX_SOLO_CANCELS_PER_CYCLE = 3;
    uint256 public constant MAX_OWNERS = 32;
    /// @dev `keccak256("module_manager.module_guard.address")`, the Safe 1.5.0 module guard slot.
    bytes32 private constant MODULE_GUARD_SLOT = 0xb104e0b93118902c651344349b610029d694cfdec91c589c91ebafbcd0289947;
    address private constant SENTINEL = address(1);

    // ---- errors (custom only). ReleaseBlocked lives in the interface. ----
    error NotConfigured();
    error ModuleNotEnabled();
    error ModuleGuardSet();
    error TooManyOwners();
    error UnsupportedSafeVersion();
    error ZeroCommitment();
    error TooEarly(uint256 startableAt);
    error CooldownActive(uint256 startAllowedAt);
    error AlreadyPending();
    error NotPending();
    error NotYet(uint64 releaseAt);
    error NotOwnerOrSafe();
    error SoloCancelUsed();
    error SoloBudgetSpent();
    error WrongReveal();
    error InvalidHeirs(uint8 reason);
    error SwapFailed();
    error Reentrancy();
    error Overflow();
    error DelegateCallRefused();

    struct Vault {
        uint64 lastCheckIn; // last threshold activity
        uint64 releaseAt; // 0 = none pending
        uint64 startAllowedAt; // cooldown end
        uint32 cycle; // ++ on every threshold check-in
        uint8 soloCancels; // in this cycle
        bool configured;
        bool released;
        bytes32 commitment; // keccak256(abi.encode(heirs, heirThreshold, salt)); 0 after release
        bytes32 ownersHash; // keccak256(abi.encode(getOwners(), getThreshold())) when last looked at
        uint256 seenSafeNonce; // Safe.nonce() when last looked at
        uint256 checkInNonce; // Route B replay counter (used by the signed check-in, next PR)
        uint256 cancelNonce; // signed-cancel replay counter (next PR)
    }

    mapping(address safe => Vault) private _vaults;
    mapping(address safe => mapping(uint32 cycle => mapping(address owner => bool))) private _soloCancelUsed;
    /// @dev Global reentrancy lock, in storage on purpose (not transient): the same code runs on every chain.
    uint256 private _lock = 1;
    /// @dev This contract's own address, fixed at deployment. Run as delegatecall code (for example a Safe tx with
    /// operation 1), `address(this)` is the caller instead, and every state-changing entry point refuses to run.
    address private immutable SELF = address(this);

    /// @dev Every state-changing entry point: refuse delegatecall first, then take the lock.
    modifier nonReentrant() {
        if (address(this) != SELF) revert DelegateCallRefused();
        if (_lock != 1) revert Reentrancy();
        _lock = 2;
        _;
        _lock = 1;
    }

    // ------------------------------------------------------------------ configure and check-in

    /// @inheritdoc IHeirReleaseModule
    function configure(bytes32 commitment) external nonReentrant {
        if (commitment == bytes32(0)) revert ZeroCommitment();
        address safe = msg.sender;
        ISafeMinimal s = ISafeMinimal(safe);
        if (!s.isModuleEnabled(address(this))) revert ModuleNotEnabled();
        if (!_isSafe15(s.VERSION())) revert UnsupportedSafeVersion();
        if (_moduleGuard(s) != address(0)) revert ModuleGuardSet();
        if (s.getOwners().length > MAX_OWNERS) revert TooManyOwners();

        Vault storage v = _vaults[safe];
        v.commitment = commitment;
        v.configured = true;
        v.released = false;
        emit Configured(safe);
        _thresholdCheckIn(safe, v, CheckInCause.Configure);
    }

    /// @inheritdoc IHeirReleaseModule
    function checkIn() external nonReentrant {
        Vault storage v = _vaults[msg.sender];
        if (!v.configured) revert NotConfigured();
        _thresholdCheckIn(msg.sender, v, CheckInCause.RouteA);
    }

    // ------------------------------------------------------------------ release lifecycle

    /// @inheritdoc IHeirReleaseModule
    function startRelease(address safe) external nonReentrant {
        Vault storage v = _vaults[safe];
        if (!v.configured) revert ReleaseBlocked(BlockReason.NOT_CONFIGURED);
        if (_sync(safe, v)) return;
        uint8 blocked = _blockers(safe, v);
        if (blocked != 0) revert ReleaseBlocked(blocked);
        if (_pending(v)) revert AlreadyPending();
        uint256 startableAt = uint256(v.lastCheckIn) + INACTIVITY;
        if (block.timestamp < startableAt) revert TooEarly(startableAt);
        if (block.timestamp < v.startAllowedAt) revert CooldownActive(v.startAllowedAt);

        // No owners snapshot here: `_sync` returned false, so `ownersHash` already equals the current value.
        v.releaseAt = _u64(block.timestamp + DELAY);
        emit ReleaseStarted(safe, v.releaseAt);
    }

    /// @inheritdoc IHeirReleaseModule
    function sync(address safe) external nonReentrant returns (bool activity) {
        Vault storage v = _vaults[safe];
        if (!v.configured) return false;
        return _sync(safe, v);
    }

    /// @inheritdoc IHeirReleaseModule
    function cancelRelease(address safe) external nonReentrant {
        Vault storage v = _vaults[safe];
        if (!v.configured || !_pending(v)) revert NotPending();
        ISafeMinimal s = ISafeMinimal(safe);

        bool byTheSafe = msg.sender == safe;
        if (!byTheSafe && !s.isOwner(msg.sender)) revert NotOwnerOrSafe();

        // A threshold action (the Safe itself, or the only signer needed): a full check-in.
        if (byTheSafe || s.getThreshold() == 1) {
            _thresholdCheckIn(safe, v, CheckInCause.Cancel);
            emit ReleaseCancelled(safe, msg.sender, 0, 0);
            return;
        }
        // Solo cancel: liveness is NOT reset (D2).
        if (_soloCancelUsed[safe][v.cycle][msg.sender]) revert SoloCancelUsed();
        if (v.soloCancels >= MAX_SOLO_CANCELS_PER_CYCLE) revert SoloBudgetSpent();
        _soloCancelUsed[safe][v.cycle][msg.sender] = true;
        v.soloCancels++;
        v.releaseAt = 0;
        v.startAllowedAt = _u64(block.timestamp + COOLDOWN);
        emit ReleaseCancelled(safe, msg.sender, v.soloCancels, v.startAllowedAt);
    }

    /// @inheritdoc IHeirReleaseModule
    /// @dev Worst case (32 owners, 10 heirs, none shared): see `test_WorstCaseSwapGas`.
    function finalizeRelease(address safe, address[] calldata heirs, uint256 heirThreshold, bytes32 salt)
        external
        nonReentrant
    {
        Vault storage v = _vaults[safe];
        if (!v.configured) revert ReleaseBlocked(BlockReason.NOT_CONFIGURED);
        if (_sync(safe, v)) return;
        uint8 blocked = _blockers(safe, v);
        if (blocked != 0) revert ReleaseBlocked(blocked);
        if (!_pending(v)) revert NotPending();
        if (block.timestamp < v.releaseAt) revert NotYet(v.releaseAt);

        address[] memory hs = heirs;
        if (HeirReveal.commitment(hs, heirThreshold, salt) != v.commitment) revert WrongReveal();
        uint8 reason = HeirReveal.validate(safe, address(this), hs, heirThreshold);
        if (reason != HeirReveal.OK) revert InvalidHeirs(reason);

        // Effects before interactions (B4).
        v.released = true;
        v.configured = false;
        v.releaseAt = 0;
        v.commitment = bytes32(0);

        _swapOwners(ISafeMinimal(safe), hs, heirThreshold);
        emit Released(safe, uint8(heirThreshold));
    }

    // ------------------------------------------------------------------ views

    /// @inheritdoc IHeirReleaseModule
    function blockers(address safe) external view returns (uint8) {
        return _blockers(safe, _vaults[safe]);
    }

    /// @inheritdoc IHeirReleaseModule
    function validateReveal(address safe, address[] calldata heirs, uint256 heirThreshold, bytes32 salt)
        external
        view
        returns (bytes32 commitment, uint8 reason)
    {
        address[] memory hs = heirs;
        commitment = HeirReveal.commitment(hs, heirThreshold, salt);
        reason = HeirReveal.validate(safe, address(this), hs, heirThreshold);
    }

    /// @inheritdoc IHeirReleaseModule
    function vaultOf(address safe) external view returns (VaultView memory r) {
        Vault storage v = _vaults[safe];
        r = VaultView({
            lastCheckIn: v.lastCheckIn,
            releaseAt: v.releaseAt,
            startAllowedAt: v.startAllowedAt,
            cycle: v.cycle,
            soloCancels: v.soloCancels,
            configured: v.configured,
            released: v.released,
            commitment: v.commitment,
            ownersHash: v.ownersHash,
            seenSafeNonce: v.seenSafeNonce,
            checkInNonce: v.checkInNonce,
            cancelNonce: v.cancelNonce
        });
    }

    /// @inheritdoc IHeirReleaseModule
    function soloCancelAvailable(address safe, address owner) external view returns (bool) {
        Vault storage v = _vaults[safe];
        return !_soloCancelUsed[safe][v.cycle][owner] && v.soloCancels < MAX_SOLO_CANCELS_PER_CYCLE;
    }

    // ------------------------------------------------------------------ internals

    /// @dev Threshold activity: new cycle, fresh liveness, nothing pending, the Safe looked at again.
    function _thresholdCheckIn(address safe, Vault storage v, CheckInCause cause) private {
        ISafeMinimal s = ISafeMinimal(safe);
        v.lastCheckIn = _u64(block.timestamp);
        v.cycle++;
        v.soloCancels = 0;
        v.releaseAt = 0;
        v.startAllowedAt = 0;
        v.ownersHash = _ownersHash(s);
        v.seenSafeNonce = s.nonce();
        emit CheckedIn(safe, uint8(cause));
    }

    /// @dev B3: any owner or threshold change, by any path, or a Safe nonce bump, is threshold activity. The
    /// owners/threshold hash is compared by value, so a change undone before finalize (A to B to A) is not
    /// activity (review B2). Plain module spending changes neither and is not liveness. Returns true when it
    /// recorded activity; the caller then returns without starting or finalizing.
    function _sync(address safe, Vault storage v) private returns (bool) {
        ISafeMinimal s = ISafeMinimal(safe);
        uint256 nonceNow = s.nonce();
        bool nonceMoved = nonceNow != v.seenSafeNonce;
        bool ownersMoved = _ownersHash(s) != v.ownersHash;
        if (!nonceMoved && !ownersMoved) return false;
        uint256 oldNonce = v.seenSafeNonce;
        emit ActivityDetected(safe, oldNonce, nonceNow, ownersMoved);
        _thresholdCheckIn(safe, v, ownersMoved ? CheckInCause.OwnersChanged : CheckInCause.NonceChanged);
        return true;
    }

    function _blockers(address safe, Vault storage v) private view returns (uint8 r) {
        if (!v.configured) return BlockReason.NOT_CONFIGURED;
        ISafeMinimal s = ISafeMinimal(safe);
        if (!s.isModuleEnabled(address(this))) r |= BlockReason.MODULE_DISABLED;
        if (_moduleGuard(s) != address(0)) r |= BlockReason.MODULE_GUARD_SET;
        if (s.getOwners().length > MAX_OWNERS) r |= BlockReason.TOO_MANY_OWNERS;
    }

    /// @dev Pending and not expired: `releaseAt != 0 && now <= releaseAt + FINALIZE_WINDOW`.
    function _pending(Vault storage v) private view returns (bool) {
        return v.releaseAt != 0 && block.timestamp <= uint256(v.releaseAt) + FINALIZE_WINDOW;
    }

    /// @dev Spec 2.3. Each step is a call the Safe makes to itself through the module; any failure reverts all.
    /// 1. add every heir that is not yet an owner (threshold 1 only inside this call, the module guard is zero);
    /// 2. remove every owner that is not an heir, walking the list once with `prev`;
    /// 3. set the heirs' threshold; 4. post-check.
    function _swapOwners(ISafeMinimal s, address[] memory heirs, uint256 heirThreshold) private {
        for (uint256 i = 0; i < heirs.length; i++) {
            if (!s.isOwner(heirs[i])) {
                _viaSafe(s, abi.encodeCall(ISafeMinimal.addOwnerWithThreshold, (heirs[i], 1)));
            }
        }
        address[] memory owners = s.getOwners();
        address prev = SENTINEL;
        for (uint256 i = 0; i < owners.length; i++) {
            if (_contains(heirs, owners[i])) {
                prev = owners[i];
            } else {
                _viaSafe(s, abi.encodeCall(ISafeMinimal.removeOwner, (prev, owners[i], 1)));
            }
        }
        _viaSafe(s, abi.encodeCall(ISafeMinimal.changeThreshold, (heirThreshold)));

        address[] memory result = s.getOwners();
        if (result.length != heirs.length || s.getThreshold() != heirThreshold) revert SwapFailed();
        for (uint256 i = 0; i < heirs.length; i++) {
            if (!s.isOwner(heirs[i])) revert SwapFailed();
        }
    }

    function _viaSafe(ISafeMinimal s, bytes memory data) private {
        if (!s.execTransactionFromModule(address(s), 0, data, 0)) revert SwapFailed();
    }

    function _contains(address[] memory list, address a) private pure returns (bool) {
        for (uint256 i = 0; i < list.length; i++) {
            if (list[i] == a) return true;
        }
        return false;
    }

    function _ownersHash(ISafeMinimal s) private view returns (bytes32) {
        return keccak256(abi.encode(s.getOwners(), s.getThreshold()));
    }

    /// @dev `getModuleGuard` is internal on the 1.5.0 tag, so read the slot.
    function _moduleGuard(ISafeMinimal s) private view returns (address) {
        bytes memory raw = s.getStorageAt(uint256(MODULE_GUARD_SLOT), 1);
        return address(uint160(uint256(bytes32(raw))));
    }

    /// @dev "1.5.x": a Safe v1.5 (the only supported line; F13).
    function _isSafe15(string memory version) private pure returns (bool) {
        bytes memory b = bytes(version);
        return b.length >= 4 && b[0] == "1" && b[1] == "." && b[2] == "5" && b[3] == ".";
    }

    function _u64(uint256 x) private pure returns (uint64) {
        if (x > type(uint64).max) revert Overflow();
        return uint64(x);
    }
}
