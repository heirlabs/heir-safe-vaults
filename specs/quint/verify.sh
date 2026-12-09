#!/usr/bin/env bash
# Quint stages 2-5 of the Track A pipeline (build spec v2, section 5). Same script on the Mac
# Studio (`make verify`) and in GitHub Actions. Writes one evidence file per stage.
# Every result here is a model result at small bounds, not a proof about Solidity.
set -uo pipefail
cd "$(dirname "$0")"
QUINT="${QUINT:-quint}"
SEED="${SEED:-0x48454952}"
RUN_SAMPLES="${RUN_SAMPLES:-20000}"
RUN_STEPS="${RUN_STEPS:-25}"
VERIFY_STEPS="${VERIFY_STEPS:-4}"
VERIFY_STEPS_SIGS="${VERIFY_STEPS_SIGS:-12}"     # core_sigs is small (8 s at 4 steps); raised per review (non-blocking 2)
HEIR_VERIFY_STEPS="${HEIR_VERIFY_STEPS:-4}"     # heir_small, Apalache 0.62.4 on the Studio: 3 steps 84 s, 4 steps 530 s, 5 steps > 17 min (stopped)
HEIR_WITNESS_STEPS="${HEIR_WITNESS_STEPS:-4}"   # witnesses are reached in 3 to 4 steps (13 to 30 s each)
HEIR_WITNESSES="${HEIR_WITNESSES:-W_neverReleased W_neverSoloCancel W_neverRouteB}"
EV=evidence
mkdir -p "$EV"
FAIL=0
LAST_OUT=""

hdr() {
  {
    echo "# $1"
    echo "model-only, not a Solidity proof"
    echo "date_utc: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "quint: $($QUINT --version 2>/dev/null)"
    echo "apalache: 0.62.4 (quint default)"
    echo "java: $(java -version 2>&1 | head -1)"
    echo "host: $(uname -sm)"
    echo "bounds: $2"
    echo "seed: $SEED"
    echo
  } > "$EV/$3"
}
log() { local f="$1"; shift; echo "$*" >> "$EV/$f"; echo "$*"; }
run_cmd() { # file, description, command...
  local f="$1"; shift; local d="$1"; shift
  echo "## $d" >> "$EV/$f"; echo "\$ $*" >> "$EV/$f"
  local start=$(date +%s); local out; out=$("$@" 2>&1); local rc=$?; LAST_OUT="$out"
  local kept; kept=$(echo "$out" | grep -v -E "protobuf|makeExtensionsImmutable" | grep -E "ok|passing|failing|No violation|Found an issue|violated|outcome|error|NoError" | tail -40)
  if [ -n "$kept" ]; then echo "$kept" >> "$EV/$f"
  else echo "(no recognised result line; raw tail follows)" >> "$EV/$f"; echo "$out" | tail -5 >> "$EV/$f"; fi
  echo "exit_code: $rc  seconds: $(( $(date +%s) - start ))" >> "$EV/$f"; echo >> "$EV/$f"
  return $rc
}
B_CORE="owners <= 4 (alice, bob, carol, dave) plus 0x0, 0x1, safe; modules <= 2; hashes {0,1}; threshold/new threshold 0..4"
B_SPLIT="owners <= 3; modules <= 2; action set split: structural (owner/module/guard paths) and signatures (approveHash + checkSignatures); max-steps $VERIFY_STEPS (core_sigs: $VERIFY_STEPS_SIGS)"

# Stage 2: typecheck and tests
hdr "stage 2: quint typecheck, quint test" "$B_CORE" stage2-typecheck-test.txt
for f in signer_kinds.qnt safe_core.qnt core_instances.qnt; do
  run_cmd stage2-typecheck-test.txt "typecheck $f" $QUINT typecheck "$f" || FAIL=1
done
run_cmd stage2-typecheck-test.txt "unit tests (run ...Test)" $QUINT test --main=core --seed="$SEED" core_instances.qnt || FAIL=1

# Stage 3: randomized simulation
hdr "stage 3: quint run" "$B_CORE; max-samples=$RUN_SAMPLES; max-steps=$RUN_STEPS" stage3-run.txt
run_cmd stage3-run.txt "simulation, all invariants" $QUINT run --main=core --invariant=simInvariants \
  --max-samples="$RUN_SAMPLES" --max-steps="$RUN_STEPS" --seed="$SEED" core_instances.qnt || FAIL=1
# Reachability witnesses: each MUST be violated, or the model is too weak.
for w in W_noNonceFreeOwnerChange W_neverRouteBAccepted W_guardNeverReverting; do
  if run_cmd stage3-run.txt "witness $w (must be violated)" $QUINT run --main=core --invariant="$w" \
      --max-samples="$RUN_SAMPLES" --max-steps="$RUN_STEPS" --seed="$SEED" core_instances.qnt; then
    log stage3-run.txt "RESULT: witness $w NOT reached: model too weak"; FAIL=1
  elif echo "$LAST_OUT" | grep -q -E "violation|violated"; then log stage3-run.txt "RESULT: witness $w reached (expected)"
  else log stage3-run.txt "RESULT: witness $w ERROR"; FAIL=1; fi
