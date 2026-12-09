# heir-safe-vaults

HEIR's release module for Safe 1.5.0 vaults. The module lets a Safe's owners name heirs. If the
owners show no threshold activity for 180 days, anyone may start a release; after a 14-day
challenge delay, during which any owner may cancel, the heirs become the Safe's owners.

Status: work in progress. Nothing here is deployed, audited or ready for use.

## Layout
- `specs/quint/`: Quint specifications and model checks (added by PR-1a and PR-1b).
- `src/`: module sources (PR-3a and later). Empty in PR-2.
- `test/harness/`: one Foundry suite run twice, against canonical bytecode deployed locally and
  against read-only forks of Base Sepolia (84532) and RH Chain testnet (46630).
- `test/fixtures/`: pinned canonical bytecode (see "Fixtures").
- `script/attest.sh`: stage 9, bytecode attestation on 1, 8453, 84532, 4663 and 46630.

## Verification
`make verify` runs every verification stage that exists so far. GitHub Actions runs the same
targets on every pull request. Model checks are bounded model results on small instances, not
proofs about the Solidity code. Each evidence file states its bounds.

### Foundry (PR-2)
- Pinned in `foundry.toml`: solc 0.8.28, optimizer 200 runs, EVM `cancun`, `bytecode_hash = "none"`,
  `cbor_metadata = false`. Foundry v1.9.0, forge-std v1.17.0 (`lib/forge-std`, commit `f3dae6e`).
- EVM version check (eth_call probes, 9 Dec 2026): PUSH0, TSTORE/TLOAD and MCOPY run on all five
  chains. BLOBBASEFEE fails on 4663 and 46630 (Arbitrum Orbit), so module code must not read
  `block.blobbasefee` or `blobhash`.
- `make forge` runs local mode always. Fork mode runs for each of `RPC_84532` and `RPC_46630` that is
  set in the environment, and is skipped (not failed) when it is unset. Base Sepolia forks at pinned
  block 69,500,000 (cached by Foundry). RH testnet's public RPC keeps only recent state, so it forks at
  the latest block unless `FORK_BLOCK_46630` is set; every fork assertion is about deployed code.
- CI uses public, keyless RPC endpoints set in the workflow file. No repository secret is used.

### Fixtures
- `test/fixtures/safe-1.5.0/`: creation bytecode of 12 Safe 1.5.0 contracts from npm
  `@safe-global/safe-smart-account@1.5.0` (sha512 integrity pinned), with addresses and codeHashes
  from `safe-global/safe-deployments` at a pinned commit. Local mode deploys them through the Safe
  Singleton Factory with salt 0, as on mainnet, and checks every address and codehash.
  `make fixtures` rebuilds them and fails on any diff.
- `test/fixtures/onchain/`: runtime code of the Singleton Factory, EntryPoint v0.7, Safe4337Module
  and SafeModuleSetup 0.3.0, and the passkey 0.2.1 contracts, read with `eth_getCode`. Their published
  builds do not reproduce the canonical addresses, so we pin what is deployed. The fetch script
  requires byte-identical code on all five chains (it was, on 9 Dec 2026, including RH Chain where the
  passkey contracts are not listed in `safe-modules-deployments`).
- EntryPoint v0.7 and its SenderCreator are GPL-3.0. Their bytecode is not committed: the manifest pins
  their codeHash and `make fixtures-fetch` downloads them into a gitignored folder, refusing any other
  code. Without it, the local 4337 tests are skipped (fork mode still runs them).

### Attestation (stage 9)
`script/attest.sh` checks offline that each Safe fixture's initcode CREATE2s to its canonical address,
then on every chain with `RPC_<chainid>` set that `keccak256(code)` at each canonical address equals the
pinned codeHash. `--self-test` proves it rejects a wrong address and a wrong codeHash. Module codehashes
join the table in PR-3a and PR-3b.

## Rules for this repository
- Every change goes through a draft pull request. Merging needs explicit approval.
- Never commit keys, mnemonics, `.env` files or RPC URLs that contain an API key.
  Run `gitleaks git` before every push. The one exception is anvil's published default mnemonic
  (`test/utils/AnvilKeys.sol`), which tests use for throwaway dev accounts; it holds nothing.
- Nothing in this repository deploys or broadcasts. Forks are local, read-only copies.
- Supported Safe version: v1.5.x only (tag `v1.5.0`, commit `dc437e8`).

## Licence
LGPL-3.0-only, the same licence as Safe's contracts. See `LICENSE`. Committed test fixtures are
published bytecode under LGPL-3.0-only (Safe, safe-modules) or MIT (Singleton Factory, Daimo P-256
verifier). GPL-3.0 bytecode is fetched at test time, not committed.
