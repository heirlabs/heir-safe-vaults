// safe_core.qnt: Safe v1.5.0 core as seen by a module (tag v1.5.0, commit dc437e8).
// Model-only, not a Solidity proof. Line references are to the v1.5.0 tag:
//   Safe.sol:115 execTransaction (nonce++ at :145, checkSignatures(msg.sender, ...) at :146),
//   Safe.sol:276 checkSignatures, :287 checkNSignatures, :380 approveHash,
//   OwnerManager.sol:57 addOwnerWithThreshold, :73 removeOwner, :90 swapOwner, :108 changeThreshold,
//   ModuleManager.sol:129 enableModule, :142 disableModule, :154 execTransactionFromModule,
//   :258 setModuleGuard, GuardManager.sol:71 setGuard.
// B6 corrections modelled here:
//   - disableModule / enableModule are plain Safe actions; they never call or notify the module.
//   - A module (any enabled module, e.g. Safe4337Module) can change owners and threshold through
//     execTransactionFromModule, and that does NOT bump the nonce.
//   - A transaction guard (setGuard) applies to execTransaction only; it can block Route A.
//     It does not apply to module transactions or to checkSignatures (Route B).
//   - A module guard (setModuleGuard) applies to module transactions only.
// Abstractions (stated, reviewed in PR):
//   - Owners are a set; the linked list (SENTINEL, ordering) is covered by Safe's own Certora
//     specs (OwnerReach.spec), which we cite and do not re-prove.
//   - A Safe tx whose inner call fails is modelled as reverting entirely (safeTxGas == 0,
//     gasPrice == 0, GS013). Txs with safeTxGas > 0 that consume the nonce on inner failure
//     are equivalent here to a "noop" tx.
//   - The Safe tx signature check is abstracted to "at least threshold distinct current owners
//     approved" (an approval count); signature kinds are modelled in signer_kinds.qnt and
//     exercised by checkSigs (Route B and the signed cancel use the same checkSignatures).
//   - Counting folds over the fixed address universe instead of Set.size(), so that Apalache
//     stays tractable; S1b checks the fold against size() in simulation.
module safe_core {
  import signer_kinds.* from "./signer_kinds"

  const OWNER_CANDIDATES: Set[str]   // test labels only, never real addresses
  const MODULE_CANDIDATES: Set[str]
  const MUT: str                     // "none" or the name of a stored mutant (see mutants.sh)
  const ACTIONS: str                 // "all" (simulation), "structural" or "signatures" (bounded
                                     // model checking splits the action set to stay tractable)

  pure val SAFE = "safe"
  pure val SINGLETON = "SafeL2-1.5.0"
  pure val GUARDS = Set("none", "passing", "reverting")
  pure val HASHES = Set(0, 1)
  pure val OP_KINDS = Set("addOwner", "removeOwner", "swapOwner", "changeThreshold",
                          "enableModule", "disableModule", "setGuard", "setModuleGuard", "noop")

  type Core = { owners: Set[str], threshold: int, modules: Set[str], txGuard: str, moduleGuard: str }
  type Op = { kind: str, a: str, b: str, t: int }

  var owners: Set[str]
  var threshold: int
  var nonce: int
  var lastExecutedNonce: int         // ghost: nonce used by the last executed Safe tx (-1 = none)
  var execCount: int                 // ghost: number of executed Safe txs
  var modules: Set[str]
  var txGuard: str
  var moduleGuard: str
  var approved: Set[(str, int)]
  var singleton: str
  // ghost state (model bookkeeping, no Solidity counterpart)
  var lastPath: str
  var prevModules: Set[str]
  var ownersChangedWithoutNonce: bool
  var lastCheckOk: bool              // ghost: outcome of the last Route B signature check
  var lastCheckConsent: int          //   and how many signers really consented
  var lastCheckThreshold: int        //   and the threshold at that moment

