# PR-3b Studio verification (2026-12-09 17:15 WET, forge Version: 1.9.0)

## red: before src/HeirReleaseModule.sol existed (commit 20ff359, tests only)
Error: Compiler run failed:
Error (6275): Source "src/HeirReleaseModule.sol" not found: File not found. Searched the following locations: "/Users/heir/heir-work/pr3b-run".
ParserError: Source "src/HeirReleaseModule.sol" not found: File not found. Searched the following locations: "/Users/heir/heir-work/pr3b-run".

## forge fmt --check
ok

## make opcodes
python3 script/check-opcodes.py out
check-opcodes: 8 bytecode objects from src/ scanned, 0 problems (banned opcodes or unlinked objects)

## forge test (local + fork 84532 + fork 46630)
Suite result: ok. 3 passed; 0 failed; 0 skipped; finished in 3.57ms (6.72ms CPU time)
Suite result: ok. 12 passed; 0 failed; 0 skipped; finished in 34.71ms (54.05ms CPU time)
Suite result: ok. 11 passed; 0 failed; 0 skipped; finished in 38.91ms (64.06ms CPU time)
Suite result: ok. 11 passed; 0 failed; 0 skipped; finished in 526.15ms (29.12ms CPU time)
Suite result: ok. 45 passed; 0 failed; 0 skipped; finished in 526.18ms (911.94ms CPU time)
Suite result: ok. 12 passed; 0 failed; 0 skipped; finished in 613.22ms (62.96ms CPU time)
Suite result: ok. 11 passed; 0 failed; 0 skipped; finished in 613.89ms (34.07ms CPU time)
Suite result: ok. 45 passed; 0 failed; 0 skipped; finished in 1.18s (1.02s CPU time)
Suite result: ok. 45 passed; 0 failed; 0 skipped; finished in 9.68s (109.55s CPU time)
Suite result: ok. 11 passed; 0 failed; 0 skipped; finished in 9.83s (26.81s CPU time)
Suite result: ok. 12 passed; 0 failed; 0 skipped; finished in 10.17s (50.58s CPU time)
Ran 11 test suites in 10.17s (33.21s CPU time): 218 tests passed, 0 failed, 0 skipped (218 total tests)

## mutation check (LocalModuleTest; a mutant must turn at least one test red)
- sync-not-called-in-start: [FAIL: next call did not revert as expected] test_FinalizeWithTheModuleDisabledRevertsBlocked() ;[FAIL: next call did not revert as expected] test_FinalizeWithTheModuleDisabledRevertsBlocked() ;
- solo-cancel-resets-liveness: [FAIL: TooEarly(31104001 [3.11e7])] test_AtMostThreeSoloCancelsPerCycle() ;[FAIL: TooEarly(34905601 [3.49e7])] test_CancelStaysPossibleInsideTheFinalizeWindowButNotAfter() ;
- four-solo-cancels: [FAIL: next call did not revert as expected] test_AtMostThreeSoloCancelsPerCycle() ;[FAIL: next call did not revert as expected] test_AtMostThreeSoloCancelsPerCycle() ;
- finalize-skips-heir-validation: [FAIL: Error != expected error: SwapFailed() != InvalidHeirs(3)] test_FinalizeRevertsOnInvalidCommittedHeirsAn;[FAIL: Error != expected error: SwapFailed() != InvalidHeirs(3)] test_FinalizeRevertsOnInvalidCommittedHeirsAn;
- safe-nonce-ignored: [FAIL: Released != expected ActivityDetected] test_AnySafeTxIsActivityEvenWithoutAnOwnerChange() ;[FAIL: Released != expected ActivityDetected] test_AnySafeTxIsActivityEvenWithoutAnOwnerChange() ;
- guard-not-in-blockers: [FAIL: assertion failed: 0 != 4] test_BlockersAndStartRevertAgreeOnAModuleGuard() ;[FAIL: call reverted as expected, but without data] test_FinalizeWithAModuleGuardSetRevertsBlocked() ;
- cooldown-ignored: [FAIL: next call did not revert as expected] test_SoloCancelByOneOwnerKeepsLivenessAndStartsCooldown() ;[FAIL: next call did not revert as expected] test_SoloCancelByOneOwnerKeepsLivenessAndStartsCooldown() ;
- window-unbounded: [FAIL: next call did not revert as expected] test_CancelStaysPossibleInsideTheFinalizeWindowButNotAfter() ;[FAIL: next call did not revert as expected] test_FinalizeAfterTheWindowRevertsAndStartCanRestart() ;
- delay-ignored: [FAIL: next call did not revert as expected] test_FinalizeBeforeTheDelayReverts() ;[FAIL: next call did not revert as expected] test_FinalizeBeforeTheDelayReverts() ;
- prev-not-tracked: [FAIL: SwapFailed()] test_AToBToAOwnerChangeThroughAnotherModuleIsNotActivity() ;[FAIL: SwapFailed()] test_AToBToAThresholdChangeThroughAnotherModuleIsNotActivity() ;
- checkin-not-resetting-pending: [FAIL: a check-in clears a pending release: 21555227 != 0; counterexample: calldata=0x791671bc0000000000000000;[FAIL: assertion failed: 16761601 != 0] test_AnySafeTxIsActivityEvenWithoutAnOwnerChange() ;
- finalize-effects-after-interactions: equivalent while the global lock exists (the Safe calls only itself, so no re-entry path is reachable); the lock is the control, B4 ordering is defence in depth.
