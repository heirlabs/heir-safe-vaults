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
B_SPLIT="owners <= 3; modules <= 2; action set split: structural (owner/module/guard paths) and signatures (approveHash + checkSignatures)"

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
  run_cmd stage4-verify.txt "bounded $m allInvariants max-steps=$VERIFY_STEPS" \
    $QUINT verify --main="$m" --invariant=allInvariants --max-steps="$VERIFY_STEPS" core_instances.qnt || FAIL=1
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

echo "overall: $([ $FAIL -eq 0 ] && echo PASS || echo FAIL)" | tee -a "$EV/stage5-mutants.txt"
exit $FAIL