  def addrs = OWNER_CANDIDATES.union(Set(ZERO, SENTINEL, SAFE))
  def sigDomain = OWNER_CANDIDATES.union(Set(ZERO))
  def countIn(os: Set[str]): int = addrs.fold(0, (acc, o) => if (os.contains(o)) acc + 1 else acc)
  def validOwnerAddr(o: str): bool =
    MUT == "sentinel_owner_allowed" or not(Set(ZERO, SENTINEL, SAFE).contains(o))

  // Model universe for owners: OWNER_CANDIDATES plus ZERO, SENTINEL and SAFE (which Safe forbids).
  // Preconditions of each authorized Safe function (the revert conditions at the tag).
  def opOk(c: Core, op: Op): bool =
    if (op.kind == "addOwner")              // OwnerManager.sol:57-68 (GS203, GS204, GS201, GS202)
      and { addrs.contains(op.a), validOwnerAddr(op.a), not(c.owners.contains(op.a)), op.t >= 1, op.t <= countIn(c.owners) + 1 }
    else if (op.kind == "removeOwner")      // OwnerManager.sol:73-85 (GS201: ownerCount - 1 < threshold)
      and { c.owners.contains(op.a), op.t >= 1,
            MUT == "threshold_unbounded" or op.t <= countIn(c.owners) - 1 }
    else if (op.kind == "swapOwner")        // OwnerManager.sol:90-104
      and { c.owners.contains(op.a), addrs.contains(op.b), validOwnerAddr(op.b), not(c.owners.contains(op.b)) }
    else if (op.kind == "changeThreshold")  // OwnerManager.sol:108-115
      and { op.t >= 1, op.t <= countIn(c.owners) }
    else if (op.kind == "enableModule")     // ModuleManager.sol:129-137 (GS101, GS102)
      and { MODULE_CANDIDATES.contains(op.a), not(c.modules.contains(op.a)) }
    else if (op.kind == "disableModule")    // ModuleManager.sol:142-149
      c.modules.contains(op.a)
    else if (op.kind == "setGuard" or op.kind == "setModuleGuard")
      GUARDS.contains(op.a)
    else op.kind == "noop"

  def applyOp(c: Core, op: Op): Core =
    if (op.kind == "addOwner") { ...c, owners: c.owners.union(Set(op.a)), threshold: op.t }
    else if (op.kind == "removeOwner") { ...c, owners: c.owners.exclude(Set(op.a)), threshold: op.t }
    else if (op.kind == "swapOwner") { ...c, owners: c.owners.exclude(Set(op.a)).union(Set(op.b)) }
    else if (op.kind == "changeThreshold") { ...c, threshold: op.t }
    else if (op.kind == "enableModule") { ...c, modules: c.modules.union(Set(op.a)) }
    else if (op.kind == "disableModule") { ...c, modules: c.modules.exclude(Set(op.a)) }
    else if (op.kind == "setGuard") { ...c, txGuard: op.a }
    else if (op.kind == "setModuleGuard") { ...c, moduleGuard: op.a }
    else c

  def changesOwnersOrThreshold(op: Op): bool =
    Set("addOwner", "removeOwner", "swapOwner").contains(op.kind)
      or (op.kind == "changeThreshold" and op.t != threshold)

  def core: Core = { owners: owners, threshold: threshold, modules: modules, txGuard: txGuard, moduleGuard: moduleGuard }

  // Route B acceptance as the HEIR module will call it: executor is always address(0).
  def routeBAccepts(h: int, sigs: str -> str, relayer: str): bool =
    val executor = if (MUT == "relayer_as_executor") relayer else ZERO
    and {
      checkSignatures(sigDomain, owners, threshold, h, sigs, approved, executor),
      MUT != "route_b_gated_by_guard" or txGuard != "reverting",
    }

