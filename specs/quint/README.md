# Quint specifications

Model-only. These files model rules, not Solidity. Every result is a bounded or instance-bounded
model result; see `evidence/` for the exact bounds, seeds and tool versions of each run.

Pinned tools: Quint 0.33.1, Apalache 0.62.4, JDK 21. Run everything with `make quint`
(or `specs/quint/verify.sh`).

## Files
| File | Content | PR |
|---|---|---|
| `signer_kinds.qnt` | signature kinds Safe accepts (ECDSA, eth_sign, approved hash, EIP-1271 valid, reverting, gas-burning; forged) and the ground truth of consent | 1a |
| `safe_core.qnt` | Safe v1.5.0 owner, threshold, nonce, module, guard and approved-hash state; Safe tx path (Route A) and module path; Route B signature checks | 1a |
| `core_instances.qnt` | bounded instances and stored mutants | 1a |
| `mutants.txt` | mutant name and the invariant it must break | 1a |
| `heir_release.qnt`, `vault_lifecycle.qnt` | the HEIR module and the vault lifecycle | 1b |

## How the checks split
- `quint test`: deterministic scenario tests (`...Test`).
- `quint run`: random simulation, 20,000 samples x 25 steps, fixed seed, owners <= 4.
- `quint verify --inductive-invariant=coreInductive`: Apalache proves that `TypeOK and allInvariants`
  holds initially and is preserved by every action. This covers traces of any length, but only for
  the finite address universe of the instance (4 owner candidates, 2 modules, 2 hashes).
- `quint verify --max-steps=N`: bounded checks from the initial states, split into a structural
  instance and a signature instance (owners <= 3) so Apalache stays tractable. The build spec's
  target of 12 steps is not reached on this model in reasonable time; `N` is recorded in evidence.
- Stage 5: each mutant in `mutants.txt` must produce a real counterexample from an initial state.
- Witnesses (`W_*`): properties that must be violated, to show the model can reach the behaviour
  (module-path owner change without a nonce bump, an accepted Route B check, a reverting guard).

## Spec-to-code table (Safe core, PR-1a)
Line references are to the Safe `v1.5.0` tag (commit `dc437e8`), re-pinned in PR-1a from the
plan's `main` snapshot (N7). Certora rules are Safe's own; we cite them and do not re-prove them.

| Invariant | Rule in plain words | Safe v1.5.0 source | Safe Certora rule (v1.5.0) | Model check | Mutant |
|---|---|---|---|---|---|
| S1 | `1 <= threshold <= owner count`, at least one owner | `OwnerManager.sol:57,73,108` | `OwnerReach.spec:49 thresholdSet` | inductive, run, bounded | `threshold_unbounded` |
| S1b | fold count equals set size (model bookkeeping) | n/a | `OwnerReach.spec:270 ownercount_correct` | run only | n/a |
| S2 | owners never `0x0`, `0x1` or the Safe itself | `OwnerManager.sol:42,59,92` | `OwnerReach.spec:60 self_not_owner`, `:292 isOwnerNotSelfOrSentinel` | inductive, run, bounded | `sentinel_owner_allowed` |
| S3 | nonce +1 per executed Safe tx; no signed tx executes twice | `Safe.sol:145` | `Safe.spec:35 nonceMonotonicity`, `:261 transactionHashCantCollide` | inductive, run, bounded | `nonce_not_incremented` |
| S4 | modules change only through an authorized path (a threshold Safe tx or an enabled module) | `ModuleManager.sol:129,142` | `Safe.spec:224 moduleOnlyAddedThroughEnableModule`, `:237 onlyModuleCanExecuteModuleTransactions` | inductive, run, bounded | `module_enable_unauthorized` |
| S6 | singleton never changes | `common/Singleton.sol` (slot 0) | `Safe.spec:69 singletonAddressNeverChanges` | inductive, run, bounded | n/a (no action changes it) |
| H10 | with executor `address(0)`, an accepted signature set has at least threshold real consents | `Safe.sol:276,328` | `Signatures.spec:47 checkSignatures` | inductive, run, bounded | `relayer_as_executor` |
| T3-core | Route B (signature check) works whenever a threshold of current owners can sign, whatever the guards do | `Safe.sol:276`; `GuardManager.sol:71` applies to `execTransaction` only | `Guards.spec:138 txnGuardCalled`, `:171 moduleGuardCalled` | inductive, run, bounded | `route_b_gated_by_guard` |
| H11-core | disabling a module never depends on that module; a reverting module guard does not block a Safe tx | `ModuleManager.sol:142,258` | `ModuleReach.spec:221 disableModuleDisablesModule` | test `disableAlwaysPossibleTest` | n/a |
| B3 witness | an enabled module changes owners without a nonce bump | `ModuleManager.sol:154` | n/a | witness `W_noNonceFreeOwnerChange`, test `noModuleNonceBumpTest` | n/a |

