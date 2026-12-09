// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity 0.8.28;

import {SetupSuite} from "./SetupSuite.sol";
import {ForkBlocks} from "../harness/ForkHarness.t.sol";

/// Mode 1: canonical contracts deployed locally from the pinned fixtures. No RPC.
contract LocalSetupTest is SetupSuite {
    function setUp() public {
        deployCanonicalLocally();
        _prepare();
    }
}

// Mode 2: read-only forks (local copies; nothing is broadcast). RPC URLs from the environment only; unset skips.
abstract contract ForkSetup is SetupSuite {
    function _fork(string memory rpcVar, string memory blockVar, uint256 defaultBlock, uint256 chainId) internal {
        string memory url = vm.envOr(rpcVar, string(""));
        if (bytes(url).length == 0) {
            vm.skip(true, string.concat(rpcVar, " not set"));
            return;
        }
        uint256 blk = vm.envOr(blockVar, defaultBlock);
        if (blk == 0) vm.createSelectFork(url);
        else vm.createSelectFork(url, blk);
        require(block.chainid == chainId, "RPC is for the wrong chain");
        _prepare();
    }
}

contract ForkBaseSepoliaSetupTest is ForkSetup {
    function setUp() public {
        _fork("RPC_84532", "FORK_BLOCK_84532", ForkBlocks.BASE_SEPOLIA, 84532);
    }
}

contract ForkRhTestnetSetupTest is ForkSetup {
    function setUp() public {
        _fork("RPC_46630", "FORK_BLOCK_46630", ForkBlocks.RH_TESTNET_LATEST, 46630);
    }
}
