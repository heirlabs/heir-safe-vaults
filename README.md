# heir-safe-vaults

HEIR's release module for Safe 1.5.0 vaults. The module lets a Safe's owners name heirs. If the
owners show no threshold activity for 180 days, anyone may start a release; after a 14-day
challenge delay, during which any owner may cancel, the heirs become the Safe's owners.

Status: work in progress. Nothing here is deployed, audited or ready for use.

## Layout
- `specs/quint/`: Quint specifications and model checks (added by PR-1a and PR-1b).
- `src/`: `HeirReleaseModule.sol` (PR-3b: configure, check-in, start, cancel, finalize, and `sync`, a settle for a weekly relayer call that does not revert for a real Safe 1.5.x; refuses delegatecall), `IHeirReleaseModule.sol`
  (interface, events, errors, `VaultView`), `ISafeMinimal.sol`, `HeirReveal.sol` (commitment and the one
  definition of valid heirs), `HeirModuleSetup.sol` (PR-3a). Not yet in: the signed check-in and signed cancel
  (Route B), `canStart` and `canFinalize` views.
- `docs/relayer-runbook.md` (call `sync` once per Safe, never batched), `docs/threat-model.md` (seed for PR-7:
  any observed change counts, even if later reversed; app copy).
- `test/module/`: PR-3b tests, run against a real Safe 1.5.0 in the three modes. Evidence:
  `docs/evidence/pr-3b/studio-verify.md`.
- `test/setup/`, `test/HeirReveal.t.sol`, `test/mocks/`: PR-3a tests (creation flows, validation).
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

### Setup library and reveal rules (PR-3a)
- `HeirModuleSetup.setUp(heirModule, otherModules, commitment)` is the `to`/`data` of `Safe.setup`. In that
  one delegatecall it enables the other modules (for example `Safe4337Module`), enables the HEIR module, and
  calls `configure(commitment)`, so enable is always paired with configure (app rule E1). It refuses a
  direct call and a zero commitment, has no storage, and sees no heirs, only the commitment.
- Three creation sequences are tested in local mode and on forks of 84532 and 46630: 2-of-3 EOA, 1-of-1 EOA,
  and 1-of-1 passkey signer 0.2.1 with `Safe4337Module` 0.3.0 (including one user operation signed by the
  passkey). A test also checks that no log or calldata of a creation transaction contains an heir address.
  The HEIR module is a `MockHeirModule` here that only checks the enable-then-configure order.
- `HeirReveal.validate` is the single source of heir validity (1 to 10 heirs, unique, none of 0x0, 0x1, the
  Safe or the module, 1 <= threshold <= heirs); the module's `validateReveal` view and `finalizeRelease`
  (PR-3b) will call it, and the app calls `validateReveal` by `eth_call` before every `configure`.
- `make opcodes` fails if any contract in `src/` has BLOBHASH (0x49) or BLOBBASEFEE (0x4a) in its creation
  or runtime bytecode (walks real opcodes, skips PUSH data; a bytecode with an unlinked library placeholder fails the check instead of being skipped; has a self-test). They are unsupported on 4663
  and 46630.
- Not here: deployed-bytecode attestation of our own contracts (no deployment exists; PR-8 adds it).

### Attestation (stage 9)
`script/attest.sh` checks offline that each Safe fixture's initcode CREATE2s to its canonical address,
then on every chain with `RPC_<chainid>` set that `keccak256(code)` at each canonical address equals the
pinned codeHash. `--self-test` proves it rejects a wrong address and a wrong codeHash. Codehashes of our own
contracts join the table when deploy scripts exist (PR-8).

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
