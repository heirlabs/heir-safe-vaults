// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity 0.8.28;

import {HarnessSuite} from "./HarnessSuite.sol";

// Mode 2: read-only forks. RPC URLs come from the environment only (RPC_84532, RPC_46630); when one is
// unset, that contract's tests are skipped, never failed. Nothing is broadcast; forks are local copies.
library ForkBlocks {
    // Base Sepolia: pinned, so Foundry caches the fork state and reruns are reproducible.
    // Public sepolia.base.org serves historical state at this height (checked 9 Dec 2026).
    uint256 internal constant BASE_SEPOLIA = 69_500_000;
    // RH Chain testnet: the public RPC keeps only recent state (about the last 5,000-20,000 blocks were
    // readable on 9 Dec 2026), so a pinned height would go stale. Default is the latest block; set
    // FORK_BLOCK_46630 to pin when using an archive RPC. Every assertion here is about deployed code,
    // which cannot change at these addresses.
    uint256 internal constant RH_TESTNET_LATEST = 0;
}

abstract contract ForkHarness is HarnessSuite {
    function _selectFork(string memory rpcVar, string memory blockVar, uint256 defaultBlock, uint256 chainId) internal {
        string memory url = vm.envOr(rpcVar, string(""));
        if (bytes(url).length == 0) {
            vm.skip(true, string.concat(rpcVar, " not set"));
            return;
        }
        uint256 blk = vm.envOr(blockVar, defaultBlock);
        if (blk == 0) vm.createSelectFork(url);
        else vm.createSelectFork(url, blk);
        require(block.chainid == chainId, "RPC is for the wrong chain");
    }
}

contract ForkBaseSepoliaHarnessTest is ForkHarness {
    function setUp() public {
        _selectFork("RPC_84532", "FORK_BLOCK_84532", ForkBlocks.BASE_SEPOLIA, 84532);
    }
}

contract ForkRhTestnetHarnessTest is ForkHarness {
    function setUp() public {
        _selectFork("RPC_46630", "FORK_BLOCK_46630", ForkBlocks.RH_TESTNET_LATEST, 46630);
    }
}
