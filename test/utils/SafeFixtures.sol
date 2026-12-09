// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {Canonical} from "./Canonical.sol";

// Puts the pinned canonical contracts on a local chain at their real addresses.
//  - Safe 1.5.0 set: the published creation bytecode (test/fixtures/safe-1.5.0) is deployed through the
//    Safe Singleton Factory with salt 0, exactly as on mainnet, so constructors run and immutables are set.
//    Each resulting address and codehash must equal safe-deployments.
//  - Contracts whose published builds do not reproduce the canonical address (4337 0.3.0, passkey 0.2.1,
//    EntryPoint v0.7) and the factory itself: runtime code read from chain (test/fixtures/onchain), etched.
abstract contract SafeFixtures is Test {
    string internal constant SAFE_MANIFEST = "test/fixtures/safe-1.5.0/manifest.json";
    string internal constant ONCHAIN_MANIFEST = "test/fixtures/onchain/manifest.json";

    struct Fixture {
        string name;
        address addr;
        bytes32 codeHash;
        string file;
        bool committed; // false: GPL-3.0 bytecode kept out of git, fetched by fetch-onchain.sh --fetch-uncommitted
    }

    function _fixtures(string memory manifestPath, string memory fileKey) internal view returns (Fixture[] memory fs) {
        string memory dir = _dirname(manifestPath);
        string memory json = vm.readFile(manifestPath);
        uint256 n = 0;
        while (vm.keyExistsJson(json, string.concat(".contracts[", vm.toString(n), "]"))) n++;
        fs = new Fixture[](n);
        for (uint256 i = 0; i < n; i++) {
            string memory p = string.concat(".contracts[", vm.toString(i), "]");
            fs[i] = Fixture({
                name: vm.parseJsonString(json, string.concat(p, ".name")),
                addr: vm.parseJsonAddress(json, string.concat(p, ".address")),
                codeHash: vm.parseJsonBytes32(json, string.concat(p, ".codeHash")),
                file: string.concat(dir, "/", vm.parseJsonString(json, string.concat(p, ".", fileKey))),
                committed: !vm.keyExistsJson(json, string.concat(p, ".committed"))
                    || vm.parseJsonBool(json, string.concat(p, ".committed"))
            });
        }
    }

    function safeFixtures() internal view returns (Fixture[] memory) {
        return _fixtures(SAFE_MANIFEST, "initcode");
    }

    function onchainFixtures() internal view returns (Fixture[] memory) {
        return _fixtures(ONCHAIN_MANIFEST, "runtime");
    }

    function _readHex(string memory path) internal view returns (bytes memory) {
        return vm.parseBytes(vm.trim(vm.readFile(path)));
    }

    /// Etch the on-chain runtime fixtures, then CREATE2 the Safe 1.5.0 set through the Singleton Factory.
    function deployCanonicalLocally() internal {
        Fixture[] memory onchain = onchainFixtures();
        for (uint256 i = 0; i < onchain.length; i++) {
            if (!onchain[i].committed && !vm.exists(onchain[i].file)) continue; // see needsUncommitted
            bytes memory code = _readHex(onchain[i].file);
            require(keccak256(code) == onchain[i].codeHash, string.concat("fixture hash: ", onchain[i].name));
            vm.etch(onchain[i].addr, code);
        }
        require(Canonical.SINGLETON_FACTORY.code.length > 0, "singleton factory fixture missing");

        Fixture[] memory safe = safeFixtures();
        for (uint256 i = 0; i < safe.length; i++) {
            bytes memory initcode = _readHex(safe[i].file);
            (bool ok, bytes memory ret) = Canonical.SINGLETON_FACTORY.call(abi.encodePacked(bytes32(0), initcode));
            require(ok && ret.length == 20, string.concat("singleton factory deploy failed: ", safe[i].name));
            address deployed = address(bytes20(ret));
            require(deployed == safe[i].addr, string.concat("not the canonical address: ", safe[i].name));
        }
    }

    /// Skip (not fail) a local test that needs a GPL-3.0 fixture that was not fetched. CI and the Studio
    /// fetch them first (make fixtures-fetch), so there the test always runs.
    function needsUncommitted(address a, string memory name) internal {
        if (a.code.length == 0) vm.skip(true, string.concat(name, " not fetched: run make fixtures-fetch"));
    }

    function _dirname(string memory path) private pure returns (string memory) {
        bytes memory b = bytes(path);
        uint256 cut = b.length;
        while (cut > 0 && b[cut - 1] != "/") cut--;
        require(cut > 1, "no dir");
        bytes memory out = new bytes(cut - 1);
        for (uint256 i = 0; i < cut - 1; i++) {
            out[i] = b[i];
        }
        return string(out);
    }
}
