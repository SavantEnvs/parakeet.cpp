#!/usr/bin/env bash
#
# mayhem/test.sh — RUN this repo's OWN functional test suite (already built by mayhem/build.sh).
# exit 0 = pass. EDIT per repo. PATCH-grade oracle: after an agent patches the source, the grader
# rebuilds (build.sh) then runs this. DELETE this file if the repo has no meaningful tests.
#
# IMPORTANT:
#  * Must assert BEHAVIOR/OUTPUT, not just exit status. The oracle has to check asserted values /
#    golden-output diffs / known-answer results — so a PATCH that "fixes" a bug by making the program
#    exit(0) (or any no-op) FAILS here. Running inputs and checking only "exit 0 / didn't crash" is
#    NOT a functional test (it's trivially reward-hackable) — use the project's real assertion suite.
#  * Do NOT build here — mayhem/build.sh already compiled the test suite (with the project's normal
#    flags). This script only RUNS the pre-built tests and reports counts. If the test runner is
#    missing, that's a build.sh bug — fail loudly rather than silently rebuilding.
#  * REQUIRED OUTPUT — a CTRF (https://ctrf.io) summary so Mayhem/the PATCH grader reads the counts:
#      - writes a CTRF JSON report to ${CTRF_REPORT:-$SRC/ctrf-report.json}, and
#      - prints a one-line `CTRF {...}` marker to stdout (same JSON, compact).
#    Only `results.summary` (with tests/passed/failed/pending/skipped/other) is required.
#    Use the emit_ctrf helper below; it computes tests = passed+failed+skipped and sets the exit
#    code (0 iff failed==0). Map your framework's output to passed/failed/skipped.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"   # build parallelism; env-overridable, falls back to nproc (use -j"$MAYHEM_JOBS")
cd "$SRC"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
# Writes a CTRF report (file + stdout `CTRF {...}` marker) and returns non-zero iff failed>0.
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

# 1) A subset of upstream's ctest binaries that need no external model (built by build.sh with
#    normal flags). Exit 0 = pass, 77 = skip (upstream's SKIP_RETURN_CODE), else fail.
T="$SRC/build-tests/tests"
LIST="$SRC/build-tests/mayhem-tests.txt"
[ -f "$LIST" ] || { echo "missing $LIST — run mayhem/build.sh" >&2; emit_ctrf parakeet-tests 0 1; exit 1; }
passed=0; failed=0; skipped=0
while read -r t; do
  [ -x "$T/$t" ] || { echo "FAIL $t (missing binary)"; failed=$((failed+1)); continue; }
  (cd "$SRC" && "$T/$t" >/tmp/pk-test-$t.log 2>&1); rc=$?
  case $rc in 0) passed=$((passed+1)); echo "PASS $t";; 77) skipped=$((skipped+1)); echo "SKIP $t";;
              *) failed=$((failed+1)); echo "FAIL $t (rc=$rc)"; tail -5 /tmp/pk-test-$t.log;; esac
done < "$LIST"

# 2) Known-answer checks through parakeet-cli (golden output from the upstream fixtures and the
#    two VAD models committed under mayhem/models).
CLI="$SRC/build-tests/examples/cli/parakeet-cli"
M="$SRC/mayhem/models"; F="$SRC/tests/fixtures"
check() {  # name expected cmd...
  local name="$1" want="$2"; shift 2
  local got; got="$("$@" 2>/dev/null)"
  if [ "$got" = "$want" ]; then passed=$((passed+1)); echo "PASS $name"
  else failed=$((failed+1)); echo "FAIL $name"; echo "  want: $want"; echo "  got:  $got"; fi
}
check silero-speech '{"mode":"speech","duration":7.435,"frame_sec":0.032,"backend":"cpu","segments":[{"start":0.514,"end":3.102},{"start":3.330,"end":4.542},{"start":5.058,"end":7.134}]}' \
  "$CLI" vad --model "$M/silero-vad-f16.gguf" --input "$F/speech.wav"
check silero-clip '{"mode":"speech","duration":2.000,"frame_sec":0.032,"backend":"cpu","segments":[]}' \
  "$CLI" vad --model "$M/silero-vad-f16.gguf" --input "$F/clip.wav"
check ultra-speech '{"mode":"speech","duration":7.435,"frame_sec":0.080,"backend":"cpu","segments":[{"start":0.480,"end":4.560},{"start":5.040,"end":7.200}]}' \
  "$CLI" vad --model "$M/ultra-vad-q8_0.gguf" --input "$F/speech.wav"
check ultra-segments '{"mode":"segments","duration":7.435,"frame_sec":0.080,"backend":"cpu","segments":[{"start":0.000,"end":7.435}]}' \
  "$CLI" vad --model "$M/ultra-vad-q8_0.gguf" --input "$F/speech.wav" --mode segments
check registry-v1 "$(cat "$SRC/mayhem/testdata/registry_v1.expected")" "$CLI" registry "$SRC/mayhem/testdata/registry_v1.bin"
check registry-v2 "$(cat "$SRC/mayhem/testdata/registry_v2.expected")" "$CLI" registry "$SRC/mayhem/testdata/registry_v2.bin"

emit_ctrf parakeet-tests "$passed" "$failed" "$skipped"
