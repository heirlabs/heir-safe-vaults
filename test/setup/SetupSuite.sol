// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity 0.8.28;

import {Vm} from "forge-std/Vm.sol";
import {SafeFixtures} from "../utils/SafeFixtures.sol";
import {SafeHelpers} from "../utils/SafeHelpers.sol";
import {Canonical} from "../utils/Canonical.sol";
import {AnvilKeys} from "../utils/AnvilKeys.sol";
import {WebAuthnHelper} from "../utils/WebAuthnHelper.sol";
import {
    ISafe,
    ISafe4337Module,
    IEntryPointV07,
    ISafeWebAuthnSignerFactory,
    PackedUserOperation
} from "../utils/Interfaces.sol";
import {HeirModuleSetup} from "../../src/HeirModuleSetup.sol";
import {HeirReveal} from "../../src/HeirReveal.sol";
import {MockHeirModule} from "../mocks/MockHeirModule.sol";
import {DelegateCaller} from "../mocks/DelegateCaller.sol";

/// Creation flows of build spec section 2 (B5): create, enable and configure in ONE transaction, for the three
/// supported sequences. One suite, run in local mode (fixtures deployed locally) and on read-only forks of 84532
/// and 46630 (see SetupHarness.t.sol). Addresses are anvil test accounts, never real ones.
abstract contract SetupSuite is SafeFixtures, SafeHelpers {
    HeirModuleSetup internal setupLib;
    MockHeirModule internal heirModule;

    address[] internal heirs;
    bytes32 internal constant SALT = keccak256("heir-safe-vaults/pr-3a/test-salt");

    function _prepare() internal {
        setupLib = new HeirModuleSetup();
        heirModule = new MockHeirModule();
        heirs = new address[](2);
        heirs[0] = AnvilKeys.addr(5);
        heirs[1] = AnvilKeys.addr(6);
    }

    function _commitment() internal view returns (bytes32) {
        return HeirReveal.commitment(heirs, 1, SALT);
    }

    function _setupData(address[] memory others, bytes32 commitment) internal view returns (bytes memory) {
        return abi.encodeCall(HeirModuleSetup.setUp, (address(heirModule), others, commitment));
    }

    function _owners(uint32 n) internal pure returns (address[] memory os, uint256[] memory ks) {
        os = new address[](n);
        ks = new uint256[](n);
        for (uint32 i = 0; i < n; i++) {
            ks[i] = AnvilKeys.key(i);
            os[i] = AnvilKeys.addr(i);
        }
    }

    function _assertConfigured(ISafe safe) internal view {
        assertTrue(safe.isModuleEnabled(address(heirModule)), "heir module enabled");
        assertEq(heirModule.commitmentOf(address(safe)), _commitment(), "commitment stored for the Safe");
        assertEq(heirModule.configureCalls(address(safe)), 1, "configure called once");
    }

    // ---- sequence 1: EOA m-of-n ----
    function test_Sequence1_EoaTwoOfThree() public {
        (address[] memory os,) = _owners(3);
        ISafe safe = createSafe(
            os,
            2,
            address(setupLib),
            _setupData(new address[](0), _commitment()),
            Canonical.COMPATIBILITY_FALLBACK_HANDLER,
            11
        );
        _assertConfigured(safe);
        assertEq(safe.getThreshold(), 2);
        assertEq(safe.getOwners().length, 3);
        assertEq(safe.nonce(), 0);
    }

    // ---- sequence 2: 1-of-1 EOA ----
    function test_Sequence2_EoaOneOfOne() public {
        (address[] memory os,) = _owners(1);
        ISafe safe = createSafe(
            os,
            1,
            address(setupLib),
            _setupData(new address[](0), _commitment()),
            Canonical.COMPATIBILITY_FALLBACK_HANDLER,
            12
        );
        _assertConfigured(safe);
        assertEq(safe.getOwners().length, 1);
    }

    // ---- sequence 3: 1-of-1 passkey signer 0.2.1 with Safe4337Module 0.3.0 ----
    function _verifiers() internal pure returns (uint176) {
        return (uint176(uint160(Canonical.P256_PRECOMPILE)) << 160) | uint176(uint160(Canonical.DAIMO_P256_VERIFIER));
    }

    function _createPasskeySafe(uint256 passkey, uint256 salt) internal returns (ISafe safe, address signer) {
        needsUncommitted(Canonical.SAFE_4337_MODULE, "Safe4337Module");
        (uint256 x, uint256 y) = vm.publicKeyP256(passkey);
        signer = ISafeWebAuthnSignerFactory(Canonical.WEBAUTHN_SIGNER_FACTORY).createSigner(x, y, _verifiers());
        address[] memory os = new address[](1);
        os[0] = signer;
        address[] memory others = new address[](1);
        others[0] = Canonical.SAFE_4337_MODULE;
        safe = createSafe(os, 1, address(setupLib), _setupData(others, _commitment()), Canonical.SAFE_4337_MODULE, salt);
    }

    function test_Sequence3_PasskeyWith4337() public {
        (ISafe safe, address signer) = _createPasskeySafe(AnvilKeys.key(0), 13);
        _assertConfigured(safe);
        assertTrue(safe.isModuleEnabled(Canonical.SAFE_4337_MODULE), "4337 module enabled in the same tx");
        assertTrue(safe.isOwner(signer));
        assertEq(safe.getThreshold(), 1);
    }

    /// The passkey Safe built by the setup library really works: a user operation signed by the passkey executes.
    function test_Sequence3_PasskeySafeExecutesUserOperation() public {
        needsUncommitted(Canonical.ENTRY_POINT_V07, "EntryPointV07");
        uint256 passkey = AnvilKeys.key(0);
        (ISafe safe, address signer) = _createPasskeySafe(passkey, 14);
        vm.deal(address(safe), 1 ether);
        address recipient = address(uint160(uint256(keccak256("heir-safe-vaults/pr-3a/4337-recipient"))));
        require(recipient.code.length == 0, "recipient must be a plain address on this chain");

        PackedUserOperation memory op = PackedUserOperation({
            sender: address(safe),
            nonce: IEntryPointV07(Canonical.ENTRY_POINT_V07).getNonce(address(safe), 0),
            initCode: "",
            callData: abi.encodeCall(ISafe4337Module.executeUserOp, (recipient, 0.1 ether, "", 0)),
            accountGasLimits: bytes32((uint256(1_500_000) << 128) | 1_500_000),
            preVerificationGas: 100_000,
            gasFees: bytes32((uint256(1 gwei) << 128) | (block.basefee + 2 gwei)),
            paymasterAndData: "",
            signature: abi.encodePacked(uint48(0), uint48(0)) // validAfter, validUntil
        });
        bytes32 opHash = ISafe4337Module(Canonical.SAFE_4337_MODULE).getOperationHash(op);
        bytes memory webauthn = WebAuthnHelper.sign(passkey, opHash);
        // Safe contract signature (v = 0): r = owner, s = offset of the dynamic part (65), then length + bytes.
        bytes memory contractSig = abi.encodePacked(
            bytes32(uint256(uint160(signer))), bytes32(uint256(65)), uint8(0), uint256(webauthn.length), webauthn
        );
        op.signature = abi.encodePacked(uint48(0), uint48(0), contractSig);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = op;
        address bundler = AnvilKeys.addr(9);
        vm.prank(bundler, bundler);
        IEntryPointV07(Canonical.ENTRY_POINT_V07).handleOps(ops, payable(bundler));
        assertEq(recipient.balance, 0.1 ether);
    }

    // ---- the setup library itself ----
    function test_RefusesDirectCall() public {
        vm.expectRevert(HeirModuleSetup.OnlyDelegateCall.selector);
        setupLib.setUp(address(heirModule), new address[](0), _commitment());
    }

    function test_RefusesZeroCommitment() public {
        (address[] memory os,) = _owners(1);
        bytes memory data = _setupData(new address[](0), bytes32(0));
        vm.expectRevert();
        createSafe(os, 1, address(setupLib), data, Canonical.COMPATIBILITY_FALLBACK_HANDLER, 21);
    }

    /// Review N5: the library's own custom errors, read through a plain delegatecall (no Safe, so no GS000).
    function test_ZeroCommitmentRevertsWithItsSelectorThroughDelegatecall() public {
        DelegateCaller caller = new DelegateCaller();
        bytes memory data = _setupData(new address[](0), bytes32(0));
        (bool ok, bytes memory ret) = caller.run(address(setupLib), data);
        assertFalse(ok);
        assertEq(ret, abi.encodeWithSelector(HeirModuleSetup.ZeroCommitment.selector));
        assertEq(heirModule.configureCalls(address(caller)), 0);
    }

    /// A delegatecall from a plain contract passes the direct-call guard (it is a delegatecall), so the library
    /// reaches `enableModule` on a contract that has none and reverts there, not with OnlyDelegateCall.
    function test_DelegatecallFromNonSafeFailsAtEnableModule() public {
        DelegateCaller caller = new DelegateCaller();
        (bool ok, bytes memory ret) = caller.run(address(setupLib), _setupData(new address[](0), _commitment()));
        assertFalse(ok);
        assertTrue(ret.length < 4 || bytes4(ret) != HeirModuleSetup.OnlyDelegateCall.selector, "guard rejected it");
    }

    function test_RefusesModuleThatIsNotAContract() public {
        (address[] memory os,) = _owners(1);
        bytes memory data = abi.encodeCall(HeirModuleSetup.setUp, (AnvilKeys.addr(8), new address[](0), _commitment()));
        vm.expectRevert();
        createSafe(os, 1, address(setupLib), data, Canonical.COMPATIBILITY_FALLBACK_HANDLER, 22);
    }

    function test_RefusesDuplicateModule() public {
        (address[] memory os,) = _owners(1);
        address[] memory others = new address[](1);
        others[0] = address(heirModule); // already enabled by setUp itself: Safe reverts GS102
        bytes memory data = _setupData(others, _commitment());
        vm.expectRevert();
        createSafe(os, 1, address(setupLib), data, Canonical.COMPATIBILITY_FALLBACK_HANDLER, 23);
    }

    /// Lex ruling: heirs appear in no event and in no calldata before finalize. Creation is the first moment
    /// they could leak, so check logs and calldata of the whole creation transaction.
    function test_CreationLeaksNoHeirs() public {
        (address[] memory os,) = _owners(3);
        bytes memory data = _setupData(new address[](0), _commitment());
        vm.recordLogs();
        createSafe(os, 2, address(setupLib), data, Canonical.COMPATIBILITY_FALLBACK_HANDLER, 31);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 h = 0; h < heirs.length; h++) {
            bytes memory needle = abi.encodePacked(heirs[h]);
            assertFalse(_contains(data, needle), "heir in setup calldata");
            for (uint256 i = 0; i < logs.length; i++) {
                assertFalse(_contains(logs[i].data, needle), "heir in log data");
                for (uint256 t = 0; t < logs[i].topics.length; t++) {
                    assertFalse(_contains(abi.encodePacked(logs[i].topics[t]), needle), "heir in log topic");
                }
            }
        }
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
