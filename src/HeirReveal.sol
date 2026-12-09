// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity 0.8.28;

/// @title HeirReveal
/// @notice Commitment and validity rules for the heirs, shared by `configure` checks (off chain, through the
/// `validateReveal` view), and `finalizeRelease` (on chain), so there is one definition of "valid heirs".
/// @dev Mirrors `validHeirs` in specs/quint/heir_release.qnt: 1..MAX_HEIRS heirs, unique, none of
/// address(0), the Safe SENTINEL (address(1)), the Safe itself or the module, and 1 <= threshold <= heirs.
library HeirReveal {
    uint256 internal constant MAX_HEIRS = 10;
    address internal constant SENTINEL = address(1);

    uint8 internal constant OK = 0;
    uint8 internal constant NO_HEIRS = 1;
    uint8 internal constant TOO_MANY_HEIRS = 2;
    uint8 internal constant ZERO_OR_SENTINEL = 3;
    uint8 internal constant IS_SAFE = 4;
    uint8 internal constant IS_MODULE = 5;
    uint8 internal constant DUPLICATE = 6;
    uint8 internal constant BAD_THRESHOLD = 7;

    /// @notice keccak256(abi.encode(heirs, heirThreshold, salt)). The salt is fresh and random on every configure.
    function commitment(address[] memory heirs, uint256 heirThreshold, bytes32 salt) internal pure returns (bytes32) {
        return keccak256(abi.encode(heirs, heirThreshold, salt));
    }

    /// @return reason `OK` (0) or the first rule that fails, checked in the order of the constants above.
    function validate(address safe, address module, address[] memory heirs, uint256 heirThreshold)
        internal
        pure
        returns (uint8 reason)
    {
        uint256 n = heirs.length;
        if (n == 0) return NO_HEIRS;
        if (n > MAX_HEIRS) return TOO_MANY_HEIRS;
        for (uint256 i = 0; i < n; i++) {
            address h = heirs[i];
            if (h == address(0) || h == SENTINEL) return ZERO_OR_SENTINEL;
            if (h == safe) return IS_SAFE;
            if (h == module) return IS_MODULE;
            for (uint256 j = 0; j < i; j++) {
                if (heirs[j] == h) return DUPLICATE;
            }
        }
        if (heirThreshold == 0 || heirThreshold > n) return BAD_THRESHOLD;
        return OK;
    }
}