done

# Stage 4: Apalache. Inductive check (unbounded depth at these address bounds) plus bounded check.
hdr "stage 4: quint verify" "$B_CORE (inductive); $B_SPLIT (bounded, max-steps=$VERIFY_STEPS)" stage4-verify.txt
run_cmd stage4-verify.txt "inductive invariant coreInductive (TypeOK and allInvariants), all actions" \
  $QUINT verify --main=core --inductive-invariant=coreInductive core_instances.qnt || FAIL=1
for m in core_struct core_sigs; do
  n="$VERIFY_STEPS"; [ "$m" = core_sigs ] && n="$VERIFY_STEPS_SIGS"
  run_cmd stage4-verify.txt "bounded $m allInvariants max-steps=$n" \
    $QUINT verify --main="$m" --invariant=allInvariants --max-steps="$n" core_instances.qnt || FAIL=1
done

# Stage 5: every stored mutant must FAIL its target invariant with a real trace from init.
hdr "stage 5: spec mutants (each must fail)" "$B_SPLIT; max-steps=$VERIFY_STEPS" stage5-mutants.txt
while read -r mut inv; do
  [ -z "$mut" ] && continue
  if run_cmd stage5-mutants.txt "mutant $mut against $inv" $QUINT verify --main="mut_$mut" \
      --invariant="$inv" --max-steps="$VERIFY_STEPS" core_instances.qnt; then
    log stage5-mutants.txt "RESULT: mutant $mut SURVIVED"; FAIL=1
  elif echo "$LAST_OUT" | grep -q -E "violation|violated"; then log stage5-mutants.txt "RESULT: mutant $mut killed"
  else log stage5-mutants.txt "RESULT: mutant $mut ERROR (no counterexample)"; FAIL=1; fi
done < mutants.txt

