#!/usr/bin/env bash
# mayhem/build.sh — builds parakeet.cpp (ggml + libparakeet + ced.cpp + voice-detect.cpp +
# parakeet-cli) with the sanitizers and SanCov, links the fuzz harnesses + standalone
# reproducers against it, and builds a subset of upstream's ctest suite + parakeet-cli with
# NORMAL flags for mayhem/test.sh. Idempotent and offline (submodules come with the checkout).
set -euo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
export SANITIZER_FLAGS DEBUG_FLAGS CC CXX LIB_FUZZING_ENGINE MAYHEM_JOBS COVERAGE_FLAGS
cd "$SRC"

# SanCov on the project when a fuzzing engine is in use (empty engine → none).
COV_FLAGS=""
[ -n "$LIB_FUZZING_ENGINE" ] && COV_FLAGS="-fsanitize=fuzzer-no-link"
# UBSan pointer-overflow is relaxed: ggml sizes its graph/tensor arenas by walking offsets from a
# NULL base (ggml.c incr_ptr_aligned, ggml_graph_nbytes), and UBSan function is relaxed: ggml-cpu
# calls its vec_dot kernels through a type-punned pointer (ggml-cpu.c type_traits_cpu); both trip on
# every input. ASan and
# the rest of UBSan stay on and halting.
UB_RELAX=""
[ -n "$SANITIZER_FLAGS" ] && UB_RELAX="-fno-sanitize=pointer-overflow,function"
FLAGS="-O1 $SANITIZER_FLAGS $UB_RELAX $COV_FLAGS $DEBUG_FLAGS"

COMMON=(-DGGML_NATIVE=OFF -DGGML_OPENMP=OFF -DBUILD_SHARED_LIBS=OFF -DPARAKEET_BUILD_SERVER=OFF
        -DGGML_BUILD_TESTS=OFF -DGGML_BUILD_EXAMPLES=OFF)

# 1) Sanitized + instrumented project and CLI. The LSan-off hook is linked into every executable
#    (the CLI file-input targets too) through CMAKE_EXE_LINKER_FLAGS.
mkdir -p build-fuzz
$CXX $SANITIZER_FLAGS $DEBUG_FLAGS -c "$SRC/mayhem/lsan_off.cc" -o "$SRC/build-fuzz/lsan_off.o"
cmake -S . -B build-fuzz "${COMMON[@]}" -DCMAKE_BUILD_TYPE= -DPARAKEET_BUILD_TESTS=OFF \
      -DCMAKE_C_FLAGS="$FLAGS" -DCMAKE_CXX_FLAGS="$FLAGS" -DCMAKE_EXE_LINKER_FLAGS="$SRC/build-fuzz/lsan_off.o"
cmake --build build-fuzz -j"$MAYHEM_JOBS" --target parakeet

# Every static library the CLI link used (libparakeet.a already carries dr_wav).
mapfile -t LIBS < <(find build-fuzz -name 'libparakeet.a'; find build-fuzz -name '*.a' ! -name 'libparakeet.a' | sort)
INC=(-I"$SRC/include" -I"$SRC/third_party/ggml/include" -I"$SRC/mayhem/harnesses")
LINK=(-Wl,--start-group "${LIBS[@]}" -Wl,--end-group -lpthread -ldl -lm)

$CC $SANITIZER_FLAGS $DEBUG_FLAGS -c "$STANDALONE_FUZZ_MAIN" -o build-fuzz/standalone_main.o

EXTRA_OBJS=()
harness() {  # name source [extra cxxflags...]
  local name="$1" src="$2"; shift 2
  $CXX -std=c++17 -O1 $SANITIZER_FLAGS $COV_FLAGS $DEBUG_FLAGS "$@" "${INC[@]}" -c "$src" -o "build-fuzz/$name.o"
  $CXX $SANITIZER_FLAGS $DEBUG_FLAGS $LIB_FUZZING_ENGINE "build-fuzz/$name.o" "${EXTRA_OBJS[@]}" build-fuzz/lsan_off.o "${LINK[@]}" -o "$SRC/$name"
  $CXX $SANITIZER_FLAGS $DEBUG_FLAGS "build-fuzz/$name.o" "${EXTRA_OBJS[@]}" build-fuzz/standalone_main.o build-fuzz/lsan_off.o "${LINK[@]}" -o "$SRC/$name-standalone"
}
H="$SRC/mayhem/harnesses"
harness fuzz_gguf_load        "$H/fuzz_gguf_load.cpp"
harness fuzz_speaker_registry "$H/fuzz_speaker_registry.cpp"
harness fuzz_vad_silero       "$H/fuzz_vad.cpp" -DPK_VAD_MODEL='"silero-vad-f16.gguf"'
harness fuzz_vad_ultra        "$H/fuzz_vad.cpp" -DPK_VAD_MODEL='"ultra-vad-q8_0.gguf"'

# parakeet-cli `info` / `quantize`: upstream's examples/cli/main.cpp, unmodified, compiled with its
# main() renamed so a libFuzzer harness drives the real subcommand dispatch in-process.
$CXX -std=c++17 -O1 $SANITIZER_FLAGS $UB_RELAX $COV_FLAGS $DEBUG_FLAGS -DGGML_USE_CPU -Dmain=parakeet_cli_main \
     -I"$SRC/src" -I"$SRC/include" -I"$SRC/third_party/ggml/include" \
     -c "$SRC/examples/cli/main.cpp" -o build-fuzz/parakeet_cli_main.o
EXTRA_OBJS=(build-fuzz/parakeet_cli_main.o)
harness fuzz_cli_info         "$H/fuzz_cli.cpp" -DPK_CLI_CMD='"info"'
harness fuzz_cli_quantize     "$H/fuzz_cli.cpp" -DPK_CLI_CMD='"quantize"'
EXTRA_OBJS=()

# 2) Test suite + CLI with the project's normal flags (independent tree).
TESTS=(test_audio_io test_fft test_mel test_vad_segmenter test_vad_options test_vad_run_gate
       test_word_filter test_speaker_registry test_speaker_fingerprint test_write_atomic test_bundle
       test_silero_load_negative test_ternary_load_negative test_unified_synthetic test_silero_framer)
cmake -S . -B build-tests "${COMMON[@]}" -DCMAKE_BUILD_TYPE=Release -DPARAKEET_BUILD_TESTS=ON \
      -DCMAKE_C_FLAGS="$COVERAGE_FLAGS" -DCMAKE_CXX_FLAGS="$COVERAGE_FLAGS"
cmake --build build-tests -j"$MAYHEM_JOBS" --target parakeet-cli "${TESTS[@]}"
printf '%s\n' "${TESTS[@]}" > build-tests/mayhem-tests.txt
