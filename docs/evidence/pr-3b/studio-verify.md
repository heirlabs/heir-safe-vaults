# PR-3b Studio verification (2026-12-09 17:48 WET, forge Version: 1.9.0)

## 1. red: before src/HeirReleaseModule.sol existed (commit 20ff359, tests only)
Error: Compiler run failed:
Error (6275): Source "src/HeirReleaseModule.sol" not found: File not found. Searched the following locations: "/Users/heir/heir-work/pr3b-run".
ParserError: Source "src/HeirReleaseModule.sol" not found: File not found. Searched the following locations: "/Users/heir/heir-work/pr3b-run".

## 2. review T1-T4 (tests db23ad0/321ed44, guard 2ffc9e0)
At 321ed44 (tests only): T4 tests red, Reentrancy() instead of DelegateCallRefused(); T1-T3 tests pass on the module and fail on the injected mutants (section 6).

## 3. sync(safe) red (tests bbdf99f, before sync existed)
Suite result: FAILED. 50 passed; 7 failed; 0 skipped; finished in 524.59ms (1.05s CPU time)
[FAIL: assertion failed: 0x != 0x6825609c] test_SyncRefusesDelegatecall() (gas: 206321)
[FAIL: assertion failed] test_SyncAfterASafeTxRecordsActivityAndClearsAPendingRelease() (gas: 724410)
[FAIL: assertion failed] test_SyncOnAReleasedVaultIsANoOp() (gas: 864294)
[FAIL: assertion failed] test_SyncSeesAnOwnerChangeThroughAnotherModule() (gas: 895442)
[FAIL: assertion failed] test_SyncWithoutActivityChangesNothing() (gas: 619449)
[FAIL: guard set] test_SyncDoesNotRevertWhileBlocked() (gas: 496111)
[FAIL: sync never reverts; 

## 3b. review N9/N10/R8.3.3 (tests 86e1f20)
N9: the new bad versions pass on the module; the mutant that drops the '.' check is killed (section 7). N10 and R8.3.3 tests lock in existing behaviour (green on the module).

## 4. forge fmt --check
ok

## 5. make opcodes
check-opcodes: 8 bytecode objects from src/ scanned, 0 problems (banned opcodes or unlinked objects)

## 6. forge test (local + fork 84532 + fork 46630)
Suite result: ok. 3 passed; 0 failed; 0 skipped; finished in 3.80ms (7.11ms CPU time)
Suite result: ok. 11 passed; 0 failed; 0 skipped; finished in 43.69ms (56.94ms CPU time)
Suite result: ok. 11 passed; 0 failed; 0 skipped; finished in 43.32ms (27.24ms CPU time)
Suite result: ok. 12 passed; 0 failed; 0 skipped; finished in 526.04ms (56.37ms CPU time)
Suite result: ok. 59 passed; 0 failed; 0 skipped; finished in 526.30ms (1.00s CPU time)
Suite result: ok. 11 passed; 0 failed; 0 skipped; finished in 824.26ms (28.13ms CPU time)
Suite result: ok. 12 passed; 0 failed; 0 skipped; finished in 962.05ms (79.45ms CPU time)
Suite result: ok. 59 passed; 0 failed; 0 skipped; finished in 1.24s (1.44s CPU time)
Suite result: ok. 11 passed; 0 failed; 0 skipped; finished in 11.90s (29.78s CPU time)
Suite result: ok. 12 passed; 0 failed; 0 skipped; finished in 11.91s (55.42s CPU time)
Suite result: ok. 59 passed; 0 failed; 0 skipped; finished in 11.94s (108.45s CPU time)
Ran 11 test suites in 11.94s (39.92s CPU time): 260 tests passed, 0 failed, 0 skipped (260 total tests)

## 7. mutation check (LocalModuleTest; each mutant must turn at least one test red)
- sync-not-called-in-start: killed by test_FinalizeWithTheModuleDisabledRevertsBlocked
- solo-cancel-resets-liveness: killed by test_SoloCancelByOneOwnerKeepsLivenessAndStartsCooldown
- four-solo-cancels: killed by test_AtMostThreeSoloCancelsPerCycle
- finalize-skips-heir-validation: killed by test_FinalizeRefusesTheModuleAsAnHeir, test_FinalizeRefusesTheSafeAsAnHeirWithTheRightError, test_FinalizeRevertsOnInvalidCommittedHeirsAndOwnersCanReconfigure
- safe-nonce-ignored: killed by test_AnySafeTxIsActivityEvenWithoutAnOwnerChange, test_SyncAfterASafeTxRecordsActivityAndClearsAPendingRelease, test_SyncDoesNotRevertWhileBlocked
- guard-not-in-blockers: killed by test_BlockersAndStartRevertAgreeOnAModuleGuard, test_FinalizeWithAModuleGuardSetRevertsBlocked
- cooldown-ignored: killed by test_SoloCancelByOneOwnerKeepsLivenessAndStartsCooldown
- window-unbounded: killed by test_CancelStaysPossibleInsideTheFinalizeWindowButNotAfter, test_FinalizeAfterTheWindowRevertsAndStartCanRestart
- delay-ignored: killed by test_FinalizeBeforeTheDelayReverts
- prev-not-tracked: killed by test_AToBToAOwnerChangeThroughAnotherModuleIsNotActivity, test_AToBToAThresholdChangeThroughAnotherModuleIsNotActivity, test_AfterReleaseTheHeirsCanConfigureAgain (+6)
- checkin-not-resetting-pending: killed by test_AnySafeTxIsActivityEvenWithoutAnOwnerChange, test_FinalizeRevertsOnInvalidCommittedHeirsAndOwnersCanReconfigure, test_OwnerChangeByASafeTxIsActivity (+3)
- T1 configure-skips-version-check: killed by test_ConfigureRefusesASafeThatIsNot15
- T2 finalize-validates-wrong-module: killed by test_FinalizeRefusesTheModuleAsAnHeir
- T3 finalize-validates-wrong-safe: killed by test_FinalizeRefusesTheSafeAsAnHeirWithTheRightError
- T4 no-self-guard: killed by test_DelegatecallIntoTheModuleIsRefused, test_SafeDelegatecallIntoTheModuleFailsAndChangesNothing, test_SyncRefusesDelegatecall
- N9 version-dot-not-checked: killed by test_ConfigureRefusesASafeThatIsNot15
- sync-ignores-configured: killed by test_SyncOnAReleasedVaultIsANoOp
- sync-always-false: killed by test_SyncAfterASafeTxRecordsActivityAndClearsAPendingRelease, test_SyncCountsATransientOwnerChangeItObserves, test_SyncDoesNotRevertWhileBlocked (+1)
- sync-checks-blockers: killed by test_SyncDoesNotRevertWhileBlocked
- EQUIVALENT finalize-effects-after-interactions: SURVIVED
- EQUIVALENT no-swap-post-check: SURVIVED

### Mutant count
- Here (module code at `a8352ee`): **19 killed, 2 equivalent** (21 run). New since `efaee5b`: `N9 version-dot-not-checked` (Trinity's survivor: `1.50.0` and `1.5x` now kill it).
- The two equivalents survive by design with a real Safe 1.5.0: the Safe only calls itself during the swap and the module guard must be zero, so neither the effects-first order nor the swap post-check is observable (defence in depth). Testing them needs a malicious-Safe mock (deferred lock test).
- History: `ce9d0b9` 11 killed plus 1 equivalent (12 run); `efaee5b` 18 killed plus 2 equivalent (20 run).
- The startRelease owners-snapshot mutant from Trinity's review no longer applies: the dead write was removed in `2ffc9e0`.
