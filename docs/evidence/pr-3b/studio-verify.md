# PR-3b Studio verification (2026-12-09 17:36 WET, forge Version: 1.9.0)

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

## 4. forge fmt --check
ok

## 5. make opcodes
check-opcodes: 8 bytecode objects from src/ scanned, 0 problems (banned opcodes or unlinked objects)

## 6. forge test (local + fork 84532 + fork 46630)
Suite result: ok. 3 passed; 0 failed; 0 skipped; finished in 3.28ms (5.82ms CPU time)
Suite result: ok. 11 passed; 0 failed; 0 skipped; finished in 34.87ms (27.21ms CPU time)
Suite result: ok. 11 passed; 0 failed; 0 skipped; finished in 519.14ms (549.59ms CPU time)
Suite result: ok. 12 passed; 0 failed; 0 skipped; finished in 519.52ms (56.05ms CPU time)
Suite result: ok. 57 passed; 0 failed; 0 skipped; finished in 519.57ms (978.36ms CPU time)
Suite result: ok. 11 passed; 0 failed; 0 skipped; finished in 830.59ms (41.85ms CPU time)
Suite result: ok. 12 passed; 0 failed; 0 skipped; finished in 920.59ms (49.45ms CPU time)
Suite result: ok. 57 passed; 0 failed; 0 skipped; finished in 10.97s (3.20s CPU time)
Suite result: ok. 11 passed; 0 failed; 0 skipped; finished in 11.96s (33.90s CPU time)
Suite result: ok. 12 passed; 0 failed; 0 skipped; finished in 12.04s (63.31s CPU time)
Suite result: ok. 57 passed; 0 failed; 0 skipped; finished in 12.04s (144.66s CPU time)
Ran 11 test suites in 12.04s (50.35s CPU time): 254 tests passed, 0 failed, 0 skipped (254 total tests)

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
- checkin-not-resetting-pending: killed by test_AnySafeTxIsActivityEvenWithoutAnOwnerChange, test_FinalizeRevertsOnInvalidCommittedHeirsAndOwnersCanReconfigure, test_OwnerChangeByASafeTxIsActivity (+2)
- T1 configure-skips-version-check: killed by test_ConfigureRefusesASafeThatIsNot15
- T2 finalize-validates-wrong-module: killed by test_FinalizeRefusesTheModuleAsAnHeir
- T3 finalize-validates-wrong-safe: killed by test_FinalizeRefusesTheSafeAsAnHeirWithTheRightError
- T4 no-self-guard: killed by test_DelegatecallIntoTheModuleIsRefused, test_SafeDelegatecallIntoTheModuleFailsAndChangesNothing, test_SyncRefusesDelegatecall
- sync-ignores-configured: killed by test_SyncOnAReleasedVaultIsANoOp
- sync-always-false: killed by test_SyncAfterASafeTxRecordsActivityAndClearsAPendingRelease, test_SyncDoesNotRevertWhileBlocked, test_SyncSeesAnOwnerChangeThroughAnotherModule
- sync-checks-blockers: killed by test_SyncDoesNotRevertWhileBlocked
- EQUIVALENT finalize-effects-after-interactions: SURVIVED
- EQUIVALENT no-swap-post-check: SURVIVED

### Mutant count
- Here: **18 killed, 2 equivalent** (20 run). The two equivalents survive by design with a real Safe 1.5.0: the Safe only calls itself during the swap and the module guard must be zero, so neither the effects-first order nor the swap post-check is observable (defence in depth). Testing them needs a malicious-Safe mock (deferred lock test).
- Correction to the previous version of this file (at `ce9d0b9`): it listed **11 killed plus 1 equivalent (12 run)**, not "10 + 1" as the PR body said.
- The startRelease owners-snapshot mutant from Trinity's review no longer applies: the dead write was removed in `2ffc9e0`.
