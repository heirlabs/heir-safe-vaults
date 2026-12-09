// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity 0.8.28;

import {SafeFixtures} from "./utils/SafeFixtures.sol";
import {Canonical} from "./utils/Canonical.sol";

/// The Solidity constants and the JSON manifests cannot drift apart.
contract ManifestsTest is SafeFixtures {
    function _addr(Fixture[] memory fs, string memory name) internal pure returns (address) {
        for (uint256 i = 0; i < fs.length; i++) {
            if (keccak256(bytes(fs[i].name)) == keccak256(bytes(name))) return fs[i].addr;
        }
        revert(string.concat("not in manifest: ", name));
    }

    function test_SafeConstantsMatchManifest() public view {
        Fixture[] memory fs = safeFixtures();
        assertEq(_addr(fs, "Safe"), Canonical.SAFE);
        assertEq(_addr(fs, "SafeL2"), Canonical.SAFE_L2);
        assertEq(_addr(fs, "SafeProxyFactory"), Canonical.SAFE_PROXY_FACTORY);
        assertEq(_addr(fs, "CompatibilityFallbackHandler"), Canonical.COMPATIBILITY_FALLBACK_HANDLER);
        assertEq(_addr(fs, "ExtensibleFallbackHandler"), Canonical.EXTENSIBLE_FALLBACK_HANDLER);
        assertEq(_addr(fs, "MultiSendCallOnly"), Canonical.MULTI_SEND_CALL_ONLY);
    }

    function test_OnchainConstantsMatchManifest() public view {
        Fixture[] memory fs = onchainFixtures();
        assertEq(_addr(fs, "SafeSingletonFactory"), Canonical.SINGLETON_FACTORY);
        assertEq(_addr(fs, "EntryPointV07"), Canonical.ENTRY_POINT_V07);
        assertEq(_addr(fs, "Safe4337Module"), Canonical.SAFE_4337_MODULE);
        assertEq(_addr(fs, "SafeModuleSetup"), Canonical.SAFE_MODULE_SETUP);
        assertEq(_addr(fs, "SafeWebAuthnSignerFactory"), Canonical.WEBAUTHN_SIGNER_FACTORY);
        assertEq(_addr(fs, "SafeWebAuthnSignerSingleton"), Canonical.WEBAUTHN_SIGNER_SINGLETON);
        assertEq(_addr(fs, "SafeWebAuthnSharedSigner"), Canonical.WEBAUTHN_SHARED_SIGNER);
        assertEq(_addr(fs, "DaimoP256Verifier"), Canonical.DAIMO_P256_VERIFIER);
    }

    /// N6: the initcode we deploy is the published build; its CREATE2 address through the Singleton Factory
    /// with salt 0 is the canonical address (no chain needed to check this).
    function test_SafeInitcodeYieldsCanonicalCreate2Address() public view {
        Fixture[] memory fs = safeFixtures();
        for (uint256 i = 0; i < fs.length; i++) {
            bytes32 initHash = keccak256(_readHex(fs[i].file));
            assertEq(
                vm.computeCreate2Address(bytes32(0), initHash, Canonical.SINGLETON_FACTORY), fs[i].addr, fs[i].name
            );
        }
    }
}
