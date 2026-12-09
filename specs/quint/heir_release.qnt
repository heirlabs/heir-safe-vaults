// heir_release.qnt: HEIR release module on one Safe v1.5.0 (build spec v2.1, sections 0, 2, 3).
// Model-only, not a Solidity proof.
//
// Commit-reveal (Lex ruling on F7, 9 Dec 2026): the module stores only
//   commitment = keccak256(abi.encode(heirs, heirThreshold, salt))
// with a fresh random 32-byte salt on every configure. Heirs appear in no event and in no calldata
// before the finalize call, which reveals the preimage. `Released` carries no heirs.
// Hash abstraction: keccak256 is modelled as injective, so the model keeps the preimage
// (`hv.commit`) only to decide "does this reveal match"; no other definition reads it, and the
// privacy invariants (H12) are about what the module emits, which is what an observer sees.
//
// Safe actions the module cannot see (B6) come from safe_core.qnt and leave module state as is:
// Safe txs, module-path owner and threshold changes (no nonce bump), disable/enable module,
// setGuard, setModuleGuard. App rule (assumption E1, not enforced on chain): enableModule(HEIR)
// is always sent in the same MultiSend as configure; mutant stale_pending_reenable breaks it.
module heir_release {
  import signer_kinds.* from "./signer_kinds"

  const OC: Set[str]          // every owner-able label (initial owners and heirs); test labels only
  const OWNERS0: Set[str]     // labels the initial owners are drawn from
  const HEIRS_DOM: Set[str]   // labels heirs are drawn from (may overlap owners, may be invalid)
  const OTHER_MODULES: Set[str]
  const HMUT: str             // "none" or a stored mutant (see heir_mutants.txt)

  import safe_core(OWNER_CANDIDATES = OC, MODULE_CANDIDATES = OTHER_MODULES.union(Set("heirModule")),
                   MUT = "none", ACTIONS = "all") as C from "./safe_core"

  pure val MOD = "heirModule"
  pure val DAY = 86400
  pure val INACTIVITY = 180 * DAY
  pure val DELAY = 14 * DAY
  pure val COOLDOWN = 14 * DAY
  pure val WINDOW = 30 * DAY
  pure val MAX_DEADLINE = 7 * DAY
  pure val MAX_SOLO = 3
  pure val MAX_HEIRS = 3            // spec: 10; model bound 3
  pure val MAX_OWNERS = 5           // spec: 32; model bound 5 (one above the 4 initial owners)
  pure val SALTS = Set(1, 2, 3, 4)  // abstract 32-byte salts; 0 = none
  // Boundary time grid (build spec 3): {1s, 14d-1s, 14d, 14d+1s, 30d, 180d-1s, 180d, 194d-1s, 194d, 194d+1s}
  pure val GRID = Set(1, DELAY - 1, DELAY, DELAY + 1, WINDOW, INACTIVITY - 1, INACTIVITY,
                      INACTIVITY + DELAY - 1, INACTIVITY + DELAY, INACTIVITY + DELAY + 1)

  type Preimage = { heirs: Set[str], ht: int, salt: int }
  type HV = {
    configured: bool, released: bool, commit: Preimage,
    lastCheckIn: int, releaseAt: int, startAllowedAt: int, cycle: int, soloCancels: int,
    soloUsed: Set[(int, str)], ownersSnap: Set[str], thresholdSnap: int, seenNonce: int,
    checkInNonce: int, cancelNonce: int,
  }
  // Ghost bookkeeping for invariants (no Solidity counterpart).
  type G = {
    act: str, cause: str, prevNow: int, prevLastCheckIn: int,
    startCheckIn: int, activitySinceStart: bool, startOwners: Set[str], startThreshold: int, lastSoloCancelAt: int,
    usedSalts: Set[int], saltReused: bool, heirLeak: bool, releasedEventHeirs: bool,
    usedDigests: Set[(str, int)], replayed: bool, deadlineOk: bool,
    rbConsent: int, rbThreshold: int, doubleSolo: bool, t1Solo: bool,
    fin: { releaseAt: int, startCheckIn: int, activity: bool, netChange: bool, heirs: Set[str], ht: int,
           preimageMatch: bool, onlyOwnerSelectors: bool },
    modEnabledAtAct: bool, startAllowedOk: bool, cfgPath: str,
  }

  var hv: HV
  var now: int
  var g: G
  var preimageKnown: bool     // HEIR's encrypted copy or the owner's export is available

  pure val NOPRE: Preimage = { heirs: Set(), ht: 0, salt: 0 }
  pure val NOFIN = { releaseAt: 0, startCheckIn: 0, activity: false, netChange: false, heirs: Set(), ht: 0,
                     preimageMatch: true, onlyOwnerSelectors: true }

  // Reserved addresses that can never be heirs (spec 2.4; Solidity reason codes ZERO_OR_SENTINEL, IS_SAFE, IS_MODULE).
  pure val RESERVED = Set(ZERO, SENTINEL, "safe", MOD)
  // Model domain of heirs: the instance's addresses plus the reserved ones, so a commitment naming a reserved
  // address reaches the clause below (review N1: with `subseteq(OC)` alone that clause was dead code).
  def heirsInDomain(p: Preimage): bool = p.heirs.subseteq(OC.union(RESERVED))
  def validHeirs(p: Preimage): bool = and {
    p.heirs != Set(), C::countIn(p.heirs) <= MAX_HEIRS, heirsInDomain(p),
    // mutant zero_heir_clause_dropped removes this clause; it is live now, so the mutant is detectable
    HMUT == "zero_heir_clause_dropped" or p.heirs.forall(h => not(RESERVED.contains(h))),
    p.ht >= 1, p.ht <= C::countIn(p.heirs),
  }
  def pending: bool = hv.releaseAt != 0 and now <= hv.releaseAt + WINDOW
  // Read-only views of the Safe state for vault_lifecycle.qnt (the alias C is not visible outside this module).
  def safeOwners: Set[str] = C::owners
  def safeThreshold: int = C::threshold
  def safeNonce: int = C::nonce
  def safeModules: Set[str] = C::modules
  def ownerCount: int = C::countIn(C::owners)

