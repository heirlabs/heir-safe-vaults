# One entry point for every verification stage. CI and the Mac Studio run the same targets.
# Fork tests and online attestation read RPC_<chainid> from the environment; unset means skipped.
.PHONY: verify quint forge opcodes fmt fixtures fixtures-fetch attest attest-offline attest-selftest secrets

verify: quint fmt fixtures-fetch forge opcodes fixtures attest-selftest attest

quint:
	@if [ -x specs/quint/verify.sh ]; then specs/quint/verify.sh; else echo "quint: no specs on this branch"; fi

fmt:
	forge fmt --check

# Stage 6: local mode always; fork mode for each RPC_84532 / RPC_46630 that is set.
forge:
	forge test -vv

# Module bytecode must not use BLOBHASH or BLOBBASEFEE: unsupported on Robinhood Chain (4663, 46630).
opcodes:
	forge build
	python3 script/check-opcodes.py --self-test
	python3 script/check-opcodes.py out

# Fixtures must rebuild byte-for-byte from the pinned sources (npm integrity + safe-deployments commit).
fixtures:
	script/fixtures/extract-safe.sh
	git diff --exit-code -- test/fixtures/safe-1.5.0

# GPL-3.0 runtime fixtures (EntryPoint v0.7, SenderCreator) are not committed; fetch and hash-check them.
fixtures-fetch:
	@if [ -n "$$RPC_1$$RPC_8453$$RPC_84532$$RPC_4663$$RPC_46630" ]; then script/fixtures/fetch-onchain.sh --fetch-uncommitted; \
	else echo "fixtures-fetch: no RPC_<chainid> set; local 4337 tests will be skipped"; fi

# Stage 9.
attest:
	script/attest.sh

attest-offline:
	script/attest.sh --offline

attest-selftest:
	script/attest.sh --self-test

secrets:
	gitleaks git --no-banner --redact -v
