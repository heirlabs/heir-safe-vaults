// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {Canonical} from "./Canonical.sol";
import {ISafe, ISafeProxyFactory} from "./Interfaces.sol";

abstract contract SafeHelpers is Test {
    uint8 internal constant CALL = 0;
    uint8 internal constant DELEGATECALL = 1;

    function createSafe(
        address[] memory owners,
        uint256 threshold,
        address to,
        bytes memory data,
        address fallback_,
        uint256 salt
    ) internal returns (ISafe) {
        bytes memory init = abi.encodeCall(
            ISafe.setup, (owners, threshold, to, data, fallback_, address(0), 0, payable(address(0)))
        );
        return ISafe(
            payable(ISafeProxyFactory(Canonical.SAFE_PROXY_FACTORY).createProxyWithNonce(Canonical.SAFE_L2, init, salt))
        );
    }

    function createSafe(address[] memory owners, uint256 threshold, uint256 salt) internal returns (ISafe) {
        return createSafe(owners, threshold, address(0), "", Canonical.COMPATIBILITY_FALLBACK_HANDLER, salt);
    }

    /// ECDSA signatures (v in {27, 28}) over the Safe tx hash, sorted by signer address as Safe requires.
    function signSafeTx(ISafe safe, address to, uint256 value, bytes memory data, uint8 op, uint256[] memory keys)
        internal
        view
        returns (bytes memory sigs)
    {
        bytes32 h = safeTxHash(safe, to, value, data, op);
        uint256[] memory ks = _sortByAddress(keys);
        for (uint256 i = 0; i < ks.length; i++) {
            (uint8 v, bytes32 r, bytes32 s) = vm.sign(ks[i], h);
            sigs = abi.encodePacked(sigs, r, s, v);
        }
    }

    /// Safe tx hash at the current nonce, with no gas refund (safeTxGas = baseGas = gasPrice = 0).
    function safeTxHash(ISafe safe, address to, uint256 value, bytes memory data, uint8 op)
        internal
        view
        returns (bytes32)
    {
        uint256 n = safe.nonce();
        return safe.getTransactionHash(to, value, data, op, 0, 0, 0, address(0), address(0), n);
    }

    /// Submit a Safe tx with no gas refund.
    function submitSafeTx(ISafe safe, address to, uint256 value, bytes memory data, uint8 op, bytes memory sigs)
        internal
        returns (bool)
    {
        return safe.execTransaction(to, value, data, op, 0, 0, 0, address(0), payable(address(0)), sigs);
    }

    function execSafeTx(ISafe safe, address to, uint256 value, bytes memory data, uint8 op, uint256[] memory keys)
        internal
        returns (bool)
    {
        return submitSafeTx(safe, to, value, data, op, signSafeTx(safe, to, value, data, op, keys));
    }

    function _sortByAddress(uint256[] memory keys) private pure returns (uint256[] memory ks) {
        ks = new uint256[](keys.length);
        for (uint256 i = 0; i < keys.length; i++) {
            ks[i] = keys[i];
        }
        for (uint256 i = 1; i < ks.length; i++) {
            for (uint256 j = i; j > 0 && vm.addr(ks[j - 1]) > vm.addr(ks[j]); j--) {
                (ks[j - 1], ks[j]) = (ks[j], ks[j - 1]);
            }
        }
    }
}
