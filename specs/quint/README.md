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
  instance and a signature instance (owners <= 3) so Apalache stays tractable. The signature instance
  runs 12 steps (the build spec target; `VERIFY_STEPS_SIGS`, 8 s at 4 steps). The structural instance
  does not reach 12 in reasonable time; its `N` is recorded in evidence.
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
| S3 | nonce +1 per executed Safe tx; no signed tx executes twice | `Safe.sol:145` | `Safe.spec:35 nonceMonotonicity`, `:261 transactionHashCantCollide` | inductive, run, bounded; **by construction**: the model has one action that executes a Safe tx and it bumps the nonce, so the mutant is the only test of the check | `nonce_not_incremented` |
| S4 | modules change only through an authorized path (a threshold Safe tx or an enabled module) | `ModuleManager.sol:129,142` | `Safe.spec:224 moduleOnlyAddedThroughEnableModule`, `:237 onlyModuleCanExecuteModuleTransactions` | inductive, run, bounded; **by construction**: no action enables a module except the two authorized ones | `module_enable_unauthorized` |
| S6 | singleton never changes | `common/Singleton.sol` (slot 0) | `Safe.spec:69 singletonAddressNeverChanges` | **by construction**: no action touches the singleton, so the check cannot fail | n/a (no action changes it) |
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
| H6 | finalize touches only owners and threshold | 2.1 | **by construction**: the model's finalize only calls the owner swap, which cannot touch modules | (structural) |
| H7 | a **net** owner-set or threshold change by any path during the delay is activity (an A to B to A change is not); a removed owner cannot cancel | B3, review B2 | tests `moduleOwnerChangeCancelsPendingTest`, `swapOwnerIsActivityTest`, `netThresholdChangeIsActivityTest`, `removedOwnerCannotCancelTest` | `nonce_only_sync`, `count_only_sync` |
| H8 | time never decreases (assumption on block.timestamp) | | run | |
| H9 | per cycle one solo cancel per owner, at most 3, no start before cooldown end, threshold-1 cancel is a check-in | D4 | run, tests | `global_budget`, `unlimited_solo`, `threshold1_cancel_solo` |
| T2b (safety part) | each solo cancel postpones the next finalize by >= 28 days | D4 | run | |
| H12 | no heir in any event or calldata before finalize; `Released` has no heirs | 2.4 (Lex) | **by construction**: the model never emits heirs; the three mutants add the leak to show the check would see it. The real check is Foundry (log and calldata scan, PR-3a `test_CreationLeaksNoHeirs`) | `heirs_in_configured_event`, `heirs_in_started_event`, `heirs_in_released_event` |
| H13 | fresh salt on every configure | 2.4 (Lex) | **by construction**: the salt is a fresh input of every configure; the mutant reuses it. The real rule is app-side (random salt) plus the commitment check at finalize | `salt_reused` |
| H14 | finalize only with the exact committed preimage | 2.4 (Lex) | run, test `wrongSaltRevealFailsTest` | `wrong_preimage` |

Stage 5 for the module: each mutant must break its invariant in simulation, or, where random
simulation misses the path, fail at least one scenario test (recorded per mutant in evidence).

Assumption E1 (app rule, not enforced on chain): `enableModule(HEIR)` is always sent with
`configure` in one MultiSend. Without it, a release left pending when the module was disabled
through another module could be finalized after a re-enable (mutant `stale_pending_reenable`).
This goes into the threat model (PR-7).

