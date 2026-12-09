#!/usr/bin/env bash
# SPDX-License-Identifier: LGPL-3.0-only
# Rebuild test/fixtures/safe-1.5.0 from pinned public sources. No keys, no RPC.
#   - creation bytecode: npm @safe-global/safe-smart-account@1.5.0 (the v1.5.0 tag's build artifacts),
#     tarball checked against the sha512 integrity pinned below before anything is read
#   - addresses and codeHashes: safe-global/safe-deployments at the commit pinned below
# Output is deterministic; CI re-runs it and fails on any diff (stage 7, fixtures job).
set -euo pipefail
cd "$(dirname "$0")/../.."

NPM_PKG="@safe-global/safe-smart-account@1.5.0"
NPM_INTEGRITY="sha512-VIMWxoeY/kNuZVsQVvAeOFKcQS3eojCXg0ecGnesBSLn5ypYshmBhVEEU5XiurJJGTs/MrcoLTbTxhs9W9GvdQ=="
DEPLOYMENTS_COMMIT="9884ff9a5d533f8676d032a6cc34100cfa80deb9"
OUT="test/fixtures/safe-1.5.0"

# name|artifact path in the npm package|safe-deployments asset file
CONTRACTS="
Safe|contracts/Safe.sol/Safe.json|safe.json
SafeL2|contracts/SafeL2.sol/SafeL2.json|safe_l2.json
SafeProxyFactory|contracts/proxies/SafeProxyFactory.sol/SafeProxyFactory.json|safe_proxy_factory.json
CompatibilityFallbackHandler|contracts/handler/CompatibilityFallbackHandler.sol/CompatibilityFallbackHandler.json|compatibility_fallback_handler.json
ExtensibleFallbackHandler|contracts/handler/ExtensibleFallbackHandler.sol/ExtensibleFallbackHandler.json|extensible_fallback_handler.json
TokenCallbackHandler|contracts/handler/TokenCallbackHandler.sol/TokenCallbackHandler.json|token_callback_handler.json
MultiSend|contracts/libraries/MultiSend.sol/MultiSend.json|multi_send.json
MultiSendCallOnly|contracts/libraries/MultiSendCallOnly.sol/MultiSendCallOnly.json|multi_send_call_only.json
SignMessageLib|contracts/libraries/SignMessageLib.sol/SignMessageLib.json|sign_message_lib.json
CreateCall|contracts/libraries/CreateCall.sol/CreateCall.json|create_call.json
SafeToL2Setup|contracts/libraries/SafeToL2Setup.sol/SafeToL2Setup.json|safe_to_l2_setup.json
SimulateTxAccessor|contracts/accessors/SimulateTxAccessor.sol/SimulateTxAccessor.json|simulate_tx_accessor.json
"

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
( cd "$tmp" && npm pack "$NPM_PKG" --silent >/dev/null )
tgz="$(ls "$tmp"/*.tgz)"
got="sha512-$(openssl dgst -sha512 -binary "$tgz" | openssl base64 -A)"
[ "$got" = "$NPM_INTEGRITY" ] || { echo "npm tarball integrity mismatch: $got" >&2; exit 1; }
tar xzf "$tgz" -C "$tmp"

mkdir -p "$OUT/initcode"
entries=()
while IFS='|' read -r name artifact asset; do
  [ -n "$name" ] || continue
  jq -r '.bytecode' "$tmp/package/build/artifacts/$artifact" > "$OUT/initcode/$name.hex"
  dep="$(curl -fsSL "https://raw.githubusercontent.com/safe-global/safe-deployments/$DEPLOYMENTS_COMMIT/src/assets/v1.5.0/$asset")"
  [ "$(jq -r '.contractName' <<<"$dep")" = "$name" ] || { echo "asset $asset is not $name" >&2; exit 1; }
  addr="$(jq -r '.deployments.canonical.address' <<<"$dep")"
  hash="$(jq -r '.deployments.canonical.codeHash' <<<"$dep")"
  entries+=("$(jq -n --arg n "$name" --arg a "$addr" --arg h "$hash" --arg f "initcode/$name.hex" \
    '{name: $n, address: $a, codeHash: $h, initcode: $f}')")
done <<<"$CONTRACTS"

printf '%s\n' "${entries[@]}" | jq -s --arg pkg "$NPM_PKG" --arg integ "$NPM_INTEGRITY" --arg dc "$DEPLOYMENTS_COMMIT" '{
  source: { initcode: { npm: $pkg, integrity: $integ, note: "build artifacts of safe-smart-account tag v1.5.0 (commit dc437e8)" },
            addressesAndCodeHashes: { repo: "safe-global/safe-deployments", commit: $dc, path: "src/assets/v1.5.0" } },
  deployer: { name: "Safe Singleton Factory", address: "0x914d7Fec6aaC8cd542e72Bca78B30650d45643d7", salt: "0x0000000000000000000000000000000000000000000000000000000000000000" },
  contracts: .
}' > "$OUT/manifest.json"
echo "wrote $OUT/manifest.json and $(ls "$OUT/initcode" | wc -l | tr -d ' ') initcode files"
