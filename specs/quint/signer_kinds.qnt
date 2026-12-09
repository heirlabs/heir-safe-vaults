// signer_kinds.qnt: abstract signature kinds accepted by Safe v1.5.0 (tag v1.5.0, commit dc437e8).
// Model-only. Maps to Safe.sol:276 checkSignatures(address executor, bytes32, bytes) and
// Safe.sol:287 checkNSignatures (v == 0 contract signature, v == 1 approved hash,
// v > 30 eth_sign, otherwise ECDSA), and Safe.sol:380 approveHash.
// Abstraction: a signature is (signer, kind). Hashes are small integers. "forged" stands for any
// signature that does not recover to the claimed owner (GS026). Safe reads exactly
// `threshold` signatures, so the model checks exactly `threshold` distinct signers.
module signer_kinds {
  pure val ZERO = "0x0"          // address(0)
  pure val SENTINEL = "0x1"      // SENTINEL_OWNERS

  // ecdsa: v in {27,28}; ethsign: v > 30; approved: v == 1;
  // c1271_*: v == 0 with an EIP-1271 owner whose isValidSignature returns the magic value,
  // reverts, or burns all gas; forged: recovers to some other address.
  pure val KINDS = Set("ecdsa", "ethsign", "approved", "c1271_valid", "c1271_revert", "c1271_gasburn", "forged")

  // Did the signer really consent to hash h? (ground truth, independent of how Safe checks it)
  pure def consented(s: str, kind: str, h: int, approved: Set[(str, int)]): bool =
    if (kind == "ecdsa" or kind == "ethsign" or kind == "c1271_valid") true
    else if (kind == "approved") approved.contains((s, h))
    else false

  // Does Safe accept this one signature? Safe.sol:328: an approved-hash signature passes when
  // executor == signer, even without a prior approveHash. That is the "caller-owner lowers the
  // count by one" warning at Safe.sol:349.
  pure def accepted(s: str, kind: str, h: int, approved: Set[(str, int)], executor: str): bool =
    if (kind == "ecdsa" or kind == "ethsign" or kind == "c1271_valid") true
    else if (kind == "approved") executor == s or approved.contains((s, h))
    else false  // forged -> GS026; c1271_revert / c1271_gasburn -> the whole check reverts

  // A signature bundle maps every address of a fixed domain to a kind, or to "none" when that
  // address did not sign. Counting folds over the fixed domain (cheap for Apalache).
  pure def countSigned(dom: Set[str], sigs: str -> str): int =
    dom.fold(0, (acc, s) => if (sigs.get(s) != "none") acc + 1 else acc)

  // checkSignatures(executor, h, sigs) succeeds. Safe reads the first `threshold` signatures; the
  // model accepts a bundle of at least `threshold` signatures only when every one of them is
  // accepted (a bundle Safe accepts with ignored trailing junk is the same as its trimmed prefix).
  pure def checkSignatures(dom: Set[str], owners: Set[str], threshold: int, h: int, sigs: str -> str,
                           approved: Set[(str, int)], executor: str): bool = and {
    countSigned(dom, sigs) >= threshold,
    dom.forall(s => sigs.get(s) == "none" or and {
      owners.contains(s), s != ZERO, s != SENTINEL,   // GS026
      accepted(s, sigs.get(s), h, approved, executor),
    }),
  }

  // Number of signers in the bundle that really consented.
  pure def consentCount(dom: Set[str], h: int, sigs: str -> str, approved: Set[(str, int)]): int =
    dom.fold(0, (acc, s) => if (sigs.get(s) != "none" and consented(s, sigs.get(s), h, approved)) acc + 1 else acc)
}
