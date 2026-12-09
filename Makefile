# One entry point for every verification stage. CI and the Mac Studio run the same targets.
.PHONY: verify quint forge secrets

verify: quint forge

quint:
	@if [ -x specs/quint/verify.sh ]; then specs/quint/verify.sh; else echo "quint: no specs yet"; fi

# Placeholder until PR-2 adds the Foundry project.
forge:
	@if [ -f foundry.toml ]; then forge test -vvv; else echo "forge: no Solidity yet (PR-2)"; fi

secrets:
	gitleaks detect --no-banner --redact -v