Not covered here (Foundry only): reentrancy order, gas bounds, bytecode. The linked-list structure
of owners and modules is abstracted to sets; Safe's `OwnerReach.spec` and `ModuleReach.spec` cover it.

## HEIR release module (PR-1b)
`heir_release.qnt` composes `safe_core.qnt` (instance `C`) with the module state. Safe actions the
module cannot see leave module state unchanged. Commit-reveal of heirs follows Lex's ruling on F7
(build spec 2.4); keccak256 is modelled as injective, so the model keeps the preimage only to decide
whether a reveal matches.

| Invariant | Rule in plain words | Spec | Model check | Mutant(s) |
|---|---|---|---|---|
| H1 | right after finalize: owners == heirs, threshold == heir threshold, not configured | 2.3 | run, tests | `swap_leaves_old_owner` |
| H2 | finalize only in [releaseAt, releaseAt + 30d], releaseAt >= lastCheckIn + 194d, no threshold activity since start and no **net** change of the owner set or threshold (a change undone before finalize, A to B to A, is not activity; the module compares a stored hash) | 2.1, B3, review B2 | run, tests `abaOwnerChangeIsNotActivityTest`, `abaThresholdIsNotActivityTest` | `finalize_before_194`, `finalize_after_window`, `no_sync`, `nonce_only_sync`, `count_only_sync`, `stale_pending_reenable` |
| H2b | liveness moves only by threshold causes; Route B needs a real threshold of consents | D2 | run, tests | `single_owner_checkin`, `solo_cancel_resets_liveness` |
| H2c | each CheckIn and Cancel digest used once; deadline <= now + 7d | 2.1 | run, tests | `cancel_sig_replayed`, `replayed_checkin`, `deadline_beyond_cap` |
| H4' | start and finalize need the module enabled at that moment | B6 | run, tests | (structural) |
| H5 | only the Safe configures | 2.1 | run | `configure_by_outsider` |
| H6 | finalize touches only owners and threshold | 2.1 | run | (structural) |
| H7 | a **net** owner-set or threshold change by any path during the delay is activity (an A to B to A change is not); a removed owner cannot cancel | B3, review B2 | tests `moduleOwnerChangeCancelsPendingTest`, `swapOwnerIsActivityTest`, `netThresholdChangeIsActivityTest`, `removedOwnerCannotCancelTest` | `nonce_only_sync`, `count_only_sync` |
| H8 | time never decreases (assumption on block.timestamp) | | run | |
| H9 | per cycle one solo cancel per owner, at most 3, no start before cooldown end, threshold-1 cancel is a check-in | D4 | run, tests | `global_budget`, `unlimited_solo`, `threshold1_cancel_solo` |
| T2b (safety part) | each solo cancel postpones the next finalize by >= 28 days | D4 | run | |
| H12 | no heir in any event or calldata before finalize; `Released` has no heirs | 2.4 (Lex) | run | `heirs_in_configured_event`, `heirs_in_started_event`, `heirs_in_released_event` |
| H13 | fresh salt on every configure | 2.4 (Lex) | run, test `reconfigureNeedsFreshSaltTest` | `salt_reused` |
| H14 | finalize only with the exact committed preimage | 2.4 (Lex) | run, test `wrongSaltRevealFailsTest` | `wrong_preimage` |

Stage 5 for the module: each mutant must break its invariant in simulation, or, where random
simulation misses the path, fail at least one scenario test (recorded per mutant in evidence).

Assumption E1 (app rule, not enforced on chain): `enableModule(HEIR)` is always sent with
`configure` in one MultiSend. Without it, a release left pending when the module was disabled
through another module could be finalized after a re-enable (mutant `stale_pending_reenable`).
This goes into the threat model (PR-7).

Not yet in PR-1b (still open): `vault_lifecycle.qnt` with `migrateModule` (F11); T1 with TLC and T2
as Apalache witnesses; an Apalache run (bounded or inductive) on the full module model.
