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
