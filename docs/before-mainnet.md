# Before mainnet: data-protection checklist

Source: Lex (HEIR data-protection lead), ruling on F7, 9 Dec 2026. Every item must be done and
signed off before any mainnet step. Each mainnet step also needs Logan's own explicit approval.

- [ ] DPIA (data protection impact assessment) for heir wallet addresses, the encrypted preimage
      store and the release notifications.
- [ ] ROPA entry (record of processing activities) for vault heirs.
- [ ] Privacy-notice line covering heir addresses, the commitment on chain and the preimage copy
      HEIR keeps.
- [ ] Art. 14 GDPR notice to heirs (their data is collected from the owner, not from them).
- [ ] Counsel's opinion on the controller split between HEIR and the vault owner.

Design rules already fixed by the ruling (build spec 2.4):
- Heirs are committed as `keccak256(abi.encode(heirs, heirThreshold, salt))` with a fresh random
  32-byte salt on every configure. The salt is mandatory.
- No heir address appears in any event or calldata before the finalize call.
- `Released` carries no heirs.
- Test fixtures use test addresses only (anvil defaults or `makeAddr`).
