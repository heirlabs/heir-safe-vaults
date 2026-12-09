// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity 0.8.28;

import {SafeFixtures} from "../utils/SafeFixtures.sol";
import {SafeHelpers} from "../utils/SafeHelpers.sol";
import {Canonical} from "../utils/Canonical.sol";
import {AnvilKeys} from "../utils/AnvilKeys.sol";
import {WebAuthnHelper} from "../utils/WebAuthnHelper.sol";
import {
    ISafe,
    ISafeModuleSetup,
    IEntryPointV07,
    ISafe4337Module,
    ISafeWebAuthnSignerFactory,
    IERC1271,
    PackedUserOperation
} from "../utils/Interfaces.sol";

// One suite, run twice (build spec v2.1 section 4, fork tests): against the canonical bytecode deployed
// locally (LocalHarness.t.sol) and against read-only forks of 84532 and 46630 (ForkHarness.t.sol).
// Each concrete contract only decides where the canonical contracts come from, in setUp.
abstract contract HarnessSuite is SafeFixtures, SafeHelpers {
    bytes4 internal constant ERC1271_MAGIC = 0x1626ba7e;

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

    // ---- attestation in-test: what runs here is byte-for-byte the canonical code ----
    function test_CanonicalSafeSetMatchesSafeDeployments() public view {
        Fixture[] memory fs = safeFixtures();
        assertEq(fs.length, 12, "safe-1.5.0 fixture count");
        for (uint256 i = 0; i < fs.length; i++) {
            assertEq(fs[i].addr.codehash, fs[i].codeHash, fs[i].name);
        }
    }

    function test_OnchainFixturesMatch() public {
        Fixture[] memory fs = onchainFixtures();
        assertEq(fs.length, 9, "onchain fixture count");
        for (uint256 i = 0; i < fs.length; i++) {
            if (!fs[i].committed) needsUncommitted(fs[i].addr, fs[i].name);
            assertEq(fs[i].addr.codehash, fs[i].codeHash, fs[i].name);
        }
    }

    function test_SafeVersionIs150() public view {
        assertEq(ISafe(payable(Canonical.SAFE)).VERSION(), "1.5.0");
        assertEq(ISafe(payable(Canonical.SAFE_L2)).VERSION(), "1.5.0");
    }

    /// The singleton constructor sets threshold 1 so nobody can set it up (GS200); proves constructors ran.
    function test_SingletonIsLocked() public {
        assertEq(ISafe(payable(Canonical.SAFE_L2)).getThreshold(), 1);
        (address[] memory os,) = _owners(1);
        vm.expectRevert(bytes("GS200"));
        ISafe(payable(Canonical.SAFE_L2)).setup(os, 1, address(0), "", address(0), address(0), 0, payable(address(0)));
    }

    // ---- creation sequence (1): EOA m-of-n through the proxy factory on SafeL2 ----
    function test_CreateSafe2of3() public {
        (address[] memory os,) = _owners(3);
        ISafe safe = createSafe(os, 2, 1);
        assertEq(safe.getThreshold(), 2);
        assertEq(safe.getOwners().length, 3);
        assertEq(safe.nonce(), 0);
        for (uint256 i = 0; i < 3; i++) {
            assertTrue(safe.isOwner(os[i]));
        }
        assertEq(safe.VERSION(), "1.5.0");
    }

    function test_ExecTransactionWithThresholdSignatures() public {
        (address[] memory os, uint256[] memory ks) = _owners(3);
        ISafe safe = createSafe(os, 2, 2);
        assertTrue(execSafeTx(safe, address(safe), 0, abi.encodeCall(ISafe.changeThreshold, (3)), CALL, _first(ks, 2)));
        assertEq(safe.getThreshold(), 3);
        assertEq(safe.nonce(), 1);
    }

    function test_ExecTransactionRevertsBelowThreshold() public {
        (address[] memory os, uint256[] memory ks) = _owners(3);
        ISafe safe = createSafe(os, 2, 3);
        bytes memory data = abi.encodeCall(ISafe.changeThreshold, (1));
        bytes memory sigs = signSafeTx(safe, address(safe), 0, data, CALL, _first(ks, 1));
        vm.expectRevert(bytes("GS020"));
        submitSafeTx(safe, address(safe), 0, data, CALL, sigs);
    }

    function test_ExecTransactionRevertsForNonOwnerSigner() public {
        (address[] memory os,) = _owners(3);
        ISafe safe = createSafe(os, 2, 4);
        uint256[] memory ks = new uint256[](2);
        ks[0] = AnvilKeys.key(0);
        ks[1] = AnvilKeys.key(7); // anvil account 7 is not an owner
        bytes memory data = abi.encodeCall(ISafe.changeThreshold, (1));
        bytes memory sigs = signSafeTx(safe, address(safe), 0, data, CALL, ks);
        vm.expectRevert(bytes("GS026"));
        submitSafeTx(safe, address(safe), 0, data, CALL, sigs);
    }

    /// The batch shape the app will send (enable module + configure in one MultiSendCallOnly).
    function test_MultiSendCallOnlyBatch() public {
        (address[] memory os, uint256[] memory ks) = _owners(3);
        ISafe safe = createSafe(os, 2, 5);
        address newOwner = AnvilKeys.addr(3);
        bytes memory a = abi.encodeCall(ISafe.addOwnerWithThreshold, (newOwner, 2));
        bytes memory b = abi.encodeCall(ISafe.changeThreshold, (3));
        bytes memory txs = abi.encodePacked(
            abi.encodePacked(uint8(0), address(safe), uint256(0), a.length, a),
            abi.encodePacked(uint8(0), address(safe), uint256(0), b.length, b)
        );
        bytes memory batch = abi.encodeWithSignature("multiSend(bytes)", txs);
        assertTrue(execSafeTx(safe, Canonical.MULTI_SEND_CALL_ONLY, 0, batch, DELEGATECALL, _first(ks, 2)));
        assertTrue(safe.isOwner(newOwner));
        assertEq(safe.getOwners().length, 4);
        assertEq(safe.getThreshold(), 3);
        assertEq(safe.nonce(), 1);
    }

    // ---- creation sequence (2) building block: 1-of-1 EOA with Safe4337Module, one user operation ----
    function test_Safe4337UserOperation() public {
        needsUncommitted(Canonical.ENTRY_POINT_V07, "EntryPointV07");
        (address[] memory os, uint256[] memory ks) = _owners(1);
        address[] memory mods = new address[](1);
        mods[0] = Canonical.SAFE_4337_MODULE;
        ISafe safe = createSafe(
            os,
            1,
            Canonical.SAFE_MODULE_SETUP,
            abi.encodeCall(ISafeModuleSetup.enableModules, (mods)),
            Canonical.SAFE_4337_MODULE,
            6
        );
        assertTrue(safe.isModuleEnabled(Canonical.SAFE_4337_MODULE));
        assertEq(ISafe4337Module(Canonical.SAFE_4337_MODULE).SUPPORTED_ENTRYPOINT(), Canonical.ENTRY_POINT_V07);
        vm.deal(address(safe), 1 ether);

        // Not makeAddr("recipient"): well-known label addresses have code on public testnets (found on 84532).
        address recipient = address(uint160(uint256(keccak256("heir-safe-vaults/pr-2/4337-recipient"))));
        require(recipient.code.length == 0, "recipient must be a plain address on this chain");
        uint256 before = recipient.balance;
        PackedUserOperation memory op = PackedUserOperation({
            sender: address(safe),
            nonce: IEntryPointV07(Canonical.ENTRY_POINT_V07).getNonce(address(safe), 0),
            initCode: "",
            callData: abi.encodeCall(ISafe4337Module.executeUserOp, (recipient, 0.1 ether, "", 0)),
            accountGasLimits: bytes32((uint256(500_000) << 128) | 500_000),
            preVerificationGas: 60_000,
            gasFees: bytes32((uint256(1 gwei) << 128) | (block.basefee + 2 gwei)),
            paymasterAndData: "",
            signature: abi.encodePacked(uint48(0), uint48(0)) // validAfter, validUntil
        });
        bytes32 opHash = ISafe4337Module(Canonical.SAFE_4337_MODULE).getOperationHash(op);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(ks[0], opHash);
        op.signature = abi.encodePacked(uint48(0), uint48(0), r, s, v);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = op;
        address bundler = AnvilKeys.addr(9);
        vm.prank(bundler, bundler);
        IEntryPointV07(Canonical.ENTRY_POINT_V07).handleOps(ops, payable(bundler));

        assertEq(recipient.balance - before, 0.1 ether);
        assertEq(IEntryPointV07(Canonical.ENTRY_POINT_V07).getNonce(address(safe), 0), op.nonce + 1);
        assertEq(safe.nonce(), 0, "4337 path does not touch the Safe nonce (B3)");
    }

    // ---- creation sequence (3) building block: passkey signer 0.2.1 ----
    function _verifiers() internal pure returns (uint176) {
        return (uint176(uint160(Canonical.P256_PRECOMPILE)) << 160) | uint176(uint160(Canonical.DAIMO_P256_VERIFIER));
    }

    function test_PasskeySignerAddressIsDeterministic() public {
        (uint256 x, uint256 y) = vm.publicKeyP256(AnvilKeys.key(0));
        ISafeWebAuthnSignerFactory f = ISafeWebAuthnSignerFactory(Canonical.WEBAUTHN_SIGNER_FACTORY);
        address predicted = f.getSigner(x, y, _verifiers());
        assertEq(f.createSigner(x, y, _verifiers()), predicted);
        assertGt(predicted.code.length, 0);
        assertEq(f.SINGLETON(), Canonical.WEBAUTHN_SIGNER_SINGLETON);
    }

    function test_PasskeySignerAcceptsWebAuthnAssertion() public {
        uint256 k = AnvilKeys.key(0);
        (uint256 x, uint256 y) = vm.publicKeyP256(k);
        address signer = ISafeWebAuthnSignerFactory(Canonical.WEBAUTHN_SIGNER_FACTORY).createSigner(x, y, _verifiers());
        bytes32 message = keccak256("heir-safe-vaults PR-2 harness");
        assertEq(IERC1271(signer).isValidSignature(message, WebAuthnHelper.sign(k, message)), ERC1271_MAGIC);
        // Same assertion for a different message is rejected.
        assertTrue(
            IERC1271(signer).isValidSignature(keccak256("other"), WebAuthnHelper.sign(k, message)) != ERC1271_MAGIC
        );
        // Another P-256 key is rejected.
        assertTrue(
            IERC1271(signer).isValidSignature(message, WebAuthnHelper.sign(AnvilKeys.key(1), message)) != ERC1271_MAGIC
        );
    }
}
