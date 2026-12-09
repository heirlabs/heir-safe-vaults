# Relayer runbook: `sync(safe)` (draft, PR-3b)

The HEIR relayer settles activity for each configured vault about once a week, so the module records activity at
most one relayer period after it happened (spec R7.4, "stamped when noticed").

## Rules
1. **Call `sync(safe)` once per Safe, in its own transaction, or wrap each call in `try/catch`. Never batch several
   `sync` calls in one multicall without per-call `try/catch`.** Reason: `sync` reverts in only three cases, and the
   third is one a vault owner can cause on purpose:
   - `DelegateCallRefused()`: it was run as delegatecall code (by design);
   - `Reentrancy()`: it was re-entered (by design);
   - a configured address that is a hostile contract, not a real Safe 1.5.x, whose `nonce()`, `getOwners()` or
     `getThreshold()` reverts. That affects only that contract's own vault, but it would make a whole batch revert.
     Test: `test_SyncCanRevertOnlyForAHostileConfiguredContract`.
   For a real Safe 1.5.x, and for any unconfigured or released address, a normal call to `sync` does not revert.
2. `sync` returns `true` when it recorded activity (and emits `ActivityDetected` and `CheckedIn`), `false` otherwise
   (no event). It checks no blockers, so it also runs while a module guard is set or the module is disabled.
3. Also call `blockers(safe)` weekly and alert on any non-zero value (spec E1 indexer alarm).
4. After any Safe tx the relayer sees for a configured vault, a `sync` call is cheap and shortens the stamp delay.

## Not the relayer's job
`startRelease` and `finalizeRelease` are open to anyone; the relayer never needs a key with any authority over a vault.
The relayer key holds gas only.