  action setCore(c: Core): bool = all {
    owners' = c.owners, threshold' = c.threshold, modules' = c.modules,
    txGuard' = c.txGuard, moduleGuard' = c.moduleGuard,
  }

  action initWith(os: Set[str], t: int, ms: Set[str]): bool = all {
    os != Set(), os.subseteq(OWNER_CANDIDATES), t >= 1, t <= countIn(os), ms.subseteq(MODULE_CANDIDATES),
    setCore({ owners: os, threshold: t, modules: ms, txGuard: "none", moduleGuard: "none" }),
    nonce' = 0, lastExecutedNonce' = -1, execCount' = 0, approved' = Set(), singleton' = SINGLETON,
    lastPath' = "init", prevModules' = ms, ownersChangedWithoutNonce' = false,
    lastCheckOk' = false, lastCheckConsent' = 0, lastCheckThreshold' = t,
  }

  action init = {
    nondet os = OWNER_CANDIDATES.powerset().oneOf()
    nondet t = 1.to(4).oneOf()
    nondet ms = MODULE_CANDIDATES.powerset().oneOf()
    initWith(os, t, ms)
  }

  // Route A path: Safe.sol:115. Threshold of current owners, tx guard runs, nonce +1.
  action execTransaction(op: Op, approvals: int): bool = all {
    approvals >= threshold, approvals <= countIn(owners),
    txGuard != "reverting",
    opOk(core, op),
    setCore(applyOp(core, op)),
    nonce' = if (MUT == "nonce_not_incremented") nonce else nonce + 1,
    lastExecutedNonce' = nonce, execCount' = execCount + 1,
    approved' = approved, singleton' = singleton,
    lastPath' = "safeTx", prevModules' = modules,
    ownersChangedWithoutNonce' = ownersChangedWithoutNonce, lastCheckOk' = lastCheckOk, lastCheckConsent' = lastCheckConsent, lastCheckThreshold' = lastCheckThreshold,
  }

  // ModuleManager.sol:154: any enabled module; module guard runs; NO nonce bump.
  action execFromModule(m: str, op: Op): bool = all {
    modules.contains(m),
    moduleGuard != "reverting",
    opOk(core, op),
    setCore(applyOp(core, op)),
    ownersChangedWithoutNonce' = (ownersChangedWithoutNonce or changesOwnersOrThreshold(op)),
    nonce' = nonce, lastExecutedNonce' = lastExecutedNonce, execCount' = execCount, approved' = approved, singleton' = singleton,
    lastPath' = "module", prevModules' = modules, lastCheckOk' = lastCheckOk, lastCheckConsent' = lastCheckConsent, lastCheckThreshold' = lastCheckThreshold,
  }

  // Only reachable in the mutant: something other than an authorized path enables a module.
  action rogueEnable(m: str): bool = all {
    MUT == "module_enable_unauthorized", MODULE_CANDIDATES.contains(m), not(modules.contains(m)),
    setCore({ ...core, modules: modules.union(Set(m)) }),
    nonce' = nonce, lastExecutedNonce' = lastExecutedNonce, execCount' = execCount, approved' = approved, singleton' = singleton,
    lastPath' = "outsider", prevModules' = modules,
    ownersChangedWithoutNonce' = ownersChangedWithoutNonce, lastCheckOk' = lastCheckOk, lastCheckConsent' = lastCheckConsent, lastCheckThreshold' = lastCheckThreshold,
  }