# ---------------- heir_release (PR-1b) ----------------
if [ -f heir_release.qnt ]; then
  B_HEIR="owners <= 4 initial (alice, bob, carol, dave) plus heirs h1, h2; heirs drawn from {bob, h1, h2, 0x0}; other module m4337; salts {1..4}; MAX_HEIRS 3; MAX_OWNERS 5; time grid {1s, 14d-1s, 14d, 14d+1s, 30d, 180d-1s, 180d, 194d-1s, 194d, 194d+1s}"
  hdr "heir stage 2: typecheck, test" "$B_HEIR" heir-stage2-typecheck-test.txt
  for f in heir_release.qnt heir_instances.qnt; do
    run_cmd heir-stage2-typecheck-test.txt "typecheck $f" $QUINT typecheck "$f" || FAIL=1
  done
  run_cmd heir-stage2-typecheck-test.txt "scenario tests (run ...Test)" $QUINT test --main=heir --seed="$SEED" heir_instances.qnt || FAIL=1

  hdr "heir stage 3: quint run" "$B_HEIR; max-samples=$RUN_SAMPLES; max-steps=$RUN_STEPS" heir-stage3-run.txt
  run_cmd heir-stage3-run.txt "simulation, all invariants" $QUINT run --main=heir --invariant=allInvariants \
    --max-samples="$RUN_SAMPLES" --max-steps="$RUN_STEPS" --seed="$SEED" heir_instances.qnt || FAIL=1
  for w in W_neverReleased W_neverSoloCancel W_neverSync W_neverRouteB W_neverThirdSolo; do
    if run_cmd heir-stage3-run.txt "witness $w (must be violated)" $QUINT run --main=heir --invariant="$w" \
        --max-samples="$RUN_SAMPLES" --max-steps="$RUN_STEPS" --seed="$SEED" heir_instances.qnt; then
      log heir-stage3-run.txt "RESULT: witness $w NOT reached: model too weak"; FAIL=1
    elif echo "$LAST_OUT" | grep -q -E "violation|violated"; then log heir-stage3-run.txt "RESULT: witness $w reached (expected)"
    else log heir-stage3-run.txt "RESULT: witness $w ERROR"; FAIL=1; fi
  done

  # Stage 4 for the module: Apalache on a REDUCED instance (heir_small: owners <= 3, heirs <= 2, time deltas
  # {14d, 180d}, signature bundles of ecdsa with at most one bad entry, salts {1, 2}). Bounded model check,
  # not an inductive proof: the module state is too large for an inductive check at these domains.
  B_SMALL="heir_small: owners alice, bob, carol (+ heirs h1, h2, bob); other module m4337; stepV; time deltas {14d, 180d}; salts {1,2}; max-steps=$HEIR_VERIFY_STEPS"
  hdr "heir stage 4: quint verify (reduced instance)" "$B_SMALL" heir-stage4-verify.txt
  run_cmd heir-stage4-verify.txt "bounded heir_small allInvariants max-steps=$HEIR_VERIFY_STEPS" \
    $QUINT verify --main=heir_small --init=init --step=stepV --invariant=allInvariants --max-steps="$HEIR_VERIFY_STEPS" heir_instances.qnt || FAIL=1
  # T2 witnesses with Apalache: each must be violated (a trace exists), or the reduced model is too weak.
  for w in $HEIR_WITNESSES; do
    if run_cmd heir-stage4-verify.txt "witness $w (must be violated) max-steps=$HEIR_WITNESS_STEPS" \
        $QUINT verify --main=heir_small --init=init --step=stepV --invariant="$w" --max-steps="$HEIR_WITNESS_STEPS" heir_instances.qnt; then
      log heir-stage4-verify.txt "RESULT: witness $w NOT reached: reduced model too weak"; FAIL=1
    elif echo "$LAST_OUT" | grep -q -E "violation|violated"; then log heir-stage4-verify.txt "RESULT: witness $w reached (expected)"
    else log heir-stage4-verify.txt "RESULT: witness $w ERROR"; FAIL=1; fi
  done

  # Lifecycle (vault_lifecycle.qnt, migrateModule): typecheck, scenario tests, simulation, witness, mutant.
  B_LC="same instance as heir (owners <= 4, heirs from {bob, h1, h2}); migrateModule = Route A configure that replaces the module"
  hdr "lifecycle stages 2, 3, 5" "$B_LC; max-samples=$RUN_SAMPLES; max-steps=$RUN_STEPS" lifecycle.txt
  run_cmd lifecycle.txt "typecheck vault_lifecycle.qnt" $QUINT typecheck vault_lifecycle.qnt || FAIL=1
  run_cmd lifecycle.txt "scenario tests" $QUINT test --main=lifecycle --seed="$SEED" heir_instances.qnt || FAIL=1
  run_cmd lifecycle.txt "simulation, allInvariants (L1-L3 and all module invariants)" $QUINT run --main=lifecycle --init=init --step=step \
    --invariant=allInvariants --max-samples="$RUN_SAMPLES" --max-steps="$RUN_STEPS" --seed="$SEED" heir_instances.qnt || FAIL=1
  if run_cmd lifecycle.txt "witness W_neverMigratesPending (must be violated)" $QUINT run --main=lifecycle --init=init --step=step \
      --invariant=W_neverMigratesPending --max-samples="$RUN_SAMPLES" --max-steps="$RUN_STEPS" --seed="$SEED" heir_instances.qnt; then
    log lifecycle.txt "RESULT: witness W_neverMigratesPending NOT reached"; FAIL=1
  else log lifecycle.txt "RESULT: witness W_neverMigratesPending reached (expected)"; fi
  while read -r mut inv; do
    [ -z "$mut" ] && continue
    if run_cmd lifecycle.txt "lifecycle mutant $mut against $inv" $QUINT run --main="lmut_$mut" --init=init --step=step --invariant="$inv" \
        --max-samples="$RUN_SAMPLES" --max-steps="$RUN_STEPS" --seed="$SEED" heir_instances.qnt; then
      log lifecycle.txt "RESULT: lifecycle mutant $mut SURVIVED"; FAIL=1
    else log lifecycle.txt "RESULT: lifecycle mutant $mut killed"; fi
  done < lifecycle_mutants.txt

  # Stage 5 for the module: mutants by simulation (Apalache on the full module model is future work).
  hdr "heir stage 5: module mutants by simulation (each must fail)" "$B_HEIR; max-samples=$RUN_SAMPLES; max-steps=$RUN_STEPS" heir-stage5-mutants.txt
  while read -r mut inv; do
    [ -z "$mut" ] && continue
    if run_cmd heir-stage5-mutants.txt "mutant $mut against $inv" $QUINT run --main="hmut_$mut" --invariant="$inv" \
        --max-samples="$RUN_SAMPLES" --max-steps="$RUN_STEPS" --seed="$SEED" heir_instances.qnt; then
      # Random simulation missed it: the mutant must then fail at least one scenario test.
      if run_cmd heir-stage5-mutants.txt "mutant $mut: scenario tests (must fail)" $QUINT test --main="hmut_$mut" heir_instances.qnt; then
        log heir-stage5-mutants.txt "RESULT: mutant $mut SURVIVED"; FAIL=1
      else log heir-stage5-mutants.txt "RESULT: mutant $mut killed by scenario test (simulation missed it)"; fi
    elif echo "$LAST_OUT" | grep -q -E "violation|violated"; then log heir-stage5-mutants.txt "RESULT: mutant $mut killed"
    else log heir-stage5-mutants.txt "RESULT: mutant $mut ERROR (no counterexample)"; FAIL=1; fi
  done < heir_mutants.txt
fi

echo "overall: $([ $FAIL -eq 0 ] && echo PASS || echo FAIL)" | tee -a "$EV/stage5-mutants.txt"
[ -f "$EV/heir-stage5-mutants.txt" ] && echo "overall: $([ $FAIL -eq 0 ] && echo PASS || echo FAIL)" >> "$EV/heir-stage5-mutants.txt"
exit $FAIL
