#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-3.0-only
"""Fail if any contract compiled from src/ contains BLOBHASH (0x49) or BLOBBASEFEE (0x4a).

Robinhood Chain (4663 mainnet, 46630 testnet) is an Arbitrum Orbit chain and does not support them
(eth_call probes, 9 Dec 2026, see foundry.toml), so module bytecode that contains them would revert there.
The scan walks real opcodes and skips PUSH immediate data, so a 0x49 inside a constant is not a false hit.
Both creation and runtime bytecode are scanned. Usage: check-opcodes.py [out-dir]   |   check-opcodes.py --self-test
"""
import json
import pathlib
import sys
import tempfile

BANNED = {0x49: "BLOBHASH", 0x4A: "BLOBBASEFEE"}


def find(code: bytes):
    hits, i = [], 0
    while i < len(code):
        op = code[i]
        if op in BANNED:
            hits.append((i, BANNED[op]))
        i += 1 + (op - 0x5F if 0x60 <= op <= 0x7F else 0)  # PUSH1..PUSH32 carry 1..32 data bytes
    return hits


def hexcode(obj):
    """Bytes of an artifact's bytecode, b"" for an interface, None if it holds an unlinked library placeholder."""
    h = obj.get("object", "") if isinstance(obj, dict) else str(obj)
    h = h[2:] if h.startswith("0x") else h
    if "__$" in h:
        return None  # a placeholder is not hex: the code cannot be scanned, so the check must fail, not skip
    return bytes.fromhex(h) if h else b""


def self_test() -> int:
    assert find(bytes([0x5F, 0x49])) == [(1, "BLOBHASH")], "bare BLOBHASH not found"
    assert find(bytes([0x4A])) == [(0, "BLOBBASEFEE")], "bare BLOBBASEFEE not found"
    assert find(bytes([0x60, 0x49, 0x00])) == [], "PUSH1 0x49 data must not count"
    assert find(bytes([0x7F]) + bytes([0x4A] * 32) + bytes([0x49])) == [(33, "BLOBHASH")], "PUSH32 data skip"
    assert find(bytes.fromhex("6080604052")) == []
    assert hexcode({"object": "0x6080__$" + "ab" * 17 + "$__6040"}) is None, "unlinked placeholder not detected"
    with tempfile.TemporaryDirectory() as d:
        art = pathlib.Path(d) / "X.sol"
        art.mkdir()
        meta = {"settings": {"compilationTarget": {"src/X.sol": "X"}}}
        clean = {"metadata": meta, "bytecode": {"object": "0x6080604052"}, "deployedBytecode": {"object": "0x6080"}}
        (art / "X.json").write_text(json.dumps(clean))
        assert scan(pathlib.Path(d)) == 0, "clean artifact must pass"
        clean["deployedBytecode"] = {"object": "0x6080__$" + "ab" * 17 + "$__6040"}
        (art / "X.json").write_text(json.dumps(clean))
        assert scan(pathlib.Path(d)) == 1, "an unlinked object must fail"
        clean["deployedBytecode"] = {"object": "0x6080" + "49"}
        (art / "X.json").write_text(json.dumps(clean))
        assert scan(pathlib.Path(d)) == 1, "BLOBHASH must fail"
    print("check-opcodes self-test: ok")
    return 0


def main() -> int:
    if len(sys.argv) > 1 and sys.argv[1] == "--self-test":
        return self_test()
    return scan(pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "out"))


def scan(out: pathlib.Path) -> int:
    scanned, bad = 0, 0
    for art in sorted(out.glob("*/*.json")):
        try:
            j = json.loads(art.read_text())
            targets = j["metadata"]["settings"]["compilationTarget"]
        except (ValueError, KeyError, TypeError):
            continue
        src = next(iter(targets), "")
        if not src.startswith("src/"):
            continue
        for kind, key in (("creation", "bytecode"), ("runtime", "deployedBytecode")):
            code = hexcode(j.get(key, {}))
            if code is None:
                bad += 1
                print(f"FAIL {src}:{art.stem} {kind} bytecode has an unlinked library placeholder and cannot be scanned")
                continue
            if not code:
                continue
            scanned += 1
            for off, name in find(code):
                bad += 1
                print(f"FAIL {src}:{art.stem} {kind} bytecode has {name} at offset {off}")
    if scanned == 0:
        print("FAIL: no bytecode from src/ was found; run `forge build` first")
        return 1
    print(f"check-opcodes: {scanned} bytecode objects from src/ scanned, {bad} problems (banned opcodes or unlinked objects)")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