  // ---- Helpers used by heir_release.qnt (PR-1b) ----
  // Core state does not change (a call that only touches module storage, or a view).
  action coreUnchanged(path: str): bool = all {
    setCore(core), nonce' = nonce, lastExecutedNonce' = lastExecutedNonce, execCount' = execCount,
    approved' = approved, singleton' = singleton, lastPath' = path, prevModules' = modules,
    ownersChangedWithoutNonce' = ownersChangedWithoutNonce,
    lastCheckOk' = lastCheckOk, lastCheckConsent' = lastCheckConsent, lastCheckThreshold' = lastCheckThreshold,
  }
  // The HEIR module's owner swap (build spec 2.3): addOwnerWithThreshold, removeOwner and
  // changeThreshold, each through execTransactionFromModule, in one transaction. No nonce bump.
  // Preconditions of the module's three-call owner swap (addOwnerWithThreshold, removeOwner, changeThreshold).
  def swapOwnersOk(m: str, newOwners: Set[str], newThreshold: int): bool = and {
    modules.contains(m), moduleGuard != "reverting",
    newOwners != Set(), newOwners.forall(o => addrs.contains(o) and validOwnerAddr(o)),
    newThreshold >= 1, newThreshold <= countIn(newOwners),
  }
  action moduleSwapOwners(m: str, newOwners: Set[str], newThreshold: int): bool = all {
    swapOwnersOk(m, newOwners, newThreshold),
    setCore({ ...core, owners: newOwners, threshold: newThreshold }),
    nonce' = nonce, lastExecutedNonce' = lastExecutedNonce, execCount' = execCount,
    approved' = approved, singleton' = singleton, lastPath' = "module", prevModules' = modules,
    ownersChangedWithoutNonce' = true,
    lastCheckOk' = lastCheckOk, lastCheckConsent' = lastCheckConsent, lastCheckThreshold' = lastCheckThreshold,
  }

  // Safe.sol:380: only an owner may approve a hash (GS030).
  action approveHash(o: str, h: int): bool = all {
    owners.contains(o),
    approved' = approved.union(Set((o, h))),
    setCore(core), nonce' = nonce, lastExecutedNonce' = lastExecutedNonce, execCount' = execCount, singleton' = singleton,
    lastPath' = "approveHash", prevModules' = modules,
    ownersChangedWithoutNonce' = ownersChangedWithoutNonce, lastCheckOk' = lastCheckOk, lastCheckConsent' = lastCheckConsent, lastCheckThreshold' = lastCheckThreshold,
  }

  // A relayer submits signatures to the module (Route B / signed cancel); view call, no state change
  // in the Safe. Records the outcome in a ghost for H10.
  action checkSigs(h: int, sigs: str -> str, relayer: str): bool = all {
    lastCheckOk' = routeBAccepts(h, sigs, relayer), lastCheckConsent' = consentCount(sigDomain, h, sigs, approved),
    lastCheckThreshold' = threshold,
    setCore(core), nonce' = nonce, lastExecutedNonce' = lastExecutedNonce, execCount' = execCount, approved' = approved, singleton' = singleton,
    lastPath' = "check", prevModules' = modules, ownersChangedWithoutNonce' = ownersChangedWithoutNonce,
  }

  action step = {
    nondet k = OP_KINDS.oneOf()
    nondet a = addrs.union(MODULE_CANDIDATES).union(GUARDS).oneOf()
    nondet b = addrs.oneOf()
    nondet t = 0.to(4).oneOf()
    nondet approvals = 0.to(4).oneOf()
    nondet m = MODULE_CANDIDATES.oneOf()
    nondet h = HASHES.oneOf()
    nondet who = OWNER_CANDIDATES.oneOf()
    nondet sigs = setOfMaps(sigDomain, KINDS.union(Set("none"))).oneOf()
    val op = { kind: k, a: a, b: b, t: t }
    any {
      all { ACTIONS != "signatures", execTransaction(op, approvals) },
      all { ACTIONS != "signatures", execFromModule(m, op) },
      all { ACTIONS != "signatures", rogueEnable(m) },
      all { ACTIONS != "structural", approveHash(who, h) },
      all { ACTIONS != "structural", checkSigs(h, sigs, who) },
    }
  }

