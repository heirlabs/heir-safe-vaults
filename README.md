# heir-safe-vaults

HEIR's release module for Safe 1.5.0 vaults. The module lets a Safe's owners name heirs. If the
owners show no threshold activity for 180 days, anyone may start a release; after a 14-day
challenge delay, during which any owner may cancel, the heirs become the Safe's owners.

Status: work in progress. Nothing here is deployed, audited or ready for use.

## Layout
- `specs/quint/`: Quint specifications and model checks (added by PR-1a and PR-1b).
- Solidity sources and Foundry tests arrive in later pull requests.

## Verification
`make verify` runs every verification stage that exists so far. GitHub Actions runs the same
script on every pull request. Model checks are bounded model results on small instances, not
proofs about the Solidity code. Each evidence file states its bounds.

## Rules for this repository
- Every change goes through a draft pull request. Merging needs explicit approval.
- Never commit keys, mnemonics, `.env` files or RPC URLs that contain an API key.
  Run `gitleaks detect` before every push.
- Supported Safe version: v1.5.x only (tag `v1.5.0`, commit `dc437e8`).

## Licence
LGPL-3.0-only, the same licence as Safe's contracts. See `LICENSE`.
