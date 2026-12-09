// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {HeirReveal} from "../src/HeirReveal.sol";
import {AnvilKeys} from "./utils/AnvilKeys.sol";

contract HeirRevealHarness {
    function validate(address safe, address module, address[] memory heirs, uint256 t) external pure returns (uint8) {
        return HeirReveal.validate(safe, module, heirs, t);
    }
}

contract HeirRevealTest is Test {
    HeirRevealHarness h = new HeirRevealHarness();
    address safe = address(0x5afe);
    address module = address(0xdeadbeef);

    function _heirs(uint256 n) internal pure returns (address[] memory hs) {
        hs = new address[](n);
        for (uint256 i = 0; i < n; i++) {
            hs[i] = AnvilKeys.addr(uint32(i % 10));
        }
    }

    function test_CommitmentIsKeccakOfAbiEncode() public pure {
        address[] memory hs = new address[](2);
        hs[0] = address(0xA1);
        hs[1] = address(0xA2);
        assertEq(
            HeirReveal.commitment(hs, 1, bytes32(uint256(7))),
            keccak256(abi.encode(hs, uint256(1), bytes32(uint256(7))))
        );
    }

    function test_SaltChangesCommitment() public pure {
        address[] memory hs = new address[](1);
        hs[0] = address(0xA1);
        assertTrue(
            HeirReveal.commitment(hs, 1, bytes32(uint256(1))) != HeirReveal.commitment(hs, 1, bytes32(uint256(2)))
        );
    }

    function test_ValidHeirs() public view {
        assertEq(h.validate(safe, module, _heirs(1), 1), HeirReveal.OK);
        assertEq(h.validate(safe, module, _heirs(10), 10), HeirReveal.OK);
        assertEq(h.validate(safe, module, _heirs(3), 2), HeirReveal.OK);
    }

    function test_NoHeirs() public view {
        assertEq(h.validate(safe, module, new address[](0), 1), HeirReveal.NO_HEIRS);
    }

    function test_TooManyHeirs() public view {
        address[] memory hs = new address[](11);
        for (uint256 i = 0; i < 11; i++) {
            hs[i] = address(uint160(0x1000 + i));
        }
        assertEq(h.validate(safe, module, hs, 1), HeirReveal.TOO_MANY_HEIRS);
    }

    function test_ZeroAndSentinel() public view {
        address[] memory hs = _heirs(2);
        hs[1] = address(0);
        assertEq(h.validate(safe, module, hs, 1), HeirReveal.ZERO_OR_SENTINEL);
        hs[1] = address(1);
        assertEq(h.validate(safe, module, hs, 1), HeirReveal.ZERO_OR_SENTINEL);
    }

    function test_SafeAndModuleAreNotHeirs() public view {
        address[] memory hs = _heirs(2);
        hs[0] = safe;
        assertEq(h.validate(safe, module, hs, 1), HeirReveal.IS_SAFE);
        hs[0] = module;
        assertEq(h.validate(safe, module, hs, 1), HeirReveal.IS_MODULE);
    }

    function test_Duplicate() public view {
        address[] memory hs = _heirs(3);
        hs[2] = hs[0];
        assertEq(h.validate(safe, module, hs, 1), HeirReveal.DUPLICATE);
    }

    function test_ThresholdBounds() public view {
        assertEq(h.validate(safe, module, _heirs(2), 0), HeirReveal.BAD_THRESHOLD);
        assertEq(h.validate(safe, module, _heirs(2), 3), HeirReveal.BAD_THRESHOLD);
        assertEq(h.validate(safe, module, _heirs(2), 2), HeirReveal.OK);
    }

    /// An heir may already be an owner of the vault: that is not a validity error here (the swap handles it).
    function test_HeirMayBeCurrentOwner() public view {
        address[] memory hs = new address[](1);
        hs[0] = AnvilKeys.addr(0);
        assertEq(h.validate(safe, module, hs, 1), HeirReveal.OK);
    }

    /// OK means exactly the Quint `validHeirs`: size 1..10, unique, none of {0, 1, safe, module}, 1 <= t <= n.
    function testFuzz_OkIffSpecRules(address[] memory hs, uint256 t) public view {
        bool ok = hs.length >= 1 && hs.length <= 10 && t >= 1 && t <= hs.length;
        for (uint256 i = 0; ok && i < hs.length; i++) {
            if (hs[i] == address(0) || hs[i] == address(1) || hs[i] == safe || hs[i] == module) ok = false;
            for (uint256 j = 0; ok && j < i; j++) {
                if (hs[j] == hs[i]) ok = false;
            }
        }
        assertEq(h.validate(safe, module, hs, t) == HeirReveal.OK, ok);
    }
}