  // ---------------- Invariants (S*, H10, T3-core) ----------------
  // S1 (Certora OwnerReach.spec:49 thresholdSet at v1.5.0)
  val S1_thresholdSane = threshold >= 1 and threshold <= countIn(owners) and countIn(owners) >= 1
  // S1b: the fold count agrees with Set.size() (simulation only; Certora OwnerReach.spec:270 ownercount_correct)
  val S1b_countConsistent = countIn(owners) == owners.size()
  // S2 (OwnerReach.spec:60 self_not_owner, :292 isOwnerNotSelfOrSentinel; uniqueness is by Set)
  val S2_ownersValid = owners.forall(o => not(Set(ZERO, SENTINEL, SAFE).contains(o)))
  // S3 (Safe.spec:35 nonceMonotonicity, :261 transactionHashCantCollide): nonce +1 per executed
  // Safe tx, each nonce executes once.
  // A Safe tx signs over the current nonce (Safe.sol:145); since the last executed nonce is
  // always below the current one, no signed tx can execute twice.
  val S3_nonceNoReplay = nonce == execCount and lastExecutedNonce < nonce
  // S4 (Safe.spec:224 moduleOnlyAddedThroughEnableModule, :237 onlyModuleCanExecuteModuleTransactions)
  val S4_modulesOnlyAuthorized = modules != prevModules implies Set("safeTx", "module").contains(lastPath)
  // S6 (Safe.spec:69 singletonAddressNeverChanges)
  val S6_singletonFixed = singleton == SINGLETON
  // H10: with executor == address(0), every accepted signature set has at least threshold real consents.
  val H10_executorZero = lastCheckOk implies lastCheckConsent >= lastCheckThreshold
  // T3-core (B6): Route B stays available whenever a threshold of current owners can sign, whatever
  // the tx guard or module guard does.
  val T3core_routeBAvailable =
    routeBAccepts(0, sigDomain.mapBy(s => if (owners.contains(s)) "ecdsa" else "none"), ZERO)

  val allInvariants = and {
    S1_thresholdSane, S2_ownersValid, S3_nonceNoReplay, S4_modulesOnlyAuthorized,
    S6_singletonFixed, H10_executorZero, T3core_routeBAvailable,
  }

  // Reachability witnesses: these MUST be violated (a trace exists), or the model is too weak.
  val W_noNonceFreeOwnerChange = not(ownersChangedWithoutNonce)            // B3: 4337-style change
  val W_neverRouteBAccepted = not(lastCheckOk)
  val W_guardNeverReverting = txGuard != "reverting"

  val simInvariants = allInvariants and S1b_countConsistent

  // Domains of every variable, so Apalache can start from ANY state that satisfies the invariants
  // (inductive check: Inv and step imply Inv'). Integers are unbounded here.
  val TypeOK = and {
    owners.in(addrs.powerset()), threshold.in(Int), nonce.in(Nat), lastExecutedNonce.in(Int),
    execCount.in(Nat), modules.in(MODULE_CANDIDATES.powerset()), prevModules.in(MODULE_CANDIDATES.powerset()),
    txGuard.in(GUARDS), moduleGuard.in(GUARDS), approved.in(tuples(OWNER_CANDIDATES, HASHES).powerset()),
    singleton.in(Set(SINGLETON, "other")),
    lastPath.in(Set("init", "safeTx", "module", "outsider", "approveHash", "check")),
    ownersChangedWithoutNonce.in(Set(true, false)),
    lastCheckOk.in(Set(true, false)), lastCheckConsent.in(Int), lastCheckThreshold.in(Int),
  }
  val coreInductive = TypeOK and allInvariants

  // ---------------- Tests ----------------
  def bundle(m: str -> str): str -> str = sigDomain.mapBy(s => if (m.keys().contains(s)) m.get(s) else "none")
  pure val A = Set("alice", "bob", "carol")
  run noModuleNonceBumpTest =
    initWith(A, 2, Set("modA"))
      .then(execFromModule("modA", { kind: "removeOwner", a: "carol", b: ZERO, t: 1 }))
      .expect(nonce == 0 and owners == Set("alice", "bob") and ownersChangedWithoutNonce)

