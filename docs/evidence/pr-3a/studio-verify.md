# PR-3a evidence (Mac Studio, 9 Dec 2026)

`make verify` run on the Mac Studio (forge 1.9.0, solc 0.8.28, public RPCs for 1, 8453, 84532, 4663 and
46630) at head `4a14c99`. Later commits change one `echo` line in `script/attest.sh` and add a
`forge-lint` comment. Result: **PASS**, 77 Foundry tests (local mode, forks of 84532 and 46630, 0 skipped),
opcode scan clean, fixtures rebuild with no diff, attestation PASS on all five chains.

PR-3a tests: 11 in `HeirReveal.t.sol` (one fuzz, 256 runs), 9 creation and setup tests in each of three
modes (local, 84532, 46630).

## Red evidence (mutants of `src/`, local mode)
The tests were written next to the code, so red is shown by mutation. Each mutant was applied to the
Studio copy only and each broke the named tests:

| Mutant | Tests that failed |
|---|---|
| `HeirReveal.validate` always returns OK | `testFuzz_OkIffSpecRules`, `test_Duplicate`, `test_NoHeirs`, `test_SafeAndModuleAreNotHeirs`, `test_ThresholdBounds`, `test_TooManyHeirs`, `test_ZeroAndSentinel` |
| setup never calls `configure` | all five creation tests (commitment not stored) |
| setup accepts a direct call | `test_RefusesDirectCall` |
| `configure` before `enableModule` (E1 order) | all five creation tests (`GS000`: module not enabled yet) |
| zero commitment accepted | `test_RefusesZeroCommitment` |

One mutant survived and its check was removed: a "module is not a contract" check in the setup library was
redundant (the later `configure` call to a non-contract reverts anyway), so the check is gone and
`test_RefusesModuleThatIsNotAContract` stays as a plain revert test.

