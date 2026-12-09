#!/usr/bin/env bash
# SPDX-License-Identifier: LGPL-3.0-only
# Stage 9, bytecode attestation (build spec v2.1 section 5; N6).
#   offline: each Safe 1.5.0 fixture's initcode CREATE2s (Singleton Factory, salt 0) to its canonical address
#   online:  on every chain whose RPC_<chainid> is set, keccak256(code) at each canonical address equals the
#            pinned codeHash (Safe set: safe-deployments; others: test/fixtures/onchain, read on all 5 chains)
#   module:  none yet; HeirReleaseModule and HeirModuleSetup codehashes join this table in PR-3a/3b.
# RPC URLs come from the environment only and are never printed. Read-only: eth_getCode, nothing is sent.
# Usage: script/attest.sh [--offline] [--self-test]     ATTEST_REQUIRE=1 fails when any chain is unset.
set -euo pipefail
cd "$(dirname "$0")/.."
SAFE_MANIFEST="${SAFE_MANIFEST:-test/fixtures/safe-1.5.0/manifest.json}"
ONCHAIN_MANIFEST="${ONCHAIN_MANIFEST:-test/fixtures/onchain/manifest.json}"
CHAINS="1 8453 84532 4663 46630"
FACTORY="0x914d7Fec6aaC8cd542e72Bca78B30650d45643d7"
offline=0

if [ "${1:-}" = "--self-test" ]; then
  # The attestation must fail on a wrong hash and on a wrong address; otherwise it proves nothing.
  t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
  # First the true manifests must pass, or a broken check would "reject" everything and look fine.
  "$0" --offline >/dev/null 2>&1 || { echo "self-test FAILED: true manifest rejected offline"; exit 1; }
  jq '.contracts[0].address = "0x0000000000000000000000000000000000000001"' "$SAFE_MANIFEST" > "$t/addr.json"
  if SAFE_MANIFEST="$t/addr.json" "$0" --offline >/dev/null 2>&1; then echo "self-test FAILED: wrong address accepted"; exit 1; fi
  if [ -n "${RPC_84532:-}" ]; then
    env -u RPC_1 -u RPC_8453 -u RPC_4663 -u RPC_46630 "$0" >/dev/null 2>&1 \
      || { echo "self-test FAILED: true manifest rejected on 84532"; exit 1; }
    jq '.contracts[1].codeHash = "0x00000000000000000000000000000000000000000000000000000000000000ff"' "$SAFE_MANIFEST" > "$t/hash.json"
    if env -u RPC_1 -u RPC_8453 -u RPC_4663 -u RPC_46630 SAFE_MANIFEST="$t/hash.json" "$0" >/dev/null 2>&1; then
      echo "self-test FAILED: wrong codeHash accepted"; exit 1
    fi
    echo "self-test ok: true manifests pass; wrong address and wrong codeHash both rejected"
  else
    echo "self-test ok: true manifest passes offline; wrong address rejected (RPC_84532 unset, codeHash case skipped)"
  fi
  exit 0
fi
[ "${1:-}" = "--offline" ] && offline=1

fail=0
echo "## Bytecode attestation"
echo
echo "safe-deployments commit: $(jq -r '.source.addressesAndCodeHashes.commit' "$SAFE_MANIFEST"), npm: $(jq -r '.source.initcode.npm' "$SAFE_MANIFEST")"
echo
echo "### Offline: fixture initcode -> canonical CREATE2 address"
echo
echo "| contract | canonical address | result |"
echo "|---|---|---|"
n="$(jq '.contracts | length' "$SAFE_MANIFEST")"
dir="$(dirname "$SAFE_MANIFEST")"
for i in $(seq 0 $((n - 1))); do
  name="$(jq -r ".contracts[$i].name" "$SAFE_MANIFEST")"
  addr="$(jq -r ".contracts[$i].address" "$SAFE_MANIFEST")"
  file="$dir/$(jq -r ".contracts[$i].initcode" "$SAFE_MANIFEST")"
  ih="$(cast keccak "$(tr -d '[:space:]' < "$file")")"
  got="$(cast compute-address "$FACTORY" --salt 0x0000000000000000000000000000000000000000000000000000000000000000 \
    --init-code-hash "$ih" | awk '{print $NF}')"
  if [ "$(echo "$got" | tr 'A-F' 'a-f')" = "$(echo "$addr" | tr 'A-F' 'a-f')" ]; then r="ok"; else r="MISMATCH ($got)"; fail=1; fi
  echo "| $name | \`$addr\` | $r |"
done
echo

if [ "$offline" = 0 ]; then
  echo "### Online: keccak256(code) at canonical addresses"
  echo
  header="| contract |"; sep="|---|"
  for c in $CHAINS; do header="$header $c |"; sep="$sep---|"; done
  echo "$header"; echo "$sep"
  for m in "$SAFE_MANIFEST" "$ONCHAIN_MANIFEST"; do
    k="$(jq '.contracts | length' "$m")"
    for i in $(seq 0 $((k - 1))); do
      name="$(jq -r ".contracts[$i].name" "$m")"
      addr="$(jq -r ".contracts[$i].address" "$m")"
      want="$(jq -r ".contracts[$i].codeHash" "$m")"
      row="| $name |"
      for c in $CHAINS; do
        var="RPC_$c"; url="${!var:-}"
        if [ -z "$url" ]; then
          row="$row skipped |"
          [ "${ATTEST_REQUIRE:-0}" = 1 ] && fail=1
          continue
        fi
        code="$(cast code "$addr" --rpc-url "$url" 2>/dev/null || echo ERR)"
        if [ "$code" = "ERR" ]; then row="$row rpc error |"; fail=1; continue; fi
        if [ "$code" = "0x" ]; then row="$row no code |"; fail=1; continue; fi
        if [ "$(cast keccak "$code")" = "$want" ]; then row="$row ok |"; else row="$row MISMATCH |"; fail=1; fi
      done
      echo "$row"
    done
  done
  echo
  echo "Module codehash: none yet; our own contracts have no deployment (PR-8 adds deploy scripts and their codehashes)."
fi
echo
if [ "$fail" = 0 ]; then echo "attestation: PASS"; else echo "attestation: FAIL"; exit 1; fi