  run txGuardBlocksRouteANotRouteBTest =
    initWith(A, 2, Set("modA"))
      .then(execTransaction({ kind: "setGuard", a: "reverting", b: ZERO, t: 0 }, 2))
      .then(checkSigs(0, bundle(Map("alice" -> "ecdsa", "bob" -> "ecdsa")), "dave"))
      .expect(lastCheckOk and txGuard == "reverting")

  run txGuardRevertsSafeTxTest =
    initWith(A, 2, Set("modA"))
      .then(execTransaction({ kind: "setGuard", a: "reverting", b: ZERO, t: 0 }, 2))
      .then(execTransaction({ kind: "noop", a: ZERO, b: ZERO, t: 0 }, 2))
      .fail()

  // H11 core: disabling a module needs nothing from that module; with a reverting module guard,
  // a Safe tx still disables it.
  run disableAlwaysPossibleTest =
    initWith(A, 2, Set("modA"))
      .then(execTransaction({ kind: "setModuleGuard", a: "reverting", b: ZERO, t: 0 }, 2))
      .then(execTransaction({ kind: "disableModule", a: "modA", b: ZERO, t: 0 }, 2))
      .expect(modules == Set() and nonce == 2)

  run moduleGuardBlocksModulePathTest =
    initWith(A, 2, Set("modA"))
      .then(execTransaction({ kind: "setModuleGuard", a: "reverting", b: ZERO, t: 0 }, 2))
      .then(execFromModule("modA", { kind: "noop", a: ZERO, b: ZERO, t: 0 }))
      .fail()

  // H10 at executor 0: an approved-hash signature without approveHash is rejected, even when the
  // relayer is that owner.
  run approvedHashNeedsApprovalTest =
    initWith(A, 2, Set())
      .then(checkSigs(1, bundle(Map("alice" -> "approved", "bob" -> "ecdsa")), "alice"))
      .expect(not(lastCheckOk))

  run approvedHashAfterApprovalTest =
    initWith(A, 2, Set())
      .then(approveHash("alice", 1))
      .then(checkSigs(1, bundle(Map("alice" -> "approved", "bob" -> "ecdsa")), "dave"))
      .expect(lastCheckOk and lastCheckConsent == 2)

  run eip1271RevertRejectsTest =
    initWith(A, 2, Set())
      .then(checkSigs(0, bundle(Map("alice" -> "c1271_revert", "bob" -> "ecdsa")), "dave"))
      .expect(not(lastCheckOk))

  run eip1271GasBurnRejectsTest =
    initWith(A, 2, Set())
      .then(checkSigs(0, bundle(Map("alice" -> "c1271_gasburn", "bob" -> "ecdsa")), "dave"))
      .expect(not(lastCheckOk))

  run belowThresholdRejectedTest =
    initWith(A, 2, Set())
      .then(checkSigs(0, bundle(Map("alice" -> "ecdsa")), "dave"))
      .expect(not(lastCheckOk))

  run removedSignerRejectedTest =
    initWith(A, 2, Set())
      .then(execTransaction({ kind: "removeOwner", a: "carol", b: ZERO, t: 2 }, 2))
      .then(checkSigs(0, bundle(Map("alice" -> "ecdsa", "carol" -> "ecdsa")), "dave"))
      .expect(not(lastCheckOk))

  run removeBelowThresholdRevertsTest =
    initWith(Set("alice", "bob"), 2, Set())
      .then(execTransaction({ kind: "removeOwner", a: "bob", b: ZERO, t: 2 }, 2))
      .fail()

  run sentinelOwnerRevertsTest =
    initWith(A, 2, Set())
      .then(execTransaction({ kind: "addOwner", a: SENTINEL, b: ZERO, t: 2 }, 2))
      .fail()
}