  // _thresholdCheckIn (build spec 2.1). nextNonce, nextOwners, nextThreshold: the Safe state after
  // this step (a Route A Safe tx bumps the nonce in the same step).
  def checkedIn(nextNonce: int, nextOwners: Set[str], nextThreshold: int): HV =
    { ...hv, lastCheckIn: now, cycle: hv.cycle + 1, soloCancels: 0, releaseAt: 0, startAllowedAt: 0,
      ownersSnap: nextOwners, thresholdSnap: nextThreshold, seenNonce: nextNonce }
  def gCheckIn(cause: str): G =
    { ...g, act: cause, cause: cause, prevNow: now, prevLastCheckIn: hv.lastCheckIn,
      lastSoloCancelAt: -1, activitySinceStart: true }
  def gStep(a: str): G = { ...g, act: a, cause: "", prevNow: now, prevLastCheckIn: hv.lastCheckIn }

  // _sync: activity since the module last looked (B3).
  def activity: bool =
    if (HMUT == "no_sync") false
    else if (HMUT == "nonce_only_sync") C::nonce != hv.seenNonce
    else if (HMUT == "count_only_sync")
      C::nonce != hv.seenNonce or C::countIn(C::owners) != C::countIn(hv.ownersSnap) or C::threshold != hv.thresholdSnap
    else C::nonce != hv.seenNonce or C::owners != hv.ownersSnap or C::threshold != hv.thresholdSnap

  action timeSame: bool = now' = now

