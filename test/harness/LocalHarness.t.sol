// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity 0.8.28;

import {HarnessSuite} from "./HarnessSuite.sol";

/// Mode 1: the canonical contracts deployed locally from the pinned fixtures. No RPC.
contract LocalHarnessTest is HarnessSuite {
    function setUp() public {
        deployCanonicalLocally();
    }
}
