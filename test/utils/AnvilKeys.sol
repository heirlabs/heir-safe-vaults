// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity 0.8.28;

import {Vm} from "forge-std/Vm.sol";

// Anvil's default dev accounts, derived at test time from anvil's public default mnemonic. These keys are
// published in the Foundry docs and hold nothing of value; no other key exists anywhere in this repo.
library AnvilKeys {
    Vm private constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));
    string internal constant MNEMONIC = "test test test test test test test test test test test junk";

    function key(uint32 index) internal pure returns (uint256) {
        return vm.deriveKey(MNEMONIC, index);
    }

    function addr(uint32 index) internal pure returns (address) {
        return vm.addr(key(index));
    }
}
