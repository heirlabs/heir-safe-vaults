// vault_lifecycle.qnt: the HEIR module over the life of one vault, including module migration
// (build spec v2.1 section 3, F11). Model-only, not a Solidity proof.
//
// migrateModule (plan 7.3, runbook): after a bad module is found, owners move the vault to a new module
// with ONE Safe tx (a threshold action, Route A):
//   cancelRelease on the old module if one is pending, disableModule(old), enableModule(new),
//   new.configure(commitment). The app always sends "disable" together with cancelRelease and "enable"
//   together with configure (assumption E1, not enforced on chain).
// Abstraction: the module is identified by its label, so the new module is the same logic with fresh
// state, and the old module is disabled. From the Safe's view this is a Route A configure that also
// replaces the module address, so it reuses `configure("safeTx", ..)` of heir_release. What the lifecycle
// adds is the check that nothing of the old generation survives: a release pending on the old module does
// not carry over, the new module starts a fresh cycle with fresh liveness, and the owner set and threshold
// are untouched. That the OLD module cannot act after being disabled is H4' in heir_release (start and
// finalize require the module enabled); that it is not re-enabled without configure is E1 (stale mutant).
module vault_lifecycle {
  const OC: Set[str]
  const OWNERS0: Set[str]
  const HEIRS_DOM: Set[str]
  const OTHER_MODULES: Set[str]
  const HMUT: str                 // "none" or a stored mutant (heir_mutants.txt, lifecycle_mutants.txt)

  import heir_release(OC = OC, OWNERS0 = OWNERS0, HEIRS_DOM = HEIRS_DOM, OTHER_MODULES = OTHER_MODULES,
                      HMUT = HMUT) as H from "./heir_release"

  type LC = { migrations: int, just: bool, pendingBefore: bool, ownersBefore: Set[str], thresholdBefore: int,
              nonceBefore: int }
  var lc: LC

  action init = all {
    H::init,
    lc' = { migrations: 0, just: false, pendingBefore: false, ownersBefore: Set(), thresholdBefore: 0, nonceBefore: 0 },
  }

  action migrateModule(approvals: int, p: H::Preimage): bool = all {
    H::hv.configured, not(H::hv.released), H::safeModules.contains(H::MOD),
    H::configure("safeTx", approvals, "", p, false),
    lc' = { migrations: lc.migrations + 1, just: true, pendingBefore: H::pending, ownersBefore: H::safeOwners,
            thresholdBefore: H::safeThreshold, nonceBefore: H::safeNonce },
  }

  action step = {
    nondet approvals = 0.to(3).oneOf()
    nondet hs = H::HEIRS_DOM.powerset().oneOf()
    nondet ht = 1.to(2).oneOf()
    nondet salt = Set(1, 2, 3, 4).oneOf()
    any {
      all { H::stepV, lc' = { ...lc, just: false } },
      migrateModule(approvals, { heirs: hs, ht: ht, salt: salt }),
    }
  }

  // L1 a migration is a Route A check-in that replaces the module: fresh cycle, fresh liveness, the old
  // module's pending release gone, owners and threshold unchanged, exactly one Safe tx (nonce + 1).
  val L1_migrationIsFresh = lc.just implies and {
    H::hv.configured, not(H::hv.released), H::hv.releaseAt == 0, H::hv.lastCheckIn == H::now,
    H::safeOwners == lc.ownersBefore, H::safeThreshold == lc.thresholdBefore,
    H::safeNonce == lc.nonceBefore + 1, H::safeModules.contains(H::MOD),
  }
  // L2 a release pending on the old module does not carry over.
  val L2_oldPendingDoesNotCarryOver = (lc.just and lc.pendingBefore) implies H::hv.releaseAt == 0
  // L3 every heir_release invariant (H1-H15, T1, T3, S*) holds in every state, with migrations included.
  val L3_allModuleInvariants = H::allInvariants
  val allInvariants = L1_migrationIsFresh and L2_oldPendingDoesNotCarryOver and L3_allModuleInvariants

  // Witness: a migration with a pending release is reachable (must be violated).
  val W_neverMigratesPending = not(lc.just and lc.pendingBefore)

  pure val NOLC: LC = { migrations: 0, just: false, pendingBefore: false, ownersBefore: Set(), thresholdBefore: 0, nonceBefore: 0 }
  action vaultL: bool = all { H::vault2of3, lc' = NOLC }
  action tickL(dt: int): bool = all { H::tick(dt), lc' = NOLC }
  action startL: bool = all { H::startRelease, lc' = NOLC }
  // Migration during a pending release: the pending release is gone, liveness restarts, owners untouched.
  run migratePendingReleaseTest =
    vaultL.then(tickL(H::INACTIVITY)).then(startL)
      .then(migrateModule(2, { heirs: Set("h1"), ht: 1, salt: 2 }))
      .expect(lc.just and lc.pendingBefore and H::hv.releaseAt == 0 and H::hv.lastCheckIn == H::INACTIVITY
              and allInvariants)
  // After migration, a release needs a full new 194 days from the migration, and finalizes to the NEW heirs.
  run migrateThenReleaseNewHeirsTest =
    vaultL.then(tickL(H::INACTIVITY)).then(startL)
      .then(migrateModule(2, { heirs: Set("h1"), ht: 1, salt: 2 }))
      .then(tickL(H::INACTIVITY)).then(startL).then(tickL(H::DELAY))
      .then(all { H::finalizeRelease({ heirs: Set("h1"), ht: 1, salt: 2 }), lc' = NOLC })
      .expect(H::hv.released and H::safeOwners == Set("h1") and allInvariants)
  // Migration with the old commitment's preimage fails to finalize afterwards (the commitment was replaced).
  run oldPreimageDeadAfterMigrationTest =
    vaultL.then(tickL(H::INACTIVITY)).then(startL)
      .then(migrateModule(2, { heirs: Set("h1"), ht: 1, salt: 2 }))
      .then(tickL(H::INACTIVITY)).then(startL).then(tickL(H::DELAY))
      .then(all { H::finalizeRelease(H::P1), lc' = NOLC })
      .fail()
}
