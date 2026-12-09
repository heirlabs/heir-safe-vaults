#!/usr/bin/env bash
# SPDX-License-Identifier: LGPL-3.0-only
# Rebuild test/fixtures/onchain from deployed runtime code, for contracts whose published build does not
# reproduce the canonical address (Safe4337Module 0.3.0, passkey 0.2.1, EntryPoint v0.7) and for the
# Safe Singleton Factory that local tests use to CREATE2 the Safe 1.5.0 set.
#
# RPC URLs come from the environment only (RPC_1, RPC_8453, RPC_84532, RPC_4663, RPC_46630); nothing
# about them is written to disk. In rebuild mode the code must be byte-identical on every chain given.
#
# Licences: LGPL-3.0-only and MIT runtime code is committed under runtime/. EntryPoint v0.7 and its
# SenderCreator are GPL-3.0; their bytecode is NOT committed (no licence decision taken for this repo).
# The manifest pins their codeHash; `--fetch-uncommitted` downloads them into runtime-uncommitted/
# (gitignored) and refuses any code whose hash differs. CI and the Studio run that before forge test.
#
# Usage: fetch-onchain.sh               rebuild manifest and committed runtime files
#        fetch-onchain.sh --fetch-uncommitted
set -euo pipefail
cd "$(dirname "$0")/../.."
OUT="test/fixtures/onchain"
CHAINS="1 8453 84532 4663 46630"

first_rpc() {
  for c in $CHAINS; do var="RPC_$c"; [ -n "${!var:-}" ] && { echo "${!var}"; return; }; done
  echo "set at least one of RPC_1 RPC_8453 RPC_84532 RPC_4663 RPC_46630" >&2; exit 1
}

if [ "${1:-}" = "--fetch-uncommitted" ]; then
  url="$(first_rpc)"
  mkdir -p "$OUT/runtime-uncommitted"
  n="$(jq '.contracts | length' "$OUT/manifest.json")"
  for i in $(seq 0 $((n - 1))); do
    [ "$(jq -r ".contracts[$i].committed" "$OUT/manifest.json")" = "false" ] || continue
    name="$(jq -r ".contracts[$i].name" "$OUT/manifest.json")"
    addr="$(jq -r ".contracts[$i].address" "$OUT/manifest.json")"
    want="$(jq -r ".contracts[$i].codeHash" "$OUT/manifest.json")"
    code="$(cast code "$addr" --rpc-url "$url")"
    [ "$(cast keccak "$code")" = "$want" ] || { echo "$name: codeHash mismatch, refusing" >&2; exit 1; }
    printf '%s\n' "$code" > "$OUT/$(jq -r ".contracts[$i].runtime" "$OUT/manifest.json")"
    echo "$name: fetched, codeHash ok"
  done
  exit 0
fi

# name|address|licence|source of truth for the address
CONTRACTS="
SafeSingletonFactory|0x914d7Fec6aaC8cd542e72Bca78B30650d45643d7|MIT|safe-global/safe-singleton-factory
EntryPointV07|0x0000000071727De22E5E9d8BAf0edAc6f37da032|GPL-3.0|eth-infinitism/account-abstraction v0.7.0
SenderCreatorV07|0xEFC2c1444eBCC4Db75e7613d20C6a62fF67A167C|GPL-3.0|created by EntryPoint v0.7 at nonce 1
Safe4337Module|0x75cf11467937ce3F2f357CE24ffc3DBF8fD5c226|LGPL-3.0-only|safe-modules-deployments safe-4337-module/v0.3.0
SafeModuleSetup|0x2dd68b007B46fBe91B9A7c3EDa5A7a1063cB5b47|LGPL-3.0-only|safe-modules-deployments safe-4337-module/v0.3.0
SafeWebAuthnSignerFactory|0x1d31F259eE307358a26dFb23EB365939E8641195|LGPL-3.0-only|safe-modules-deployments safe-passkey-module/v0.2.1
SafeWebAuthnSignerSingleton|0x4E27b51350e6c2083EE19011120F50DAfEc5CA50|LGPL-3.0-only|SafeWebAuthnSignerFactory.SINGLETON() on chain
SafeWebAuthnSharedSigner|0x94a4F6affBd8975951142c3999aEAB7ecee555c2|LGPL-3.0-only|safe-modules-deployments safe-passkey-module/v0.2.1
DaimoP256Verifier|0xc2b78104907F722DABAc4C69f826a522B2754De4|MIT|safe-modules-deployments safe-passkey-module/v0.2.1
"

mkdir -p "$OUT/runtime" "$OUT/runtime-uncommitted"
entries=()
while IFS='|' read -r name addr lic src; do
  [ -n "$name" ] || continue
  ref=""; refChain=""; seen=""
  for c in $CHAINS; do
    var="RPC_$c"; url="${!var:-}"
    [ -n "$url" ] || continue
    code="$(cast code "$addr" --rpc-url "$url")"
    [ "$code" != "0x" ] || { echo "$name: no code on chain $c" >&2; exit 1; }
    if [ -z "$ref" ]; then ref="$code"; refChain="$c"
    elif [ "$code" != "$ref" ]; then echo "$name: code on chain $c differs from chain $refChain" >&2; exit 1; fi
    seen="$seen $c"
  done
  [ -n "$ref" ] || first_rpc >/dev/null
  if [ "$lic" = "GPL-3.0" ]; then dir="runtime-uncommitted"; committed=false; else dir="runtime"; committed=true; fi
  printf '%s\n' "$ref" > "$OUT/$dir/$name.hex"
  entries+=("$(jq -n --arg n "$name" --arg a "$addr" --arg h "$(cast keccak "$ref")" --arg s "$src" \
    --arg l "$lic" --argjson c "$committed" --arg f "$dir/$name.hex" --arg chains "${seen# }" \
    '{name: $n, address: $a, codeHash: $h, licence: $l, committed: $c, runtime: $f, addressSource: $s,
      identicalOnChains: ($chains | split(" ") | map(tonumber))}')")
  echo "$name: identical on chains${seen}"
done <<<"$CONTRACTS"

printf '%s\n' "${entries[@]}" | jq -s '{
  note: "runtime code read from public chains; codeHash = keccak256(runtime). Local tests vm.etch these at their canonical addresses. Entries with committed=false (GPL-3.0) are fetched by --fetch-uncommitted and checked against codeHash.",
  contracts: .
}' > "$OUT/manifest.json"