## Module-level checks added for review B1 (PR #2)
| Check | Rule in plain words | Spec | Model check | Mutant |
|---|---|---|---|---|
| H3 | at most one pending release; it exists only while configured and not released | 2.1 | run, Apalache | none (structural: one `releaseAt` slot) |
| H7 check | finalize never runs with a net owner-set or threshold change since start (`fin.netChange`). **Same check as H2's net-change conjunct**, kept under its own name for traceability | B3 | run, Apalache, tests | `nonce_only_sync`, `count_only_sync` |
| H11 | no module state blocks the Safe tx that disables the module. **Documentation only: not in `allInvariants`.** In this model it is a tautology (the check equals its own premise), so it counts as no evidence; the real check is a Foundry test in PR-3b (disable the module while a release is pending) | B6 | none | none |
| H15 | `configure` (and so `migrateModule`) clears a pending release | 2.1 | run, Apalache | `configure_keeps_pending` |
| T1 | after startRelease with no activity, window open, module enabled, no module guard, owners <= 32 and valid heirs, the owner swap is executable (guards extracted into `finalizeGuards` and `swapOwnersOk`) | B6 | run, Apalache | `finalize_skips_heir_validation` (finalize guards stop checking the heirs, so the swap reverts: finalize stuck) |
| T3 (module level) | Route B check-in is enabled whenever the vault is configured and the owners can sign, whatever the guards or other modules do | B6 | run, Apalache | `routeb_gated_by_module_guard` |
| T2 | witnesses: a release can be reached, a solo cancel, a Route B check-in | | Apalache witnesses `W_neverReleased`, `W_neverSoloCancel`, `W_neverRouteB` (all violated, as required) | n/a |
| L1 | `migrateModule` is one Route A tx (nonce + 1): fresh cycle, fresh liveness, owners and threshold unchanged | F11 | run, tests | |
| L2 | a release pending on the old module does not carry over | F11 | run, tests `migratePendingReleaseTest`, `oldPreimageDeadAfterMigrationTest` | `configure_keeps_pending` (lifecycle instance) |
| L3 | every module invariant still holds in the lifecycle model | F11 | run | |

Limit of T1 and T3: they are enabledness checks over the guard predicates extracted from the actions
(`finalizeGuards`, `routeBGuards`, `swapOwnersOk`). They catch a guard that makes the action unavailable when
it should not be (for example a module-guard check on Route B), not a guard that the Solidity forgets.
T1's mutant `finalize_skips_heir_validation` is caught by simulation (evidence `heir-t1-mutant.txt`); H3 is a model consistency check (it fails if release and Safe state disagree) and has no mutant.
The reserved-address clause of `validHeirs` (0x0, sentinel, safe, module) is live since the model domain includes
those addresses; mutant `zero_heir_clause_dropped` is caught (evidence `heir-n1-reserved-heirs.txt`). The Solidity-level proofs of
T1 and T3 are Foundry (PR-3b) and Halmos (PR-4).

`vault_lifecycle.qnt` models `migrateModule` as a Route A `configure` that replaces the module (the new
module is the same logic with fresh state; the old one is disabled). That the old module cannot act once
disabled is H4' (start and finalize need the module enabled); that a re-enable without `configure` is
dangerous is assumption E1 (mutant `stale_pending_reenable`).

### Apalache on the module (honest bounds)
- Instance `heir_small`: owners alice, bob, carol; heirs h1, h2 and bob; one other module; two salts; time
  deltas {14 days, 180 days}; transition `stepV` (the same actions as `step`, with the time deltas and
  signature sets reduced).
- `quint verify allInvariants`, **4 steps**, NoError: 530 s on the Mac Studio (Apalache 0.62.4, JDK 21).
  3 steps took 84 s and 5 steps did not finish in 17 minutes (stopped), so the cost grows too fast to
  reach the 8 or more steps the review asked for. **This is a bounded check at 4 steps, not a proof.**
  A start-to-finalize release needs 3 or 4 steps, so it covers release, cancel, reconfigure and one
  other action, but not long interleavings; those are covered by 20,000 x 25-step simulations and the
  scenario tests.
- Witnesses at 4 steps: a release (30 s), a solo cancel and a Route B check-in (about 20 s each) are
  reachable, so the invariants are not vacuous.
- Set `HEIR_VERIFY_STEPS` and `HEIR_WITNESS_STEPS` to change the bounds.

Assumption E1 is also tracked in the build spec (A6 and the indexer alarm are app-side, outside this repo).