## Full output
```
quint: no specs on this branch
forge fmt --check
EntryPointV07: fetched, codeHash ok
SenderCreatorV07: fetched, codeHash ok
forge test -vv
Compiling 36 files with Solc 0.8.28
Solc 0.8.28 finished in 2.18s
Compiler run successful!

Ran 3 tests for test/Manifests.t.sol:ManifestsTest
[PASS] test_OnchainConstantsMatchManifest() (gas: 150058)
[PASS] test_SafeConstantsMatchManifest() (gas: 161280)
[PASS] test_SafeInitcodeYieldsCanonicalCreate2Address() (gas: 1476033)
Suite result: ok. 3 passed; 0 failed; 0 skipped; finished in 14.47ms (21.82ms CPU time)

Ran 11 tests for test/HeirReveal.t.sol:HeirRevealTest
[PASS] testFuzz_OkIffSpecRules(address[],uint256) (runs: 256, μ: 66874, ~: 68256)
[PASS] test_CommitmentIsKeccakOfAbiEncode() (gas: 1776)
[PASS] test_Duplicate() (gas: 19747)
[PASS] test_HeirMayBeCurrentOwner() (gas: 15246)
[PASS] test_NoHeirs() (gas: 10758)
[PASS] test_SafeAndModuleAreNotHeirs() (gas: 28575)
[PASS] test_SaltChangesCommitment() (gas: 1480)
[PASS] test_ThresholdBounds() (gas: 52368)
[PASS] test_TooManyHeirs() (gas: 15917)
[PASS] test_ValidHeirs() (gas: 74906)
[PASS] test_ZeroAndSentinel() (gas: 28884)
Suite result: ok. 11 passed; 0 failed; 0 skipped; finished in 25.39ms (82.78ms CPU time)

Ran 12 tests for test/harness/LocalHarness.t.sol:LocalHarnessTest
[PASS] test_CanonicalSafeSetMatchesSafeDeployments() (gas: 192124)
[PASS] test_CreateSafe2of3() (gas: 392333)
[PASS] test_ExecTransactionRevertsBelowThreshold() (gas: 399761)
[PASS] test_ExecTransactionRevertsForNonOwnerSigner() (gas: 411447)
[PASS] test_ExecTransactionWithThresholdSignatures() (gas: 445163)
[PASS] test_MultiSendCallOnlyBatch() (gas: 524124)
[PASS] test_OnchainFixturesMatch() (gas: 168003)
[PASS] test_PasskeySignerAcceptsWebAuthnAssertion() (gas: 1249677)
[PASS] test_PasskeySignerAddressIsDeterministic() (gas: 122688)
[PASS] test_Safe4337UserOperation() (gas: 552477)
[PASS] test_SafeVersionIs150() (gas: 14798)
[PASS] test_SingletonIsLocked() (gas: 43511)
Suite result: ok. 12 passed; 0 failed; 0 skipped; finished in 26.52ms (54.09ms CPU time)

Ran 9 tests for test/setup/SetupHarness.t.sol:LocalSetupTest
[PASS] test_CreationLeaksNoHeirs() (gas: 845644)
[PASS] test_RefusesDirectCall() (gas: 40569)
[PASS] test_RefusesDuplicateModule() (gas: 302752)
[PASS] test_RefusesModuleThatIsNotAContract() (gas: 301953)
[PASS] test_RefusesZeroCommitment() (gas: 266982)
[PASS] test_Sequence1_EoaTwoOfThree() (gas: 473272)
[PASS] test_Sequence2_EoaOneOfOne() (gas: 396501)
[PASS] test_Sequence3_PasskeySafeExecutesUserOperation() (gas: 1105238)
[PASS] test_Sequence3_PasskeyWith4337() (gas: 552209)
Suite result: ok. 9 passed; 0 failed; 0 skipped; finished in 27.11ms (27.54ms CPU time)

Ran 12 tests for test/harness/ForkHarness.t.sol:ForkBaseSepoliaHarnessTest
[PASS] test_CanonicalSafeSetMatchesSafeDeployments() (gas: 189974)
[PASS] test_CreateSafe2of3() (gas: 392290)
[PASS] test_ExecTransactionRevertsBelowThreshold() (gas: 399773)
[PASS] test_ExecTransactionRevertsForNonOwnerSigner() (gas: 411471)
[PASS] test_ExecTransactionWithThresholdSignatures() (gas: 445151)
[PASS] test_MultiSendCallOnlyBatch() (gas: 524112)
[PASS] test_OnchainFixturesMatch() (gas: 166369)
[PASS] test_PasskeySignerAcceptsWebAuthnAssertion() (gas: 1249677)
[PASS] test_PasskeySignerAddressIsDeterministic() (gas: 122688)
[PASS] test_Safe4337UserOperation() (gas: 532589)
[PASS] test_SafeVersionIs150() (gas: 14712)
[PASS] test_SingletonIsLocked() (gas: 43511)
Suite result: ok. 12 passed; 0 failed; 0 skipped; finished in 687.50ms (51.19ms CPU time)

Ran 9 tests for test/setup/SetupHarness.t.sol:ForkBaseSepoliaSetupTest
[PASS] test_CreationLeaksNoHeirs() (gas: 845644)
[PASS] test_RefusesDirectCall() (gas: 40569)
[PASS] test_RefusesDuplicateModule() (gas: 302752)
[PASS] test_RefusesModuleThatIsNotAContract() (gas: 301953)
[PASS] test_RefusesZeroCommitment() (gas: 266982)
[PASS] test_Sequence1_EoaTwoOfThree() (gas: 473272)
[PASS] test_Sequence2_EoaOneOfOne() (gas: 396501)
[PASS] test_Sequence3_PasskeySafeExecutesUserOperation() (gas: 1083054)
[PASS] test_Sequence3_PasskeyWith4337() (gas: 552209)
Suite result: ok. 9 passed; 0 failed; 0 skipped; finished in 818.26ms (28.17ms CPU time)

Ran 9 tests for test/setup/SetupHarness.t.sol:ForkRhTestnetSetupTest
[PASS] test_CreationLeaksNoHeirs() (gas: 845644)
[PASS] test_RefusesDirectCall() (gas: 40569)
[PASS] test_RefusesDuplicateModule() (gas: 302752)
[PASS] test_RefusesModuleThatIsNotAContract() (gas: 301953)
[PASS] test_RefusesZeroCommitment() (gas: 266982)
[PASS] test_Sequence1_EoaTwoOfThree() (gas: 473272)
[PASS] test_Sequence2_EoaOneOfOne() (gas: 396501)
[PASS] test_Sequence3_PasskeySafeExecutesUserOperation() (gas: 1079235)
[PASS] test_Sequence3_PasskeyWith4337() (gas: 552209)
Suite result: ok. 9 passed; 0 failed; 0 skipped; finished in 8.72s (17.07s CPU time)

Ran 12 tests for test/harness/ForkHarness.t.sol:ForkRhTestnetHarnessTest
[PASS] test_CanonicalSafeSetMatchesSafeDeployments() (gas: 189974)
[PASS] test_CreateSafe2of3() (gas: 392290)
[PASS] test_ExecTransactionRevertsBelowThreshold() (gas: 399761)
[PASS] test_ExecTransactionRevertsForNonOwnerSigner() (gas: 411459)
[PASS] test_ExecTransactionWithThresholdSignatures() (gas: 445139)
[PASS] test_MultiSendCallOnlyBatch() (gas: 524112)
[PASS] test_OnchainFixturesMatch() (gas: 166369)
[PASS] test_PasskeySignerAcceptsWebAuthnAssertion() (gas: 1249677)
[PASS] test_PasskeySignerAddressIsDeterministic() (gas: 122688)
[PASS] test_Safe4337UserOperation() (gas: 532589)
[PASS] test_SafeVersionIs150() (gas: 14712)
[PASS] test_SingletonIsLocked() (gas: 43511)
Suite result: ok. 12 passed; 0 failed; 0 skipped; finished in 9.26s (47.11s CPU time)

Ran 8 test suites in 9.26s (19.58s CPU time): 77 tests passed, 0 failed, 0 skipped (77 total tests)
forge build
No files changed, compilation skipped
warning[calls-loop]: external call inside a loop
   ╭▸ src/HeirModuleSetup.sol:36:13
   │
36 │             ISafeModules(address(this)).enableModule(otherModules[i]);
   │             ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
   │
   ╰ help: https://getfoundry.sh/forge/linting/calls-loop

python3 script/check-opcodes.py --self-test
check-opcodes self-test: ok
python3 script/check-opcodes.py out
check-opcodes: 6 bytecode objects from src/ scanned, 0 banned opcodes
script/fixtures/extract-safe.sh
wrote test/fixtures/safe-1.5.0/manifest.json and 12 initcode files
git diff --exit-code -- test/fixtures/safe-1.5.0
script/attest.sh --self-test
self-test ok: true manifests pass; wrong address and wrong codeHash both rejected
script/attest.sh
## Bytecode attestation

safe-deployments commit: 9884ff9a5d533f8676d032a6cc34100cfa80deb9, npm: @safe-global/safe-smart-account@1.5.0

### Offline: fixture initcode -> canonical CREATE2 address

| contract | canonical address | result |
|---|---|---|
| Safe | `0xFf51A5898e281Db6DfC7855790607438dF2ca44b` | ok |
| SafeL2 | `0xEdd160fEBBD92E350D4D398fb636302fccd67C7e` | ok |
| SafeProxyFactory | `0x14F2982D601c9458F93bd70B218933A6f8165e7b` | ok |
| CompatibilityFallbackHandler | `0x3EfCBb83A4A7AfcB4F68D501E2c2203a38be77f4` | ok |
| ExtensibleFallbackHandler | `0x85a8ca358D388530ad0fB95D0cb89Dd44Fc242c3` | ok |
| TokenCallbackHandler | `0x54e86d004d71a8D2112ec75FaCE57D730b0433F3` | ok |
| MultiSend | `0x218543288004CD07832472D464648173c77D7eB7` | ok |
| MultiSendCallOnly | `0xA83c336B20401Af773B6219BA5027174338D1836` | ok |
| SignMessageLib | `0x4FfeF8222648872B3dE295Ba1e49110E61f5b5aa` | ok |
| CreateCall | `0x2Ef5ECfbea521449E4De05EDB1ce63B75eDA90B4` | ok |
| SafeToL2Setup | `0x900C7589200010D6C6eCaaE5B06EBe653bc2D82a` | ok |
| SimulateTxAccessor | `0x07EfA797c55B5DdE3698d876b277aBb6B893654C` | ok |

### Online: keccak256(code) at canonical addresses

| contract | 1 | 8453 | 84532 | 4663 | 46630 |
|---|---|---|---|---|---|
| Safe | ok | ok | ok | ok | ok |
| SafeL2 | ok | ok | ok | ok | ok |
| SafeProxyFactory | ok | ok | ok | ok | ok |
| CompatibilityFallbackHandler | ok | ok | ok | ok | ok |
| ExtensibleFallbackHandler | ok | ok | ok | ok | ok |
| TokenCallbackHandler | ok | ok | ok | ok | ok |
| MultiSend | ok | ok | ok | ok | ok |
| MultiSendCallOnly | ok | ok | ok | ok | ok |
| SignMessageLib | ok | ok | ok | ok | ok |
| CreateCall | ok | ok | ok | ok | ok |
| SafeToL2Setup | ok | ok | ok | ok | ok |
| SimulateTxAccessor | ok | ok | ok | ok | ok |
| SafeSingletonFactory | ok | ok | ok | ok | ok |
| EntryPointV07 | ok | ok | ok | ok | ok |
| SenderCreatorV07 | ok | ok | ok | ok | ok |
| Safe4337Module | ok | ok | ok | ok | ok |
| SafeModuleSetup | ok | ok | ok | ok | ok |
| SafeWebAuthnSignerFactory | ok | ok | ok | ok | ok |
| SafeWebAuthnSignerSingleton | ok | ok | ok | ok | ok |
| SafeWebAuthnSharedSigner | ok | ok | ok | ok | ok |
| DaimoP256Verifier | ok | ok | ok | ok | ok |

Module codehash: no module yet (PR-3a/3b add HeirModuleSetup and HeirReleaseModule here).

attestation: PASS
```