  // ---------------- Vault creation (HeirModuleSetup, B5) ----------------
  action initVault(os: Set[str], t: int, extra: Set[str], p: Preimage): bool = all {
    C::initWith(os, t, extra.union(Set(MOD))),
    hv' = { configured: true, released: false, commit: p,
            lastCheckIn: 0, releaseAt: 0, startAllowedAt: 0, cycle: 1, soloCancels: 0,
            soloUsed: Set(), ownersSnap: os, thresholdSnap: t, seenNonce: 0,
            checkInNonce: 0, cancelNonce: 0 },
    now' = 0, preimageKnown' = true,
    g' = { act: "setup", cause: "setup", prevNow: 0, prevLastCheckIn: 0, startCheckIn: 0,
           activitySinceStart: false, startOwners: os, startThreshold: t, lastSoloCancelAt: -1,
           usedSalts: Set(p.salt), saltReused: false,
           heirLeak: false, releasedEventHeirs: false, usedDigests: Set(), replayed: false,
           deadlineOk: true, rbConsent: 0, rbThreshold: 0, doubleSolo: false, t1Solo: false,
           fin: NOFIN, modEnabledAtAct: true, startAllowedOk: true, cfgPath: "setup" },
  }

  action init = {
    nondet os = OWNERS0.powerset().oneOf()
    nondet t = 1.to(3).oneOf()
    nondet extra = OTHER_MODULES.powerset().oneOf()
    nondet hs = HEIRS_DOM.powerset().oneOf()
    nondet ht = 1.to(3).oneOf()
    nondet salt = SALTS.oneOf()
    initVault(os, t, extra, { heirs: hs, ht: ht, salt: salt })
  }

  // ---------------- Safe actions the module does not see ----------------
  def opTouchesHeirModule(op: C::Op): bool =
    (op.kind == "enableModule" or op.kind == "disableModule") and op.a == MOD
  def appRuleOk(op: C::Op): bool =
    HMUT == "stale_pending_reenable" or not(op.kind == "enableModule" and op.a == MOD)

  action safeTx(op: C::Op, approvals: int): bool = all {
    appRuleOk(op),
    C::execTransaction(op, approvals),
    hv' = hv, now' = now, preimageKnown' = preimageKnown,
    g' = { ...gStep("safeTx"), activitySinceStart: true },
  }
  action otherModuleTx(m: str, op: C::Op): bool = all {
    m != MOD, appRuleOk(op),
    C::execFromModule(m, op),
    hv' = hv, now' = now, preimageKnown' = preimageKnown,
    g' = { ...gStep("moduleTx"),
           // Owner and threshold changes are judged by NET change at finalize (H2, B2 ABA), not here.
           activitySinceStart: g.activitySinceStart or opTouchesHeirModule(op) },
  }
  action tick(dt: int): bool = all {
    dt > 0, C::coreUnchanged(C::lastPath), hv' = hv, now' = now + dt, preimageKnown' = preimageKnown,
    g' = gStep("tick"),
  }
  // The off-chain preimage copies are lost (HEIR's copy and the owner's export).
  action losePreimage: bool = all {
    preimageKnown, C::coreUnchanged(C::lastPath), hv' = hv, now' = now, preimageKnown' = false,
    g' = gStep("losePreimage"),
  }

  // ---------------- Module functions ----------------
  // configure(bytes32 commitment), called by the Safe: a Safe tx (Route A), another enabled module,
  // or (mutant) an outsider. Reconfigure and post-release configure use the same function.
  // `enable`: this configure is paired with enableModule(HEIR) in one MultiSend (app rule E1).
  action configure(path: str, approvals: int, m: str, p: Preimage, enable: bool): bool = all {
    p.salt != 0,
    HMUT == "salt_reused" or not(g.usedSalts.contains(p.salt)),
    C::moduleGuard == "none", ownerCount <= MAX_OWNERS,
    val op = if (enable) { kind: "enableModule", a: MOD, b: ZERO, t: 0 } else { kind: "noop", a: ZERO, b: ZERO, t: 0 }
    all {
      enable implies not(C::modules.contains(MOD)),
      not(enable) implies C::modules.contains(MOD),
      any {
        all { path == "safeTx", C::execTransaction(op, approvals),
              hv' = { ...checkedIn(C::nonce + 1, C::owners, C::threshold), configured: true, released: false, commit: p,
                      releaseAt: if (HMUT == "configure_keeps_pending") hv.releaseAt else 0 } },
        all { path == "module", m != MOD, C::modules.contains(m), C::execFromModule(m, op),
              hv' = { ...checkedIn(C::nonce, C::owners, C::threshold), configured: true, released: false, commit: p } },
        all { path == "outsider", HMUT == "configure_by_outsider", not(enable), C::coreUnchanged("outsider"),
              hv' = { ...checkedIn(C::nonce, C::owners, C::threshold), configured: true, released: false, commit: p } },
      },
    },
    now' = now, preimageKnown' = true,
    g' = { ...gCheckIn("configure"), cfgPath: path, usedSalts: g.usedSalts.union(Set(p.salt)),
           saltReused: g.saltReused or g.usedSalts.contains(p.salt),
           heirLeak: g.heirLeak or HMUT == "heirs_in_configured_event" },
  }

  // checkIn() Route A: a Safe tx, or any other enabled module (e.g. a 4337 user operation).
  action checkInRouteA(path: str, approvals: int, m: str): bool = all {
    hv.configured,
    val noop = { kind: "noop", a: ZERO, b: ZERO, t: 0 }
    any {
      all { path == "safeTx", C::execTransaction(noop, approvals), hv' = checkedIn(C::nonce + 1, C::owners, C::threshold) },
      all { path == "module", m != MOD, C::execFromModule(m, noop), hv' = checkedIn(C::nonce, C::owners, C::threshold) },
    },
    now' = now, preimageKnown' = preimageKnown, g' = gCheckIn("routeA"),
  }

  // checkInWithSignatures (Route B): anyone relays; executor is address(0).
  // Every guard of checkInWithSignatures, as one predicate (used by the action and by T3 below).
  def routeBGuards(sigs: str -> str, deadline: int, nonceUsed: int): bool = and {
    hv.configured,
    HMUT != "routeb_gated_by_module_guard" or C::moduleGuard == "none",
    val required = if (HMUT == "single_owner_checkin") C::threshold - 1 else C::threshold
    val sigOk = checkSignatures(C::sigDomain, C::owners, required, 0, sigs, C::approved, ZERO)
    val cap = if (HMUT == "deadline_beyond_cap") MAX_DEADLINE + 1 else MAX_DEADLINE
    and { sigOk, now <= deadline, deadline <= now + cap, nonceUsed == hv.checkInNonce },
  }
  action checkInRouteB(sigs: str -> str, deadline: int, nonceUsed: int): bool = all {
    routeBGuards(sigs, deadline, nonceUsed),
    all {
      C::coreUnchanged("routeB"),
      hv' = { ...checkedIn(C::nonce, C::owners, C::threshold),
              checkInNonce: if (HMUT == "replayed_checkin") hv.checkInNonce else hv.checkInNonce + 1 },
      g' = { ...gCheckIn("routeB"),
             rbConsent: consentCount(C::sigDomain, 0, sigs, C::approved), rbThreshold: C::threshold,
             usedDigests: g.usedDigests.union(Set(("checkIn", nonceUsed))),
             replayed: g.replayed or g.usedDigests.contains(("checkIn", nonceUsed)),
             deadlineOk: g.deadlineOk and deadline <= now + MAX_DEADLINE },
    },
    now' = now, preimageKnown' = preimageKnown,
  }

  // startRelease(safe): anyone. First _sync; on activity it is a check-in and nothing starts.
  action startRelease: bool = all {
    hv.configured, not(hv.released),
    if (activity) all {
      C::coreUnchanged("start"),
      hv' = checkedIn(C::nonce, C::owners, C::threshold), g' = gCheckIn("sync"),
    } else all {
      not(pending),
      now >= hv.lastCheckIn + INACTIVITY, now >= hv.startAllowedAt,
      C::modules.contains(MOD), C::moduleGuard == "none", ownerCount <= MAX_OWNERS,
      C::coreUnchanged("start"),
      hv' = { ...hv, releaseAt: now + DELAY, ownersSnap: C::owners, thresholdSnap: C::threshold },
      // ReleaseStarted(safe, releaseAt): no caller and no heirs (Lex ruling, point 3)
      g' = { ...gStep("start"), startCheckIn: hv.lastCheckIn, activitySinceStart: false,
             startOwners: C::owners, startThreshold: C::threshold,
             modEnabledAtAct: C::modules.contains(MOD), startAllowedOk: now >= hv.startAllowedAt,
             heirLeak: g.heirLeak or HMUT == "heirs_in_started_event" },
    },
    now' = now, preimageKnown' = preimageKnown,
  }

  // Shared cancel rules (cancelRelease and cancelReleaseWithSignature).
  // byThreshold: called by the Safe itself (a Safe tx), or threshold == 1.
  action cancelEffect(by: str, byThreshold: bool, coreStep: bool, nextNonce: int, gBase: G): bool = all {
    pending,
    val t1 = C::threshold == 1 and HMUT != "threshold1_cancel_solo"
    if (byThreshold or t1) all {
      coreStep,
      hv' = checkedIn(nextNonce, C::owners, C::threshold),
      g' = { ...gBase, act: "cancelThreshold", cause: "cancelThreshold", lastSoloCancelAt: -1, activitySinceStart: true },
    } else all {
      HMUT == "global_budget" or not(hv.soloUsed.contains((hv.cycle, by))),
      HMUT == "unlimited_solo" or hv.soloCancels < MAX_SOLO,
      coreStep,
      hv' = { ...hv, releaseAt: 0, soloCancels: hv.soloCancels + 1, startAllowedAt: now + COOLDOWN,
              soloUsed: hv.soloUsed.union(Set((hv.cycle, by))),
              lastCheckIn: if (HMUT == "solo_cancel_resets_liveness") now else hv.lastCheckIn },
      g' = { ...gBase, act: "cancelSolo", cause: if (HMUT == "solo_cancel_resets_liveness") "cancelSolo" else "",
             lastSoloCancelAt: now, doubleSolo: gBase.doubleSolo or hv.soloUsed.contains((hv.cycle, by)),
             t1Solo: gBase.t1Solo or C::threshold == 1 },
    },
  }

  // cancelRelease(safe): the Safe (a Safe tx) or a current owner (isOwner at call time).
  action cancelBySafe(approvals: int): bool = all {
    cancelEffect("safe", true, C::execTransaction({ kind: "noop", a: ZERO, b: ZERO, t: 0 }, approvals), C::nonce + 1, gStep("cancel")),
    now' = now, preimageKnown' = preimageKnown,
  }
  action cancelByOwner(o: str): bool = all {
    C::owners.contains(o),
    cancelEffect(o, false, C::coreUnchanged("cancel"), C::nonce, gStep("cancel")),
    now' = now, preimageKnown' = preimageKnown,
  }
  // cancelReleaseWithSignature (B1): EOA or EIP-1271 owner (passkey signer, nested Safe).
  action cancelSigned(o: str, kind: str, deadline: int, nonceUsed: int): bool = all {
    C::owners.contains(o),
    Set("ecdsa", "c1271_valid").contains(kind),   // 1271 revert / gas burn / forged: this call reverts
    now <= deadline, deadline <= now + MAX_DEADLINE,
    nonceUsed == hv.cancelNonce,
    val gb = { ...gStep("cancelSigned"),
               usedDigests: g.usedDigests.union(Set(("cancel", nonceUsed))),
               replayed: g.replayed or g.usedDigests.contains(("cancel", nonceUsed)) }
    all {
      pending,
      val t1 = C::threshold == 1 and HMUT != "threshold1_cancel_solo"
      if (t1) all {
        C::coreUnchanged("cancel"),
        hv' = { ...checkedIn(C::nonce, C::owners, C::threshold),
                cancelNonce: if (HMUT == "cancel_sig_replayed") hv.cancelNonce else hv.cancelNonce + 1 },
        g' = { ...gb, act: "cancelThreshold", cause: "cancelThreshold", lastSoloCancelAt: -1, activitySinceStart: true },
      } else all {
        HMUT == "global_budget" or not(hv.soloUsed.contains((hv.cycle, o))),
        HMUT == "unlimited_solo" or hv.soloCancels < MAX_SOLO,
        C::coreUnchanged("cancel"),
        hv' = { ...hv, releaseAt: 0, soloCancels: hv.soloCancels + 1, startAllowedAt: now + COOLDOWN,
                soloUsed: hv.soloUsed.union(Set((hv.cycle, o))),
                cancelNonce: if (HMUT == "cancel_sig_replayed") hv.cancelNonce else hv.cancelNonce + 1,
                lastCheckIn: if (HMUT == "solo_cancel_resets_liveness") now else hv.lastCheckIn },
        g' = { ...gb, act: "cancelSolo", cause: if (HMUT == "solo_cancel_resets_liveness") "cancelSolo" else "",
               lastSoloCancelAt: now, doubleSolo: gb.doubleSolo or hv.soloUsed.contains((hv.cycle, o)),
               t1Solo: gb.t1Solo or C::threshold == 1 },
      },
    },
    now' = now, preimageKnown' = preimageKnown,
  }

  // finalizeRelease(safe, heirs, heirThreshold, salt): anyone holding the preimage. First _sync.
  // Guards of the finalize branch that is not a check-in (everything but the _sync test).
  def finalizeGuards(p: Preimage): bool = and {
    hv.releaseAt != 0,
    if (HMUT == "finalize_before_194") now >= hv.releaseAt - 1 else now >= hv.releaseAt,
    HMUT == "finalize_after_window" or now <= hv.releaseAt + WINDOW,
    C::modules.contains(MOD), C::moduleGuard == "none", ownerCount <= MAX_OWNERS,
    // reveal: keccak256(abi.encode(heirs, heirThreshold, salt)) == commitment
    if (HMUT == "wrong_preimage") (p.heirs == hv.commit.heirs and p.ht == hv.commit.ht) else p == hv.commit,
    // mutant finalize_skips_heir_validation (T1): the swap would then revert on invalid heirs (finalize stuck)
    HMUT == "finalize_skips_heir_validation" or validHeirs(p),
  }
  action finalizeRelease(p: Preimage): bool = all {
    hv.configured, not(hv.released), preimageKnown,
    if (activity) all {
      C::coreUnchanged("finalize"),
      hv' = checkedIn(C::nonce, C::owners, C::threshold), g' = gCheckIn("sync"),
    } else all {
      finalizeGuards(p),
      val newOwners = if (HMUT == "swap_leaves_old_owner" and C::owners.exclude(p.heirs) != Set())
                        p.heirs.union(Set(C::owners.exclude(p.heirs).fold("", (acc, o) => o)))
                      else p.heirs
      all {
        C::moduleSwapOwners(MOD, newOwners, p.ht),
        // checks-effects-interactions (B4): effects first; the model step is atomic
        hv' = { ...hv, released: true, configured: false, releaseAt: 0, commit: NOPRE },
        g' = { ...gStep("finalize"),
               fin: { releaseAt: hv.releaseAt, startCheckIn: g.startCheckIn, activity: g.activitySinceStart,
                      netChange: C::owners != g.startOwners or C::threshold != g.startThreshold,
                      heirs: p.heirs, ht: p.ht, preimageMatch: p == hv.commit, onlyOwnerSelectors: true },
               modEnabledAtAct: C::modules.contains(MOD),
               // Released(safe, heirThreshold): no heirs (Lex ruling, point 4)
               releasedEventHeirs: g.releasedEventHeirs or HMUT == "heirs_in_released_event" },
      },
    },
    now' = now, preimageKnown' = preimageKnown,
  }

  action step = {
    nondet k = C::OP_KINDS.oneOf()
    nondet a = C::addrs.union(OTHER_MODULES).union(Set(MOD)).union(C::GUARDS).oneOf()
    nondet b = C::addrs.oneOf()
    nondet t = 0.to(4).oneOf()
    nondet approvals = 0.to(4).oneOf()
    nondet m = OTHER_MODULES.oneOf()
    nondet o = OC.oneOf()
    nondet dt = GRID.oneOf()
    nondet hs = HEIRS_DOM.powerset().oneOf()
    nondet ht = 1.to(3).oneOf()
    nondet salt = SALTS.oneOf()
    nondet path = Set("safeTx", "module", "outsider").oneOf()
    nondet enable = Set(true, false).oneOf()
    nondet signers = C::sigDomain.powerset().oneOf()
    nondet chosen = setOfMaps(signers, KINDS).oneOf()
    val sigs = C::sigDomain.mapBy(x => if (signers.contains(x)) chosen.get(x) else "none")
    nondet kind = Set("ecdsa", "c1271_valid", "c1271_revert", "c1271_gasburn", "forged").oneOf()
    nondet dl = Set(now - 1, now, now + MAX_DEADLINE, now + MAX_DEADLINE + 1).oneOf()
    nondet nb = Set(hv.checkInNonce - 1, hv.checkInNonce).oneOf()
    nondet nc = Set(hv.cancelNonce - 1, hv.cancelNonce).oneOf()
    nondet reveal = Set(hv.commit, { ...hv.commit, salt: salt }, { heirs: hs, ht: ht, salt: salt }).oneOf()
    val op = { kind: k, a: a, b: b, t: t }
    any {
      safeTx(op, approvals),
      otherModuleTx(m, op),
      tick(dt),
      losePreimage,
      configure(path, approvals, m, { heirs: hs, ht: ht, salt: salt }, enable),
      checkInRouteA(path, approvals, m),
      checkInRouteB(sigs, dl, nb),
      startRelease,
      cancelBySafe(approvals),
      cancelByOwner(o),
      cancelSigned(o, kind, dl, nc),
      finalizeRelease(reveal),
    }
  }

  // Reduced step for Apalache (quint verify): same actions and guards, smaller nondeterminism.
  //  - time deltas {14d, 180d} only (the full boundary grid is covered by `step`, tests and simulation)
  //  - signature bundles: owners sign with ecdsa, optionally one entry replaced by a bad kind
  //    (all signature kinds are verified on the core instances `core_sigs` and by simulation here)
  //  - one heir set and threshold drawn from HEIRS_DOM, salts {1, 2}
  action stepV = {
    nondet k = C::OP_KINDS.oneOf()
    nondet a = C::addrs.union(OTHER_MODULES).union(Set(MOD)).union(C::GUARDS).oneOf()
    nondet b = C::addrs.oneOf()
    nondet t = 0.to(3).oneOf()
    nondet approvals = 0.to(3).oneOf()
    nondet m = OTHER_MODULES.oneOf()
    nondet o = OC.oneOf()
    nondet dt = Set(DELAY, INACTIVITY).oneOf()
    nondet hs = HEIRS_DOM.powerset().oneOf()
    nondet ht = 1.to(2).oneOf()
    nondet salt = Set(1, 2).oneOf()
    nondet path = Set("safeTx", "module").oneOf()
    nondet enable = Set(true, false).oneOf()
    nondet signers = C::sigDomain.powerset().oneOf()
    nondet bad = Set("none", "forged", "c1271_revert").oneOf()
    nondet badWho = C::sigDomain.oneOf()
    val sigs = C::sigDomain.mapBy(x => if (x == badWho and bad != "none" and signers.contains(x)) bad
                                       else if (signers.contains(x)) "ecdsa" else "none")
    nondet dl = Set(now, now + MAX_DEADLINE).oneOf()
    nondet nb = Set(hv.checkInNonce).oneOf()
    nondet nc = Set(hv.cancelNonce).oneOf()
    nondet reveal = Set(hv.commit, { heirs: hs, ht: ht, salt: salt }).oneOf()
    val op = { kind: k, a: a, b: b, t: t }
    any {
      safeTx(op, approvals),
      otherModuleTx(m, op),
      tick(dt),
      configure(path, approvals, m, { heirs: hs, ht: ht, salt: salt }, enable),
      checkInRouteA(path, approvals, m),
      checkInRouteB(sigs, dl, nb),
      startRelease,
      cancelBySafe(approvals),
      cancelByOwner(o),
      cancelSigned(o, "ecdsa", dl, nc),
      finalizeRelease(reveal),
    }
  }

  // ---------------- Invariants ----------------
  // H1 right after finalize: owners == heirs, threshold == heirThreshold, configured = false.
  val H1_releasedToHeirs = g.act == "finalize" implies
    (C::owners == g.fin.heirs and C::threshold == g.fin.ht and not(hv.configured) and hv.released)
  // H2 finalize only inside [releaseAt, releaseAt + 30d], releaseAt >= lastCheckIn + 194d, and no
  // threshold activity (a Safe tx, a cancel by the threshold), no NET change of the owner set or
  // threshold since start, and no cancel since start. Net: owners and threshold are compared by value
  // (the module compares a stored hash), so a change that is undone before finalize (A -> B -> A) is
  // not activity. A -> B -> A through another module therefore does not stop a release (review B2).
  val H2_finalizeTiming = g.act == "finalize" implies and {
    g.fin.releaseAt <= now, now <= g.fin.releaseAt + WINDOW,
    g.fin.releaseAt >= g.fin.startCheckIn + INACTIVITY + DELAY,
    not(g.fin.activity), not(g.fin.netChange),
  }
  // H2b liveness moves only by threshold causes; Route B only with a real threshold of consents.
  val H2b_liveness = hv.lastCheckIn != g.prevLastCheckIn implies and {
    Set("configure", "routeA", "routeB", "sync", "cancelThreshold").contains(g.cause),
    g.cause == "routeB" implies g.rbConsent >= g.rbThreshold,
  }
  // H2c each CheckIn and Cancel digest used once; deadline <= now + 7d.
  val H2c_noReplay = not(g.replayed) and g.deadlineOk
  // H4' start and finalize require the module enabled at that moment.
  val H4p_enabledAtAct = Set("start", "finalize").contains(g.act) implies g.modEnabledAtAct
  // H5 only the Safe configures.
  val H5_onlySafeConfigures = Set("safeTx", "module", "setup").contains(g.cfgPath)
  // H6 the module triggers only owner-management selectors (modules and guards untouched).
  val H6_onlyOwnerSelectors = g.act == "finalize" implies C::modules == C::prevModules
  // H15 configure (and so migrateModule) clears a pending release: a new commitment starts a new cycle.
  val H15_configureClearsPending = g.act == "configure" implies hv.releaseAt == 0
  // H3 at most one pending release: there is one `releaseAt` slot, and it is only set while configured.
  val H3_onePending = hv.releaseAt != 0 implies (hv.configured and not(hv.released))
  // H7 a NET change of the owner set or threshold between startRelease and finalize stops the release
  // (finalize turns into a check-in); an A -> B -> A change is not net. The cancel half of H7 (a removed
  // owner cannot cancel, a new owner can) is the guard `C::owners.contains(o)` of cancelByOwner and cancelSigned.
  // Note (review N-H7): this is the same check as the `not(g.fin.netChange)` conjunct of H2. It is kept under its own
  // name so a failure points at H7 and the spec item B3; there is no separate ground truth.
  val H7_netChangeStopsFinalize = g.act == "finalize" implies not(g.fin.netChange)
  // H11 (documentation only, NOT in allInvariants; review N2): no module state blocks disableModule. In this model it
  // is a tautology: opOk(disableModule) equals `modules.contains(MOD)`, which is the premise. The real check is a
  // Foundry test in PR-3b (disable the module while a release is pending; the Safe transaction succeeds).
  val H11_disableNeverBlockedByModule = C::modules.contains(MOD) implies
    C::opOk(C::core, { kind: "disableModule", a: MOD, b: ZERO, t: 0 })
  // T1 (conditional, B6): after startRelease, with no activity, the window open, module enabled, module guard
  // zero, owners <= MAX_OWNERS and valid heirs, the swap is executable. Finalize is not stuck.
  val T1_finalizeNotStuck =
    (hv.configured and not(hv.released) and preimageKnown and not(activity) and finalizeGuards(hv.commit)) implies
      C::swapOwnersOk(MOD, hv.commit.heirs, hv.commit.ht)
  // T3 module level: Route B check-in is enabled whenever the vault is configured and the owners can sign,
  // whatever the tx guard, the module guard (mutant routeb_gated_by_module_guard) or other modules do.
  val T3_routeBEnabled = hv.configured implies
    routeBGuards(C::sigDomain.mapBy(x => if (C::owners.contains(x)) "ecdsa" else "none"), now + MAX_DEADLINE, hv.checkInNonce)
  // H8 time never decreases (assumption on block.timestamp).
  val H8_timeMonotone = now >= g.prevNow
  // H9 per cycle: each owner at most one solo cancel, at most 3 in total, no start before cooldown
  // end, threshold == 1 cancels are never solo.
  val H9_soloBudget = and {
    hv.soloCancels <= MAX_SOLO, not(g.doubleSolo), not(g.t1Solo),
    g.act == "start" implies g.startAllowedOk,
  }
  // T2b (safety part) each solo cancel postpones the next possible finalize by >= COOLDOWN + DELAY.
  val T2b_postpone = (hv.releaseAt != 0 and g.lastSoloCancelAt >= 0) implies
    hv.releaseAt >= g.lastSoloCancelAt + COOLDOWN + DELAY
  // H12 privacy (Lex ruling): heirs appear in no event or calldata before finalize; Released has no heirs.
  val H12_noHeirLeak = not(g.heirLeak) and not(g.releasedEventHeirs)
  // H13 every configure uses a fresh salt.
  val H13_freshSalt = not(g.saltReused)
  // H14 finalize only with the exact committed preimage.
  val H14_exactReveal = g.act == "finalize" implies g.fin.preimageMatch
  // Safe core invariants still hold with the module in place.
  val coreInvariants = C::S1_thresholdSane and C::S2_ownersValid and C::S3_nonceNoReplay and C::S6_singletonFixed

  val allInvariants = and {
    H1_releasedToHeirs, H2_finalizeTiming, H2b_liveness, H2c_noReplay, H4p_enabledAtAct,
    H3_onePending, H15_configureClearsPending, H5_onlySafeConfigures, H6_onlyOwnerSelectors, H7_netChangeStopsFinalize,
    H8_timeMonotone, H9_soloBudget, T1_finalizeNotStuck, T3_routeBEnabled, T2b_postpone,
    H12_noHeirLeak, H13_freshSalt, H14_exactReveal, coreInvariants,
  }

  // Witnesses (must be violated: the behaviour is reachable).
  val W_neverReleased = not(hv.released)
  val W_neverSoloCancel = g.act != "cancelSolo"
  val W_neverSync = g.act != "sync"
  val W_neverRouteB = g.act != "routeB"
  val W_neverThirdSolo = hv.soloCancels < 3

  // ---------------- Tests ----------------
  pure val OWN = Set("alice", "bob", "carol")
  pure val P1: Preimage = { heirs: Set("h1", "h2"), ht: 1, salt: 1 }
  def noop: C::Op = { kind: "noop", a: ZERO, b: ZERO, t: 0 }
  def sigsOf(m: str -> str): str -> str = C::sigDomain.mapBy(x => if (m.keys().contains(x)) m.get(x) else "none")
  action vault2of3: bool = initVault(OWN, 2, Set("m4337"), P1)

  run releaseHappyPathTest =
    vault2of3.then(tick(INACTIVITY)).then(startRelease).then(tick(DELAY)).then(finalizeRelease(P1))
      .expect(hv.released and C::owners == Set("h1", "h2") and C::threshold == 1 and allInvariants)

  run finalizeOneSecondEarlyFailsTest =
    vault2of3.then(tick(INACTIVITY)).then(startRelease).then(tick(DELAY - 1))
      .expect(hv.releaseAt == INACTIVITY + DELAY).then(finalizeRelease(P1)).fail()

  run startOneSecondEarlyFailsTest =
    vault2of3.then(tick(INACTIVITY - 1)).then(startRelease).fail()

  run finalizeAfterWindowFailsTest =
    vault2of3.then(tick(INACTIVITY)).then(startRelease).then(tick(DELAY + WINDOW + 1)).then(finalizeRelease(P1)).fail()

  run finalizeAtWindowEndTest =
    vault2of3.then(tick(INACTIVITY)).then(startRelease).then(tick(DELAY + WINDOW)).then(finalizeRelease(P1))
      .expect(hv.released)

  // H7 / B3: an owner change through another module (no nonce bump) during the delay is activity.
  run moduleOwnerChangeCancelsPendingTest =
    vault2of3.then(tick(INACTIVITY)).then(startRelease)
      .then(otherModuleTx("m4337", { kind: "removeOwner", a: "carol", b: ZERO, t: 2 }))
      .then(tick(DELAY)).then(finalizeRelease(P1))
      .expect(not(hv.released) and hv.releaseAt == 0 and g.act == "sync" and hv.lastCheckIn == INACTIVITY + DELAY)

  // A plain Safe tx during the delay bumps the nonce: finalize turns into a check-in.
  run safeTxCancelsPendingTest =
    vault2of3.then(tick(INACTIVITY)).then(startRelease).then(safeTx(noop, 2))
      .then(tick(DELAY)).then(finalizeRelease(P1))
      .expect(not(hv.released) and g.act == "sync")

  // Plain 4337 spending (module path, no owner change) is NOT liveness (spec 2.1, B3).
  run plain4337SpendIsNotLivenessTest =
    vault2of3.then(tick(INACTIVITY)).then(startRelease).then(otherModuleTx("m4337", noop))
      .then(tick(DELAY)).then(finalizeRelease(P1))
      .expect(hv.released)

  run wrongSaltRevealFailsTest =
    vault2of3.then(tick(INACTIVITY)).then(startRelease).then(tick(DELAY))
      .expect(hv.releaseAt == INACTIVITY + DELAY)
      .then(finalizeRelease({ ...P1, salt: 2 })).fail()

  // Lex runbook: preimage lost while owners alive -> reconfigure with a new salt.
  run preimageLostReconfigureTest =
    vault2of3.then(losePreimage)
      .then(tick(INACTIVITY)).then(startRelease).then(tick(DELAY))
      .expect(hv.releaseAt == INACTIVITY + DELAY and not(preimageKnown))
      .then(finalizeRelease(P1)).fail()
  run preimageLostThenReconfiguredTest =
    vault2of3.then(losePreimage)
      .then(configure("safeTx", 2, "m4337", { heirs: Set("h1"), ht: 1, salt: 2 }, false))
      .expect(preimageKnown and hv.commit.salt == 2 and hv.releaseAt == 0 and not(g.saltReused))

  run reconfigureNeedsFreshSaltTest =
    vault2of3.then(configure("safeTx", 2, "m4337", { heirs: Set("h1"), ht: 1, salt: 1 }, false)).fail()

  // H9: each owner one solo cancel per cycle, three in total; 14-day cooldown.
  run soloCancelBudgetTest =
    vault2of3.then(tick(INACTIVITY)).then(startRelease).then(cancelByOwner("alice"))
      .then(tick(COOLDOWN)).then(startRelease).then(cancelByOwner("bob"))
      .then(tick(COOLDOWN)).then(startRelease).then(cancelByOwner("carol"))
      .expect(hv.soloCancels == 3 and hv.lastCheckIn == 0 and hv.cycle == 1)
  run sameOwnerTwiceFailsTest =
    vault2of3.then(tick(INACTIVITY)).then(startRelease).then(cancelByOwner("alice"))
      .then(tick(COOLDOWN)).then(startRelease).expect(hv.releaseAt != 0)
      .then(cancelByOwner("alice")).fail()
  run cooldownBlocksStartTest =
    vault2of3.then(tick(INACTIVITY)).then(startRelease).then(cancelByOwner("alice"))
      .then(tick(COOLDOWN - 1)).expect(hv.releaseAt == 0 and hv.soloCancels == 1)
      .then(startRelease).fail()
  run fourthSoloCancelImpossibleTest =
    vault2of3.then(tick(INACTIVITY)).then(startRelease).then(cancelByOwner("alice"))
      .then(tick(COOLDOWN)).then(startRelease).then(cancelBySafe(2))
      .expect(hv.cycle == 2 and hv.soloCancels == 0 and hv.lastCheckIn == INACTIVITY + COOLDOWN)

  // Threshold 1: any owner's cancel is a full check-in and uses no budget.
  run threshold1CancelIsCheckInTest =
    initVault(OWN, 1, Set(), P1).then(tick(INACTIVITY)).then(startRelease).then(cancelByOwner("bob"))
      .expect(hv.soloCancels == 0 and hv.cycle == 2 and hv.lastCheckIn == INACTIVITY)

  // H7: a removed owner can no longer cancel.
  run removedOwnerCannotCancelTest =
    vault2of3.then(safeTx({ kind: "removeOwner", a: "carol", b: ZERO, t: 2 }, 2))
      .then(tick(INACTIVITY)).then(startRelease)      // sync: the tx above counts as a check-in
      .then(tick(INACTIVITY)).then(startRelease)
      .expect(hv.releaseAt != 0 and not(C::owners.contains("carol")))
      .then(cancelByOwner("carol")).fail()

  // Signed cancel by a contract owner (B1), and replay of the same digest fails.
  run signedCancelEip1271Test =
    vault2of3.then(tick(INACTIVITY)).then(startRelease)
      .then(cancelSigned("alice", "c1271_valid", INACTIVITY + MAX_DEADLINE, 0))
      .expect(hv.soloCancels == 1 and hv.cancelNonce == 1)
  run signedCancelRevertingOwnerFailsTest =
    vault2of3.then(tick(INACTIVITY)).then(startRelease)
      .then(cancelSigned("alice", "c1271_revert", INACTIVITY + MAX_DEADLINE, 0)).fail()
  run signedCancelReplayFailsTest =
    vault2of3.then(tick(INACTIVITY)).then(startRelease)
      .then(cancelSigned("alice", "ecdsa", INACTIVITY + MAX_DEADLINE, 0))
      .then(tick(COOLDOWN)).then(startRelease).expect(hv.releaseAt != 0 and hv.cancelNonce == 1)
      .then(cancelSigned("bob", "ecdsa", INACTIVITY + COOLDOWN + MAX_DEADLINE, 0)).fail()

  // Route B: threshold signatures check in; one signature short does not; deadline cap.
  run routeBCheckInTest =
    vault2of3.then(tick(DELAY)).then(checkInRouteB(sigsOf(Map("alice" -> "ecdsa", "bob" -> "c1271_valid")), DELAY + MAX_DEADLINE, 0))
      .expect(hv.lastCheckIn == DELAY and hv.checkInNonce == 1)
  run routeBOneShortFailsTest =
    vault2of3.then(checkInRouteB(sigsOf(Map("alice" -> "ecdsa")), MAX_DEADLINE, 0)).fail()
  run routeBDeadlineBeyondCapFailsTest =
    vault2of3.then(checkInRouteB(sigsOf(Map("alice" -> "ecdsa", "bob" -> "ecdsa")), MAX_DEADLINE + 1, 0)).fail()

  // H4': a disabled module cannot start; re-enable only with configure (E1), which clears state.
  run disabledModuleCannotStartTest =
    vault2of3.then(safeTx({ kind: "disableModule", a: MOD, b: ZERO, t: 0 }, 2))
      .then(tick(INACTIVITY)).then(startRelease)      // sync check-in
      .expect(g.act == "sync" and not(C::modules.contains(MOD)))
      .then(tick(INACTIVITY)).then(startRelease).fail()

  // E1: re-enabling the HEIR module without configure is outside the model (app rule). Disabling
  // through another module is allowed and leaves the stale pending release in storage.
  run staleReenableWithoutConfigureImpossibleTest =
    vault2of3.then(tick(INACTIVITY)).then(startRelease)
      .then(otherModuleTx("m4337", { kind: "disableModule", a: MOD, b: ZERO, t: 0 }))
      .expect(hv.releaseAt != 0 and not(C::modules.contains(MOD)))
      .then(otherModuleTx("m4337", { kind: "enableModule", a: MOD, b: ZERO, t: 0 })).fail()
  // Re-enable paired with configure clears the stale release.
  run reenableWithConfigureClearsTest =
    vault2of3.then(tick(INACTIVITY)).then(startRelease)
      .then(otherModuleTx("m4337", { kind: "disableModule", a: MOD, b: ZERO, t: 0 }))
      .then(configure("safeTx", 2, "m4337", { heirs: Set("h1"), ht: 1, salt: 2 }, true))
      .expect(hv.releaseAt == 0 and C::modules.contains(MOD) and hv.lastCheckIn == INACTIVITY)

  // Invalid heirs in the commitment (app failed A2): finalize reverts; owners must reconfigure.
  run invalidHeirsBlockFinalizeTest =
    initVault(OWN, 2, Set(), { heirs: Set("0x0"), ht: 1, salt: 1 })
      .then(tick(INACTIVITY)).then(startRelease).then(tick(DELAY)).expect(hv.releaseAt == INACTIVITY + DELAY)
      .then(finalizeRelease({ heirs: Set("0x0"), ht: 1, salt: 1 })).fail()

  // N1: a reserved address is inside the model domain, so only the reserved-address clause rejects it.
  run reservedHeirIsRejectedByItsClauseTest =
    vault2of3.expect(and {
      heirsInDomain({ heirs: Set("0x0", "h1"), ht: 1, salt: 1 }),
      not(validHeirs({ heirs: Set("0x0", "h1"), ht: 1, salt: 1 })),
      heirsInDomain({ heirs: Set(SENTINEL, "h1"), ht: 1, salt: 1 }),
      not(validHeirs({ heirs: Set(SENTINEL, "h1"), ht: 1, salt: 1 })),
      heirsInDomain({ heirs: Set("safe"), ht: 1, salt: 1 }), not(validHeirs({ heirs: Set("safe"), ht: 1, salt: 1 })),
      heirsInDomain({ heirs: Set(MOD), ht: 1, salt: 1 }), not(validHeirs({ heirs: Set(MOD), ht: 1, salt: 1 })),
      validHeirs({ heirs: Set("h1"), ht: 1, salt: 1 }),
    })

  // ---- B2 (review 9 Dec): A -> B -> A through another module is NOT activity (net change only) ----
  // Owner set: dave added, then removed. Net change: none. The release continues, and H2 (net) holds.
  run abaOwnerChangeIsNotActivityTest =
    vault2of3.then(tick(INACTIVITY)).then(startRelease)
      .then(otherModuleTx("m4337", { kind: "addOwner", a: "dave", b: ZERO, t: 2 }))
      .then(otherModuleTx("m4337", { kind: "removeOwner", a: "dave", b: ZERO, t: 2 }))
      .then(tick(DELAY)).then(finalizeRelease(P1))
      .expect(hv.released and allInvariants and not(g.fin.activity))

  // Threshold 2 -> 3 -> 2. Net change: none.
  run abaThresholdIsNotActivityTest =
    vault2of3.then(tick(INACTIVITY)).then(startRelease)
      .then(otherModuleTx("m4337", { kind: "changeThreshold", a: ZERO, b: ZERO, t: 3 }))
      .then(otherModuleTx("m4337", { kind: "changeThreshold", a: ZERO, b: ZERO, t: 2 }))
      .then(tick(DELAY)).then(finalizeRelease(P1))
      .expect(hv.released and allInvariants and not(g.fin.activity))

  // A swap keeps the owner COUNT but changes the set: net change, so it is activity. Kills count_only_sync.
  run swapOwnerIsActivityTest =
    vault2of3.then(tick(INACTIVITY)).then(startRelease)
      .then(otherModuleTx("m4337", { kind: "swapOwner", a: "carol", b: "dave", t: 0 }))
      .then(tick(DELAY)).then(finalizeRelease(P1))
      .expect(not(hv.released) and g.act == "sync")

  // One change that is not undone is net change (also covers the test above for a plain removal).
  run netThresholdChangeIsActivityTest =
    vault2of3.then(tick(INACTIVITY)).then(startRelease)
      .then(otherModuleTx("m4337", { kind: "changeThreshold", a: ZERO, b: ZERO, t: 3 }))
      .then(tick(DELAY)).then(finalizeRelease(P1))
      .expect(not(hv.released) and g.act == "sync")
}
