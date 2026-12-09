# Runbook (draft)

Nothing here is deployed. These entries describe what HEIR operations will do once a vault
exists. Copy shown to users says SI, never AI.

## Preimage lost while owners are alive: reconfigure
The heirs commitment can only be revealed with its preimage (heirs, heir threshold, salt). HEIR
keeps an encrypted copy and the owner can export one. If every copy is lost:
1. Tell the owners that release to the heirs is impossible until they reconfigure.
2. The app builds a new preimage with the same or updated heirs and a **new** random 32-byte salt.
3. The owners send `configure(newCommitment)` from the Safe itself: a Safe transaction, or a user
   operation through an enabled module such as the 4337 module. Signatures relayed by Route B
   cannot configure. This also counts as a check-in and clears any pending release.
4. HEIR stores the new encrypted preimage and offers the owner a new export.
Model test: `preimageLostReconfigureTest` and `preimageLostThenReconfiguredTest` in
`specs/quint/heir_release.qnt`. A Foundry test follows in PR-3b.

If the preimage is lost after the owners are gone, the vault cannot be released. App copy must
say so plainly at vault creation.

## Retention of old preimages
After a reconfigure, HEIR deletes the old preimage once the vault's life plus the 30-day finalize
window has passed. A preimage is never reused, and neither is its salt.

## Who sends startRelease
The sender of a transaction is public on chain. HEIR relays `startRelease` from its own account so
that no heir has to send it and link their address to the vault before release.
