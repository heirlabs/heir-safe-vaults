// core_instances.qnt: bounded instances for safe_core. Test labels only, never real addresses.
// core: simulation and tests (owners <= 4, all actions). core_struct / core_sigs: bounded model
// checking, which splits the action set (owner/module/guard paths vs signature checks) and uses
// owners <= 3 so Apalache stays tractable at --max-steps=12. mut_*: stored mutants; mutants.sh
// requires each to FAIL its target invariant.
module core { import safe_core(OWNER_CANDIDATES = Set("alice", "bob", "carol", "dave"), MODULE_CANDIDATES = Set("modA", "modB"), MUT = "none", ACTIONS = "all").* from "./safe_core" }
module core_struct { import safe_core(OWNER_CANDIDATES = Set("alice", "bob", "carol"), MODULE_CANDIDATES = Set("modA", "modB"), MUT = "none", ACTIONS = "structural").* from "./safe_core" }
module core_sigs { import safe_core(OWNER_CANDIDATES = Set("alice", "bob", "carol"), MODULE_CANDIDATES = Set("modA", "modB"), MUT = "none", ACTIONS = "signatures").* from "./safe_core" }
module mut_threshold_unbounded { import safe_core(OWNER_CANDIDATES = Set("alice", "bob", "carol"), MODULE_CANDIDATES = Set("modA", "modB"), MUT = "threshold_unbounded", ACTIONS = "structural").* from "./safe_core" }
module mut_nonce_not_incremented { import safe_core(OWNER_CANDIDATES = Set("alice", "bob", "carol"), MODULE_CANDIDATES = Set("modA", "modB"), MUT = "nonce_not_incremented", ACTIONS = "structural").* from "./safe_core" }
module mut_relayer_as_executor { import safe_core(OWNER_CANDIDATES = Set("alice", "bob", "carol"), MODULE_CANDIDATES = Set("modA", "modB"), MUT = "relayer_as_executor", ACTIONS = "signatures").* from "./safe_core" }
module mut_sentinel_owner_allowed { import safe_core(OWNER_CANDIDATES = Set("alice", "bob", "carol"), MODULE_CANDIDATES = Set("modA", "modB"), MUT = "sentinel_owner_allowed", ACTIONS = "structural").* from "./safe_core" }
module mut_route_b_gated_by_guard { import safe_core(OWNER_CANDIDATES = Set("alice", "bob", "carol"), MODULE_CANDIDATES = Set("modA", "modB"), MUT = "route_b_gated_by_guard", ACTIONS = "structural").* from "./safe_core" }
module mut_module_enable_unauthorized { import safe_core(OWNER_CANDIDATES = Set("alice", "bob", "carol"), MODULE_CANDIDATES = Set("modA", "modB"), MUT = "module_enable_unauthorized", ACTIONS = "structural").* from "./safe_core" }
