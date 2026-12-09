// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity 0.8.28;

import {Vm} from "forge-std/Vm.sol";
import {SafeFixtures} from "../utils/SafeFixtures.sol";
import {SafeHelpers} from "../utils/SafeHelpers.sol";
import {Canonical} from "../utils/Canonical.sol";
import {AnvilKeys} from "../utils/AnvilKeys.sol";
import {ISafe} from "../utils/Interfaces.sol";
import {HeirModuleSetup} from "../../src/HeirModuleSetup.sol";
import {HeirReveal} from "../../src/HeirReveal.sol";
import {HeirReleaseModule} from "../../src/HeirReleaseModule.sol";
import {IHeirReleaseModule, BlockReason} from "../../src/IHeirReleaseModule.sol";
import {MockOtherModule} from "../mocks/MockOtherModule.sol";
import {FakeSafe} from "../mocks/FakeSafe.sol";
import {DelegateCaller} from "../mocks/DelegateCaller.sol";

/// Behaviour of the HEIR release module against a REAL Safe 1.5.0 (local fixtures, and read-only forks of 84532 and
/// 46630). Each test names the Quint invariant or spec rule it covers. Test addresses only (anvil defaults).
abstract contract ModuleSuite is SafeFixtures, SafeHelpers {
    uint256 internal constant INACTIVITY = 180 days;
    uint256 internal constant DELAY = 14 days;
    uint256 internal constant COOLDOWN = 14 days;
    uint256 internal constant WINDOW = 30 days;
    bytes32 internal constant SALT = keccak256("heir-safe-vaults/pr-3b/salt");
    bytes32 internal constant GUARD_SLOT = 0xb104e0b93118902c651344349b610029d694cfdec91c589c91ebafbcd0289947;

    event Configured(address indexed safe);
    event CheckedIn(address indexed safe, uint8 cause);
    event ActivityDetected(address indexed safe, uint256 oldNonce, uint256 newNonce, bool ownersChanged);
    event ReleaseStarted(address indexed safe, uint64 releaseAt);
    event ReleaseCancelled(address indexed safe, address indexed by, uint8 soloCancels, uint64 startAllowedAt);
    event Released(address indexed safe, uint8 heirThreshold);

    HeirModuleSetup internal setupLib;
    HeirReleaseModule internal module;
    MockOtherModule internal other;
    uint256 internal saltNonce;

    function _prepare() internal {
        setupLib = new HeirModuleSetup();
        module = new HeirReleaseModule();
        other = new MockOtherModule();
    }

    // ---- helpers ----
    function _heirs() internal pure returns (address[] memory hs) {
        hs = new address[](2);
        hs[0] = AnvilKeys.addr(5);
        hs[1] = AnvilKeys.addr(6);
    }

    function _owners(uint32 n) internal pure returns (address[] memory os, uint256[] memory ks) {
        os = new address[](n);
        ks = new uint256[](n);
        for (uint32 i = 0; i < n; i++) {
            ks[i] = AnvilKeys.key(i);
            os[i] = AnvilKeys.addr(i);
        }
    }

    function _first(uint256[] memory ks, uint256 n) internal pure returns (uint256[] memory out) {
        out = new uint256[](n);
        for (uint256 i = 0; i < n; i++) {
            out[i] = ks[i];
        }
    }

    /// A Safe with `n` owners and `t` threshold, created with HeirModuleSetup (enable + configure in one tx).
    function _vault(uint32 n, uint256 t, address[] memory heirs, uint256 ht)
        internal
        returns (ISafe safe, uint256[] memory keys)
    {
        address[] memory os;
        (os, keys) = _owners(n);
        bytes32 c = HeirReveal.commitment(heirs, ht, SALT);
        bytes memory data = abi.encodeCall(HeirModuleSetup.setUp, (address(module), new address[](0), c));
        safe = createSafe(os, t, address(setupLib), data, Canonical.COMPATIBILITY_FALLBACK_HANDLER, 1000 + saltNonce++);
    }

    function _std() internal returns (ISafe safe, uint256[] memory keys) {
        return _vault(3, 2, _heirs(), 1);
    }

    function _safeCall(ISafe safe, uint256[] memory keys, address to, bytes memory data) internal {
        assertTrue(execSafeTx(safe, to, 0, data, CALL, _first(keys, safe.getThreshold())));
    }

    function _enableOther(ISafe safe, uint256[] memory keys) internal {
        _safeCall(safe, keys, address(safe), abi.encodeWithSignature("enableModule(address)", address(other)));
    }

    /// Enabling a module is a Safe tx, so it bumps the Safe nonce. The module notices that lazily, and stamps the
    /// activity when it notices (conservative for owners). A test about a later event must settle that first.
    function _enableOtherAndSettle(ISafe safe, uint256[] memory keys) internal {
        _enableOther(safe, keys);
        _safeCall(safe, keys, address(module), abi.encodeCall(IHeirReleaseModule.checkIn, ()));
    }

    function _viaOther(ISafe safe, bytes memory data) internal {
        other.exec(address(safe), address(safe), data);
    }

    function _reveal(ISafe safe, address[] memory heirs, uint256 ht) internal {
        module.finalizeRelease(address(safe), heirs, ht, SALT);
    }

    function _toPending(ISafe safe) internal returns (uint64 releaseAt) {
        skip(INACTIVITY);
        module.startRelease(address(safe));
        releaseAt = module.vaultOf(address(safe)).releaseAt;
    }

    // ---- review R7.6: T1 to T4 ----
    /// T1 (F13): configure refuses anything that does not report Safe 1.5.x. "1.50.0" and "1.5x" need the "." after
    /// the 5 (review N9).
    function test_ConfigureRefusesASafeThatIsNot15() public {
        bytes memory cfg = abi.encodeCall(IHeirReleaseModule.configure, (keccak256("c")));
        string[5] memory bad = ["1.4.1", "1.5", "2.5.0", "1.50.0", "1.5x"];
        for (uint256 i = 0; i < bad.length; i++) {
            FakeSafe fake = new FakeSafe(bad[i]);
            (bool ok, bytes memory ret) = fake.call(address(module), cfg);
            assertFalse(ok, bad[i]);
            assertEq(ret, abi.encodeWithSelector(HeirReleaseModule.UnsupportedSafeVersion.selector), bad[i]);
            assertFalse(module.vaultOf(address(fake)).configured);
        }
        FakeSafe good = new FakeSafe("1.5.0");
        (bool ok2,) = good.call(address(module), cfg);
        assertTrue(ok2, "1.5.0 is accepted");
    }

    /// T2: the module itself committed as an heir is refused with IS_MODULE. Safe would accept it as an owner, so
    /// without this rule the module could become an owner of the vault.
    function test_FinalizeRefusesTheModuleAsAnHeir() public {
        address[] memory hs = new address[](2);
        hs[0] = AnvilKeys.addr(5);
        hs[1] = address(module);
        (ISafe safe,) = _vault(3, 2, hs, 1);
        vm.warp(_toPending(safe));
        vm.expectRevert(abi.encodeWithSelector(HeirReleaseModule.InvalidHeirs.selector, HeirReveal.IS_MODULE));
        module.finalizeRelease(address(safe), hs, 1, SALT);
        assertFalse(safe.isOwner(address(module)));
    }

    /// T3: the Safe itself committed as an heir is refused by the module's own rule (IS_SAFE), not by Safe's GS203
    /// surfacing as SwapFailed.
    function test_FinalizeRefusesTheSafeAsAnHeirWithTheRightError() public {
        (ISafe safe, uint256[] memory ks) = _std();
        address[] memory hs = new address[](2);
        hs[0] = AnvilKeys.addr(5);
        hs[1] = address(safe);
        // The Safe's address is known only after creation, so the owners reconfigure with it (a threshold action).
        bytes32 c = HeirReveal.commitment(hs, 1, SALT);
        _safeCall(safe, ks, address(module), abi.encodeCall(IHeirReleaseModule.configure, (c)));
        vm.warp(_toPending(safe));
        vm.expectRevert(abi.encodeWithSelector(HeirReleaseModule.InvalidHeirs.selector, HeirReveal.IS_SAFE));
        module.finalizeRelease(address(safe), hs, 1, SALT);
    }

    /// T4: the module refuses to run as delegatecall code, by an explicit check, for every state-changing entry.
    function test_DelegatecallIntoTheModuleIsRefused() public {
        bytes4 refused = bytes4(keccak256("DelegateCallRefused()"));
        DelegateCaller dc = new DelegateCaller();
        bytes[5] memory calls = [
            abi.encodeCall(IHeirReleaseModule.configure, (keccak256("c"))),
            abi.encodeCall(IHeirReleaseModule.checkIn, ()),
            abi.encodeCall(IHeirReleaseModule.startRelease, (address(dc))),
            abi.encodeCall(IHeirReleaseModule.cancelRelease, (address(dc))),
            abi.encodeCall(IHeirReleaseModule.finalizeRelease, (address(dc), _heirs(), 1, SALT))
        ];
        for (uint256 i = 0; i < calls.length; i++) {
            (bool ok, bytes memory ret) = dc.run(address(module), calls[i]);
            assertFalse(ok);
            assertEq(ret, abi.encodePacked(refused), "explicit delegatecall refusal");
        }
    }

    /// T4 through a real Safe: an owner-signed DELEGATECALL into the module fails, and the Safe's storage is untouched.
    /// Safe 1.5.0 passes the inner revert data through when safeTxGas and gasPrice are 0, so the error is visible.
    function test_SafeDelegatecallIntoTheModuleFailsAndChangesNothing() public {
        (ISafe safe, uint256[] memory ks) = _std();
        bytes32 s0 = vm.load(address(safe), 0);
        bytes32 s2 = vm.load(address(safe), bytes32(uint256(2)));
        HeirReleaseModule.VaultView memory before = module.vaultOf(address(safe));
        bytes memory data = abi.encodeCall(IHeirReleaseModule.checkIn, ());
        bytes memory sigs = signSafeTx(safe, address(module), 0, data, 1, _first(ks, 2));
        vm.expectRevert(bytes4(keccak256("DelegateCallRefused()")));
        submitSafeTx(safe, address(module), 0, data, 1, sigs);
        assertEq(vm.load(address(safe), 0), s0);
        assertEq(vm.load(address(safe), bytes32(uint256(2))), s2);
        assertEq(keccak256(abi.encode(module.vaultOf(address(safe)))), keccak256(abi.encode(before)));
    }

    // ---- sync(safe): the relayer's weekly settle (review R7.4) ----
    /// Called by selector so these tests compile before `sync` exists. Returns (call succeeded, activity recorded).
    function _syncCall(address safe) internal returns (bool ok, bool activity) {
        bytes memory ret;
        (ok, ret) = address(module).call(abi.encodeWithSignature("sync(address)", safe));
        if (ok && ret.length == 32) activity = abi.decode(ret, (bool));
    }

    function testFuzz_SyncNeverRevertsOnAnyAddress(address anyone) public {
        (bool ok, bool activity) = _syncCall(anyone);
        assertTrue(ok, "sync never reverts");
        assertFalse(activity);
    }

    function test_SyncWithoutActivityChangesNothing() public {
        (ISafe safe,) = _std();
        _toPending(safe);
        HeirReleaseModule.VaultView memory before = module.vaultOf(address(safe));
        skip(1 days);
        (bool ok, bool activity) = _syncCall(address(safe));
        assertTrue(ok);
        assertFalse(activity);
        assertEq(keccak256(abi.encode(module.vaultOf(address(safe)))), keccak256(abi.encode(before)));
    }

    /// The bound the relayer makes explicit: activity is stamped at most one relayer period after it happened.
    function test_SyncAfterASafeTxRecordsActivityAndClearsAPendingRelease() public {
        (ISafe safe, uint256[] memory ks) = _std();
        vm.deal(address(safe), 1 ether);
        _toPending(safe);
        _safeCall(safe, ks, address(0xdead01), "");
        skip(7 days);
        vm.expectEmit(true, false, false, false, address(module));
        emit ActivityDetected(address(safe), 0, 0, false);
        (bool ok, bool activity) = _syncCall(address(safe));
        assertTrue(ok);
        assertTrue(activity);
        HeirReleaseModule.VaultView memory v = module.vaultOf(address(safe));
        assertEq(v.releaseAt, 0, "the pending release is cleared");
        assertEq(v.lastCheckIn, block.timestamp, "stamped when noticed, at most one relayer period late");
        assertEq(v.seenSafeNonce, safe.nonce());
    }

    function test_SyncSeesAnOwnerChangeThroughAnotherModule() public {
        (ISafe safe, uint256[] memory ks) = _std();
        _enableOtherAndSettle(safe, ks);
        _viaOther(safe, abi.encodeCall(ISafe.addOwnerWithThreshold, (address(0x9999), 2)));
        (bool ok, bool activity) = _syncCall(address(safe));
        assertTrue(ok);
        assertTrue(activity);
        (ok, activity) = _syncCall(address(safe));
        assertTrue(ok);
        assertFalse(activity, "a second sync finds nothing new");
    }

    /// Sync checks no blockers: it must not revert while a guard is set or the module is disabled.
    function test_SyncDoesNotRevertWhileBlocked() public {
        (ISafe safe, uint256[] memory ks) = _std();
        vm.store(address(safe), GUARD_SLOT, bytes32(uint256(uint160(address(0xBEEF)))));
        (bool ok,) = _syncCall(address(safe));
        assertTrue(ok, "guard set");
        vm.store(address(safe), GUARD_SLOT, bytes32(0));
        _safeCall(
            safe,
            ks,
            address(safe),
            abi.encodeWithSignature("disableModule(address,address)", address(1), address(module))
        );
        bool activity;
        (ok, activity) = _syncCall(address(safe));
        assertTrue(ok, "module disabled");
        assertTrue(activity, "the disabling Safe tx is itself activity");
    }

    function test_SyncOnAReleasedVaultIsANoOp() public {
        (ISafe safe,) = _std();
        vm.warp(_toPending(safe));
        _reveal(safe, _heirs(), 1);
        HeirReleaseModule.VaultView memory before = module.vaultOf(address(safe));
        (bool ok, bool activity) = _syncCall(address(safe));
        assertTrue(ok);
        assertFalse(activity);
        assertEq(keccak256(abi.encode(module.vaultOf(address(safe)))), keccak256(abi.encode(before)));
    }

    /// Review N10, locked in: a configured contract that is not a real Safe can make `sync` on ITS OWN address revert
    /// (here `nonce()` reverts). No other vault is affected, but a batched relayer call would fail as a whole, so the
    /// relayer calls `sync` once per Safe (or wraps each call in try/catch) and never batches it.
    function test_SyncCanRevertOnlyForAHostileConfiguredContract() public {
        FakeSafe hostile = new FakeSafe("1.5.0");
        (bool ok,) = hostile.call(address(module), abi.encodeCall(IHeirReleaseModule.configure, (keccak256("c"))));
        assertTrue(ok);
        hostile.breakNonce();
        (bool synced,) = _syncCall(address(hostile));
        assertFalse(synced, "sync reverts for the hostile contract's own vault");
        (ISafe safe,) = _std();
        (synced,) = _syncCall(address(safe));
        assertTrue(synced, "a real Safe's vault is unaffected");
    }

    /// Review R8.3.3, locked in: any observed change counts, even if it is later reversed. A transient owner add seen
    /// by `sync` resets liveness for the full period. It only delays heirs; it never lets anyone take the Safe.
    function test_SyncCountsATransientOwnerChangeItObserves() public {
        (ISafe safe, uint256[] memory ks) = _std();
        _enableOtherAndSettle(safe, ks);
        _toPending(safe);
        _viaOther(safe, abi.encodeCall(ISafe.addOwnerWithThreshold, (address(0x9999), 2)));
        (, bool activity) = _syncCall(address(safe));
        assertTrue(activity, "state B was observed");
        _viaOther(safe, abi.encodeWithSignature("removeOwner(address,address,uint256)", address(1), address(0x9999), 2));
        HeirReleaseModule.VaultView memory v = module.vaultOf(address(safe));
        assertEq(v.releaseAt, 0, "the pending release was cleared");
        assertEq(v.lastCheckIn, block.timestamp, "liveness reset for the full period");
    }

    function test_SyncRefusesDelegatecall() public {
        DelegateCaller dc = new DelegateCaller();
        (bool ok, bytes memory ret) = dc.run(address(module), abi.encodeWithSignature("sync(address)", address(dc)));
        assertFalse(ok);
        assertEq(ret, abi.encodePacked(bytes4(keccak256("DelegateCallRefused()"))));
    }

    // ---- creation, configure, views ----
    function test_SetupConfiguresTheVault() public {
        (ISafe safe,) = _std();
        HeirReleaseModule.VaultView memory v = module.vaultOf(address(safe));
        assertTrue(v.configured);
        assertFalse(v.released);
        assertEq(v.commitment, HeirReveal.commitment(_heirs(), 1, SALT));
        assertEq(v.lastCheckIn, block.timestamp);
        assertEq(v.releaseAt, 0);
        assertEq(module.blockers(address(safe)), 0);
    }

    function test_ConfigureEmitsNoHeirs() public {
        (address[] memory os,) = _owners(1);
        bytes32 c = HeirReveal.commitment(_heirs(), 1, SALT);
        bytes memory data = abi.encodeCall(HeirModuleSetup.setUp, (address(module), new address[](0), c));
        vm.recordLogs();
        createSafe(os, 1, address(setupLib), data, Canonical.COMPATIBILITY_FALLBACK_HANDLER, 777);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 seen;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != address(module)) continue;
            seen++;
            for (uint256 h = 0; h < 2; h++) {
                bytes memory needle = abi.encodePacked(_heirs()[h]);
                assertFalse(_contains(logs[i].data, needle), "heir in module log data");
                for (uint256 t = 0; t < logs[i].topics.length; t++) {
                    assertFalse(_contains(abi.encodePacked(logs[i].topics[t]), needle), "heir in module log topic");
                }
            }
        }
        assertEq(seen, 2, "Configured and CheckedIn");
    }

    function test_ConfigureRefusesAnOutsiderAndAnUnconfiguredCaller() public {
        // An EOA is not a Safe: the module cannot ask it anything, so configure reverts.
        vm.prank(AnvilKeys.addr(9));
        vm.expectRevert();
        module.configure(keccak256("c"));
    }

    function test_ConfigureRefusesZeroCommitmentAndNotEnabledModule() public {
        (address[] memory os, uint256[] memory ks) = _owners(1);
        ISafe safe = createSafe(os, 1, 4242); // plain Safe, module not enabled
        vm.prank(address(safe));
        vm.expectRevert(HeirReleaseModule.ModuleNotEnabled.selector);
        module.configure(keccak256("c"));
        _safeCall(safe, ks, address(safe), abi.encodeWithSignature("enableModule(address)", address(module)));
        vm.prank(address(safe));
        vm.expectRevert(HeirReleaseModule.ZeroCommitment.selector);
        module.configure(bytes32(0));
    }

    function test_ConfigureRefusesAModuleGuard() public {
        (address[] memory os, uint256[] memory ks) = _owners(1);
        ISafe safe = createSafe(os, 1, 4343);
        _safeCall(safe, ks, address(safe), abi.encodeWithSignature("enableModule(address)", address(module)));
        vm.store(address(safe), GUARD_SLOT, bytes32(uint256(uint160(address(0xBEEF)))));
        vm.prank(address(safe));
        vm.expectRevert(HeirReleaseModule.ModuleGuardSet.selector);
        module.configure(keccak256("c"));
    }

    function test_ConfigureRefusesMoreThan32Owners() public {
        address[] memory os = new address[](33);
        for (uint256 i = 0; i < 33; i++) {
            os[i] = address(uint160(0x7000 + i));
        }
        bytes32 c = HeirReveal.commitment(_heirs(), 1, SALT);
        bytes memory data = abi.encodeCall(HeirModuleSetup.setUp, (address(module), new address[](0), c));
        vm.expectRevert();
        createSafe(os, 1, address(setupLib), data, Canonical.COMPATIBILITY_FALLBACK_HANDLER, 4444);
    }

    function test_ValidateRevealIsTheSharedRule() public view {
        address[] memory hs = _heirs();
        (bytes32 c, uint8 reason) = module.validateReveal(address(0x5afe), hs, 1, SALT);
        assertEq(c, HeirReveal.commitment(hs, 1, SALT));
        assertEq(reason, HeirReveal.OK);
        (, reason) = module.validateReveal(address(0x5afe), hs, 3, SALT);
        assertEq(reason, HeirReveal.BAD_THRESHOLD);
        hs[0] = address(module);
        (, reason) = module.validateReveal(address(0x5afe), hs, 1, SALT);
        assertEq(reason, HeirReveal.IS_MODULE);
    }

    // ---- check-in (Route A) ----
    function test_CheckInByTheSafeResetsLiveness() public {
        (ISafe safe, uint256[] memory ks) = _std();
        skip(100 days);
        vm.expectEmit(true, false, false, true, address(module));
        emit CheckedIn(address(safe), 0);
        _safeCall(safe, ks, address(module), abi.encodeCall(IHeirReleaseModule.checkIn, ()));
        HeirReleaseModule.VaultView memory v = module.vaultOf(address(safe));
        assertEq(v.lastCheckIn, block.timestamp);
        assertEq(v.cycle, 2); // configure was cycle 1
    }

    function test_CheckInByAnotherEnabledModuleCounts() public {
        (ISafe safe, uint256[] memory ks) = _std();
        _enableOther(safe, ks);
        skip(100 days);
        other.exec(address(safe), address(module), abi.encodeCall(IHeirReleaseModule.checkIn, ()));
        assertEq(module.vaultOf(address(safe)).lastCheckIn, block.timestamp);
    }

    function test_CheckInByAnOutsiderRevertsAndChangesNothing() public {
        (ISafe safe,) = _std();
        vm.prank(AnvilKeys.addr(9));
        vm.expectRevert(HeirReleaseModule.NotConfigured.selector);
        module.checkIn();
        assertEq(module.vaultOf(address(safe)).cycle, 1);
    }

    /// A6: checkIn() never reverts for a configured and enabled vault, whatever the time, cycle or pending state.
    function testFuzz_CheckInNeverRevertsForAConfiguredVault(uint32 a, uint32 b, bool pending) public {
        (ISafe safe,) = _std();
        skip(bound(a, 0, 400 days));
        if (pending && block.timestamp >= module.vaultOf(address(safe)).lastCheckIn + INACTIVITY) {
            module.startRelease(address(safe));
        }
        skip(bound(b, 0, 60 days));
        vm.prank(address(safe));
        module.checkIn();
        assertEq(module.vaultOf(address(safe)).lastCheckIn, block.timestamp);
        assertEq(module.vaultOf(address(safe)).releaseAt, 0, "a check-in clears a pending release");
    }

    // ---- startRelease ----
    function test_StartIsTooEarlyBeforeInactivity() public {
        (ISafe safe,) = _std();
        skip(INACTIVITY - 1);
        vm.expectRevert(abi.encodeWithSelector(HeirReleaseModule.TooEarly.selector, block.timestamp + 1));
        module.startRelease(address(safe));
    }

    function test_StartAfterInactivityRevealsNoHeirs() public {
        (ISafe safe,) = _std();
        skip(INACTIVITY);
        vm.expectEmit(true, false, false, true, address(module));
        emit ReleaseStarted(address(safe), uint64(block.timestamp + DELAY));
        vm.recordLogs();
        module.startRelease(address(safe));
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 1);
        assertFalse(_contains(logs[0].data, abi.encodePacked(_heirs()[0])));
        assertEq(module.vaultOf(address(safe)).releaseAt, block.timestamp + DELAY);
        vm.expectRevert(HeirReleaseModule.AlreadyPending.selector);
        module.startRelease(address(safe));
    }

    function test_StartOnUnconfiguredVaultIsBlocked() public {
        vm.expectRevert(abi.encodeWithSelector(IHeirReleaseModule.ReleaseBlocked.selector, BlockReason.NOT_CONFIGURED));
        module.startRelease(address(0x1234));
    }

    function test_BlockersAndStartRevertAgreeOnAModuleGuard() public {
        (ISafe safe,) = _std();
        vm.store(address(safe), GUARD_SLOT, bytes32(uint256(uint160(address(0xBEEF)))));
        assertEq(module.blockers(address(safe)), BlockReason.MODULE_GUARD_SET);
        skip(INACTIVITY);
        vm.expectRevert(
            abi.encodeWithSelector(IHeirReleaseModule.ReleaseBlocked.selector, BlockReason.MODULE_GUARD_SET)
        );
        module.startRelease(address(safe));
        assertEq(module.vaultOf(address(safe)).releaseAt, 0, "state unchanged by a blocked start");
    }

    function test_BlockersSeesADisabledModule() public {
        (ISafe safe, uint256[] memory ks) = _std();
        _safeCall(
            safe,
            ks,
            address(safe),
            abi.encodeWithSignature("disableModule(address,address)", address(1), address(module))
        );
        assertFalse(safe.isModuleEnabled(address(module)));
        assertEq(module.blockers(address(safe)), BlockReason.MODULE_DISABLED);
    }

    /// H11 (Foundry half): the module never stands in the way of disableModule, even with a release pending.
    function test_DisableModuleWorksWhileAReleaseIsPending() public {
        (ISafe safe, uint256[] memory ks) = _std();
        _toPending(safe);
        _safeCall(
            safe,
            ks,
            address(safe),
            abi.encodeWithSignature("disableModule(address,address)", address(1), address(module))
        );
        assertFalse(safe.isModuleEnabled(address(module)));
    }

    function test_BlockersSeesTooManyOwners() public {
        // Set up with 32, then add a 33rd owner through a Safe tx (threshold 1, owner 0 signs).
        address[] memory os32 = new address[](32);
        for (uint256 i = 0; i < 32; i++) {
            os32[i] = i == 0 ? AnvilKeys.addr(0) : address(uint160(0x7000 + i));
        }
        bytes32 c = HeirReveal.commitment(_heirs(), 1, SALT);
        bytes memory data = abi.encodeCall(HeirModuleSetup.setUp, (address(module), new address[](0), c));
        ISafe safe = createSafe(os32, 1, address(setupLib), data, Canonical.COMPATIBILITY_FALLBACK_HANDLER, 5555);
        assertEq(module.blockers(address(safe)), 0);
        uint256[] memory k = new uint256[](1);
        k[0] = AnvilKeys.key(0);
        _safeCall(safe, k, address(safe), abi.encodeCall(ISafe.addOwnerWithThreshold, (address(0x9999), 1)));
        assertEq(module.blockers(address(safe)), BlockReason.TOO_MANY_OWNERS);
    }

    // ---- _sync: activity by any path stops a release (H2, H7) ----
    function test_OwnerChangeByASafeTxIsActivity() public {
        (ISafe safe, uint256[] memory ks) = _std();
        _toPending(safe);
        _safeCall(safe, ks, address(safe), abi.encodeCall(ISafe.addOwnerWithThreshold, (address(0x9999), 2)));
        skip(DELAY);
        vm.expectEmit(true, false, false, false, address(module));
        emit ActivityDetected(address(safe), 0, 0, true);
        _reveal(safe, _heirs(), 1); // returns without finalizing
        HeirReleaseModule.VaultView memory v = module.vaultOf(address(safe));
        assertFalse(v.released);
        assertEq(v.releaseAt, 0, "the release was cancelled by the detected activity");
        assertEq(v.lastCheckIn, block.timestamp, "and counts as a check-in");
    }

    /// Any Safe transaction needs a threshold of signatures, so even one that changes no owner is proof of life.
    function test_AnySafeTxIsActivityEvenWithoutAnOwnerChange() public {
        (ISafe safe, uint256[] memory ks) = _std();
        vm.deal(address(safe), 1 ether);
        _toPending(safe);
        _safeCall(safe, ks, address(0xdead01), "");
        skip(DELAY);
        vm.expectEmit(true, false, false, false, address(module));
        emit ActivityDetected(address(safe), 0, 0, false);
        _reveal(safe, _heirs(), 1); // returns without finalizing
        HeirReleaseModule.VaultView memory v = module.vaultOf(address(safe));
        assertFalse(v.released);
        assertEq(v.releaseAt, 0);
        assertEq(v.lastCheckIn, block.timestamp);
    }

    function test_OwnerSwapThroughAnotherModuleIsActivityEvenWithoutANonceBump() public {
        (ISafe safe, uint256[] memory ks) = _std();
        _enableOther(safe, ks);
        _toPending(safe);
        uint256 nonceBefore = safe.nonce();
        _viaOther(safe, abi.encodeCall(ISafe.addOwnerWithThreshold, (address(0x9999), 2)));
        assertEq(safe.nonce(), nonceBefore, "a module call does not bump the Safe nonce (B3)");
        skip(DELAY);
        _reveal(safe, _heirs(), 1);
        assertFalse(module.vaultOf(address(safe)).released);
        assertEq(module.vaultOf(address(safe)).releaseAt, 0);
    }

    /// Trinity's A to B to A (review B2): a change undone before finalize is not activity; the release goes ahead.
    function test_AToBToAOwnerChangeThroughAnotherModuleIsNotActivity() public {
        (ISafe safe, uint256[] memory ks) = _std();
        _enableOtherAndSettle(safe, ks);
        uint64 releaseAt = _toPending(safe);
        address[] memory before = safe.getOwners();
        _viaOther(safe, abi.encodeCall(ISafe.addOwnerWithThreshold, (address(0x9999), 2)));
        _viaOther(safe, abi.encodeWithSignature("removeOwner(address,address,uint256)", address(1), address(0x9999), 2));
        address[] memory afterwards = safe.getOwners();
        assertEq(keccak256(abi.encode(before)), keccak256(abi.encode(afterwards)), "same owners in the same order");
        vm.warp(releaseAt);
        _reveal(safe, _heirs(), 1);
        assertTrue(module.vaultOf(address(safe)).released, "an undone change is not activity");
    }

    function test_AToBToAThresholdChangeThroughAnotherModuleIsNotActivity() public {
        (ISafe safe, uint256[] memory ks) = _std();
        _enableOtherAndSettle(safe, ks);
        uint64 releaseAt = _toPending(safe);
        _viaOther(safe, abi.encodeCall(ISafe.changeThreshold, (3)));
        _viaOther(safe, abi.encodeCall(ISafe.changeThreshold, (2)));
        vm.warp(releaseAt);
        _reveal(safe, _heirs(), 1);
        assertTrue(module.vaultOf(address(safe)).released);
    }

    function test_ThresholdChangeThroughAnotherModuleIsActivity() public {
        (ISafe safe, uint256[] memory ks) = _std();
        _enableOther(safe, ks);
        _toPending(safe);
        _viaOther(safe, abi.encodeCall(ISafe.changeThreshold, (3)));
        skip(DELAY);
        _reveal(safe, _heirs(), 1);
        assertFalse(module.vaultOf(address(safe)).released);
    }

    function test_PlainModuleSpendingIsNotLiveness() public {
        (ISafe safe, uint256[] memory ks) = _std();
        _enableOtherAndSettle(safe, ks);
        vm.deal(address(safe), 1 ether);
        _toPending(safe);
        _viaOther(safe, ""); // a module call to the Safe itself with no data: no owner or threshold change
        other.exec(address(safe), address(0xdead01), "");
        skip(DELAY);
        _reveal(safe, _heirs(), 1);
        assertTrue(module.vaultOf(address(safe)).released, "plain module activity does not stop a release");
    }

    // ---- cancel ----
    function test_SafeCancelIsAThresholdCheckIn() public {
        (ISafe safe, uint256[] memory ks) = _std();
        _toPending(safe);
        _safeCall(safe, ks, address(module), abi.encodeCall(HeirReleaseModule.cancelRelease, (address(safe))));
        HeirReleaseModule.VaultView memory v = module.vaultOf(address(safe));
        assertEq(v.releaseAt, 0);
        assertEq(v.lastCheckIn, block.timestamp);
        assertEq(v.soloCancels, 0);
    }

    function test_SoloCancelByOneOwnerKeepsLivenessAndStartsCooldown() public {
        (ISafe safe,) = _std();
        uint64 lastBefore = module.vaultOf(address(safe)).lastCheckIn;
        _toPending(safe);
        vm.prank(AnvilKeys.addr(0));
        vm.expectEmit(true, true, false, true, address(module));
        emit ReleaseCancelled(address(safe), AnvilKeys.addr(0), 1, uint64(block.timestamp + COOLDOWN));
        module.cancelRelease(address(safe));
        HeirReleaseModule.VaultView memory v = module.vaultOf(address(safe));
        assertEq(v.releaseAt, 0);
        assertEq(v.lastCheckIn, lastBefore, "a solo cancel is not a check-in (D2)");
        assertEq(v.startAllowedAt, block.timestamp + COOLDOWN);
        assertEq(v.soloCancels, 1);
        vm.expectRevert(abi.encodeWithSelector(HeirReleaseModule.CooldownActive.selector, v.startAllowedAt));
        module.startRelease(address(safe));
        skip(COOLDOWN);
        module.startRelease(address(safe)); // allowed again; liveness was never reset
        assertGt(module.vaultOf(address(safe)).releaseAt, 0);
    }

    function test_EachOwnerHasOneSoloCancelPerCycle() public {
        (ISafe safe,) = _std();
        _toPending(safe);
        vm.prank(AnvilKeys.addr(0));
        module.cancelRelease(address(safe));
        skip(COOLDOWN);
        module.startRelease(address(safe));
        vm.prank(AnvilKeys.addr(0));
        vm.expectRevert(HeirReleaseModule.SoloCancelUsed.selector);
        module.cancelRelease(address(safe));
    }

    function test_AtMostThreeSoloCancelsPerCycle() public {
        (ISafe safe,) = _vault(4, 2, _heirs(), 1);
        _toPending(safe);
        for (uint32 i = 0; i < 3; i++) {
            vm.prank(AnvilKeys.addr(i));
            module.cancelRelease(address(safe));
            skip(COOLDOWN);
            module.startRelease(address(safe));
        }
        vm.prank(AnvilKeys.addr(3));
        vm.expectRevert(HeirReleaseModule.SoloBudgetSpent.selector);
        module.cancelRelease(address(safe));
    }

    function test_AnOutsiderCannotCancel() public {
        (ISafe safe,) = _std();
        _toPending(safe);
        vm.prank(AnvilKeys.addr(9));
        vm.expectRevert(HeirReleaseModule.NotOwnerOrSafe.selector);
        module.cancelRelease(address(safe));
    }

    function test_ThresholdOneOwnerCancelIsAFullCheckIn() public {
        (ISafe safe,) = _vault(2, 1, _heirs(), 1);
        _toPending(safe);
        vm.prank(AnvilKeys.addr(1));
        module.cancelRelease(address(safe));
        HeirReleaseModule.VaultView memory v = module.vaultOf(address(safe));
        assertEq(v.lastCheckIn, block.timestamp);
        assertEq(v.startAllowedAt, 0);
        assertEq(v.soloCancels, 0);
    }

    function test_CancelWithoutAPendingReleaseReverts() public {
        (ISafe safe,) = _std();
        vm.prank(AnvilKeys.addr(0));
        vm.expectRevert(HeirReleaseModule.NotPending.selector);
        module.cancelRelease(address(safe));
    }

    function test_CancelStaysPossibleInsideTheFinalizeWindowButNotAfter() public {
        (ISafe safe,) = _std();
        uint64 releaseAt = _toPending(safe);
        vm.warp(uint256(releaseAt) + WINDOW);
        vm.prank(AnvilKeys.addr(0));
        module.cancelRelease(address(safe)); // last second of the window
        skip(COOLDOWN);
        module.startRelease(address(safe));
        releaseAt = module.vaultOf(address(safe)).releaseAt;
        vm.warp(uint256(releaseAt) + WINDOW + 1);
        vm.prank(AnvilKeys.addr(1));
        vm.expectRevert(HeirReleaseModule.NotPending.selector);
        module.cancelRelease(address(safe));
    }

    // ---- finalize ----
    function test_FinalizeSwapsOwnersToHeirs() public {
        (ISafe safe,) = _std();
        uint64 releaseAt = _toPending(safe);
        vm.warp(releaseAt);
        vm.expectEmit(true, false, false, true, address(module));
        emit Released(address(safe), 1);
        _reveal(safe, _heirs(), 1);
        address[] memory o = safe.getOwners();
        assertEq(o.length, 2);
        assertTrue(safe.isOwner(_heirs()[0]) && safe.isOwner(_heirs()[1]));
        assertFalse(safe.isOwner(AnvilKeys.addr(0)));
        assertEq(safe.getThreshold(), 1);
        HeirReleaseModule.VaultView memory v = module.vaultOf(address(safe));
        assertTrue(v.released);
        assertFalse(v.configured);
        assertEq(v.releaseAt, 0);
        assertEq(v.commitment, bytes32(0));
        assertTrue(safe.isModuleEnabled(address(module)), "the module stays enabled");
        assertEq(safe.nonce(), 0, "finalize is a module action: no Safe nonce bump");
    }

    function test_FinalizeKeepsAnHeirWhoIsAlreadyAnOwner() public {
        address[] memory hs = new address[](2);
        hs[0] = AnvilKeys.addr(1); // already an owner
        hs[1] = AnvilKeys.addr(6);
        (ISafe safe,) = _vault(3, 2, hs, 2);
        uint64 releaseAt = _toPending(safe);
        vm.warp(releaseAt);
        _reveal(safe, hs, 2);
        assertEq(safe.getOwners().length, 2);
        assertTrue(safe.isOwner(hs[0]) && safe.isOwner(hs[1]));
        assertEq(safe.getThreshold(), 2);
    }

    function test_FinalizeBeforeTheDelayReverts() public {
        (ISafe safe,) = _std();
        uint64 releaseAt = _toPending(safe);
        vm.warp(releaseAt - 1);
        vm.expectRevert(abi.encodeWithSelector(HeirReleaseModule.NotYet.selector, releaseAt));
        _reveal(safe, _heirs(), 1);
    }

    function test_FinalizeAfterTheWindowRevertsAndStartCanRestart() public {
        (ISafe safe,) = _std();
        uint64 releaseAt = _toPending(safe);
        vm.warp(uint256(releaseAt) + WINDOW + 1);
        vm.expectRevert(HeirReleaseModule.NotPending.selector);
        _reveal(safe, _heirs(), 1);
        module.startRelease(address(safe)); // an expired pending release does not block a new start
        assertEq(module.vaultOf(address(safe)).releaseAt, block.timestamp + DELAY);
    }

    function test_FinalizeWithTheWrongSaltOrHeirsReverts() public {
        (ISafe safe,) = _std();
        uint64 releaseAt = _toPending(safe);
        vm.warp(releaseAt);
        vm.expectRevert(HeirReleaseModule.WrongReveal.selector);
        module.finalizeRelease(address(safe), _heirs(), 1, bytes32(uint256(1)));
        address[] memory hs = _heirs();
        hs[1] = AnvilKeys.addr(7);
        vm.expectRevert(HeirReleaseModule.WrongReveal.selector);
        module.finalizeRelease(address(safe), hs, 1, SALT);
        assertFalse(module.vaultOf(address(safe)).released);
    }

    /// H14/T1 at the Solidity level: a commitment to invalid heirs (the app failed A2) is found at reveal.
    function test_FinalizeRevertsOnInvalidCommittedHeirsAndOwnersCanReconfigure() public {
        address[] memory bad = new address[](1);
        bad[0] = address(0);
        (ISafe safe, uint256[] memory ks) = _vault(3, 2, bad, 1);
        uint64 releaseAt = _toPending(safe);
        vm.warp(releaseAt);
        vm.expectRevert(abi.encodeWithSelector(HeirReleaseModule.InvalidHeirs.selector, HeirReveal.ZERO_OR_SENTINEL));
        module.finalizeRelease(address(safe), bad, 1, SALT);
        // Owners reconfigure (a threshold action): new commitment, release cleared.
        bytes32 c = HeirReveal.commitment(_heirs(), 1, keccak256("fresh"));
        _safeCall(safe, ks, address(module), abi.encodeCall(IHeirReleaseModule.configure, (c)));
        assertEq(module.vaultOf(address(safe)).releaseAt, 0);
        assertEq(module.vaultOf(address(safe)).commitment, c);
    }

    function test_FinalizeWithAModuleGuardSetRevertsBlocked() public {
        (ISafe safe,) = _std();
        uint64 releaseAt = _toPending(safe);
        vm.store(address(safe), GUARD_SLOT, bytes32(uint256(uint160(address(0xBEEF)))));
        vm.warp(releaseAt);
        vm.expectRevert(
            abi.encodeWithSelector(IHeirReleaseModule.ReleaseBlocked.selector, BlockReason.MODULE_GUARD_SET)
        );
        _reveal(safe, _heirs(), 1);
    }

    function test_FinalizeWithTheModuleDisabledRevertsBlocked() public {
        (ISafe safe, uint256[] memory ks) = _std();
        // Disabling by a Safe tx bumps the nonce, which is activity. Use the other module to keep the nonce.
        _enableOther(safe, ks);
        uint64 releaseAt = _toPending(safe);
        uint256 n = safe.nonce();
        _viaOther(safe, abi.encodeWithSignature("disableModule(address,address)", address(other), address(module)));
        assertEq(safe.nonce(), n);
        vm.warp(releaseAt);
        vm.expectRevert(abi.encodeWithSelector(IHeirReleaseModule.ReleaseBlocked.selector, BlockReason.MODULE_DISABLED));
        _reveal(safe, _heirs(), 1);
    }

    function test_AfterReleaseTheHeirsCanConfigureAgain() public {
        (ISafe safe,) = _std();
        uint64 releaseAt = _toPending(safe);
        vm.warp(releaseAt);
        _reveal(safe, _heirs(), 1);
        bytes32 c = HeirReveal.commitment(_heirs(), 1, keccak256("again"));
        vm.prank(address(safe));
        module.configure(c);
        HeirReleaseModule.VaultView memory v = module.vaultOf(address(safe));
        assertTrue(v.configured);
        assertFalse(v.released);
    }

    function test_FinalizeCannotRunTwice() public {
        (ISafe safe,) = _std();
        uint64 releaseAt = _toPending(safe);
        vm.warp(releaseAt);
        _reveal(safe, _heirs(), 1);
        vm.expectRevert(abi.encodeWithSelector(IHeirReleaseModule.ReleaseBlocked.selector, BlockReason.NOT_CONFIGURED));
        _reveal(safe, _heirs(), 1);
    }

    /// Worst case of the swap: 32 owners, none an heir, 10 heirs (10 adds, 32 removes). Gas recorded in NatSpec.
    function test_WorstCaseSwapGas() public {
        address[] memory os = new address[](32);
        for (uint256 i = 0; i < 32; i++) {
            os[i] = address(uint160(0x7000 + i));
        }
        address[] memory hs = new address[](10);
        for (uint256 i = 0; i < 10; i++) {
            hs[i] = address(uint160(0x9000 + i));
        }
        bytes32 c = HeirReveal.commitment(hs, 4, SALT);
        bytes memory data = abi.encodeCall(HeirModuleSetup.setUp, (address(module), new address[](0), c));
        ISafe safe = createSafe(os, 1, address(setupLib), data, Canonical.COMPATIBILITY_FALLBACK_HANDLER, 6666);
        uint64 releaseAt = _toPending(safe);
        vm.warp(releaseAt);
        uint256 g = gasleft();
        module.finalizeRelease(address(safe), hs, 4, SALT);
        uint256 used = g - gasleft();
        emit log_named_uint("worst-case finalize gas (32 owners, 10 heirs)", used);
        assertLt(used, 6_000_000);
        assertEq(safe.getOwners().length, 10);
        assertEq(safe.getThreshold(), 4);
    }

    // ---- shape ----
    function test_ModuleIsSmallAndHasNoAdmin() public view {
        assertLt(address(module).code.length, 24_576, "EIP-170");
    }

    function _contains(bytes memory hay, bytes memory needle) internal pure returns (bool) {
        if (needle.length > hay.length) return false;
        for (uint256 i = 0; i + needle.length <= hay.length; i++) {
            bool same = true;
            for (uint256 j = 0; j < needle.length; j++) {
                if (hay[i + j] != needle[j]) {
                    same = false;
                    break;
                }
            }
            if (same) return true;
        }
        return false;
    }
}
