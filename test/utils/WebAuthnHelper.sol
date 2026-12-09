// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity 0.8.28;

import {Vm} from "forge-std/Vm.sol";

// Builds a WebAuthn assertion the way a browser authenticator does, signed with vm.signP256, in the
// encoding SafeWebAuthnSignerProxy 0.2.1 expects: abi.encode(authenticatorData, clientDataFields, r, s).
library WebAuthnHelper {
    Vm private constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));
    uint256 internal constant P256_N = 0xFFFFFFFF00000000FFFFFFFFFFFFFFFFBCE6FAADA7179E84F3B9CAC2FC632551;
    // rpIdHash = sha256("heir.es"), flags = UP | UV (0x05), signCount = 0

    function authenticatorData() internal pure returns (bytes memory) {
        return abi.encodePacked(sha256("heir.es"), uint8(0x05), uint32(0));
    }

    function clientDataFields() internal pure returns (string memory) {
        return '"origin":"https://heir.es","crossOrigin":false';
    }

    function sign(uint256 p256Key, bytes32 challenge) internal pure returns (bytes memory) {
        bytes memory authData = authenticatorData();
        string memory fields = clientDataFields();
        bytes memory clientDataJSON = abi.encodePacked(
            '{"type":"webauthn.get","challenge":"', base64Url(abi.encodePacked(challenge)), '",', fields, "}"
        );
        bytes32 digest = sha256(abi.encodePacked(authData, sha256(clientDataJSON)));
        (bytes32 r, bytes32 s) = vm.signP256(p256Key, digest);
        uint256 sv = uint256(s);
        if (sv > P256_N / 2) sv = P256_N - sv; // low-s, as the verifier rejects malleable signatures
        return abi.encode(authData, fields, uint256(r), sv);
    }

    /// RFC 4648 section 5 base64url, no padding (what WebAuthn uses for the challenge).
    function base64Url(bytes memory data) internal pure returns (string memory) {
        bytes memory table = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
        uint256 outLen = (data.length * 8 + 5) / 6;
        bytes memory out = new bytes(outLen);
        uint256 bits;
        uint256 acc;
        uint256 j;
        for (uint256 i = 0; i < data.length; i++) {
            acc = (acc << 8) | uint8(data[i]);
            bits += 8;
            while (bits >= 6) {
                bits -= 6;
                out[j++] = table[(acc >> bits) & 63];
            }
        }
        if (bits > 0) out[j++] = table[(acc << (6 - bits)) & 63];
        return string(out);
    }
}
