#!/bin/sh
# Runs the compiler built with IR routines the ways the self-rebuild never
# does (other targets, incremental builds, dumps, errors) and requires what
# it writes to be what upstream's compiler writes: every file, both streams,
# the exit code.
#   ./tests/workloads.sh             compare (some minutes)
#   ./tests/workloads.sh --coverage  also list the IR routines no workload,
#                                    nor the self-rebuild, ever runs
set -e
cd "$(dirname "$0")/.."
HERE=$PWD
./build.sh > /dev/null
UPS=$PWD/upstream
MIR=$PWD/target/blaise-mir
SRC=$UPS/compiler/src/main/pascal
STD=$UPS/stdlib/src/main/pascal
PRG=$PWD/tests/programs
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
cd "$W"
"$MIR" --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --output blaise.up
"$MIR" --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --output blaise.ir \
  --mir --mir-symbols 2> syms
mkdir bin

# one workload: a name, then the compiler's arguments.  It runs in a
# directory of its own, under the same path for both compilers.
plain() {
  NAME=$1
  shift
  rm -rf run
  mkdir run
  (cd run && "$W/bin/blaise" --rtl-src "$SRC" --rtl-cache "$W/cache" "$@" > stdout 2> stderr; echo $? > exitcode) || true
  case $NAME in
    run-*)
      # what the external tools write differs from one run to the next, with
      # upstream's compiler too: the program is compared by what it prints
      (cd run && ./out > ran 2>&1; echo $? >> ran; rm -f out) || true
      ;;
  esac
  # an interface file records which compiler binary wrote it
  for F in run/*.bif; do
    [ -e "$F" ] && LC_ALL=C sed -i -E 's/\+bin[0-9a-f]{16}/+bin/' "$F"
  done
  mv run "res.$V/$NAME"
}
covered() {
  NAME=$1
  shift
  rm -rf run
  mkdir run
  cp syms "syms.$NAME"
  (cd run && "$HERE/tests/ircoverage.sh" "$W/syms.$NAME" "$W/bin/blaise" --rtl-src "$SRC" --rtl-cache "$W/cache" "$@" > /dev/null) || true
}
workloads() {
  $RUN self      --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --no-incremental --output out
  $RUN version   --version
  $RUN help      --help
  $RUN paths     --print-unit-paths --unit-path "$STD"
  $RUN incr1     --source "$PRG/dynarrays.pas" --unit-path "$STD" --unit-cache "$W/ucache" --output out
  $RUN incr2     --source "$PRG/dynarrays.pas" --unit-path "$STD" --unit-cache "$W/ucache" --output out
  $RUN static    --source "$PRG/buffers.pas" --unit-path "$STD" --no-incremental --static --output out
  $RUN dynamic   --source "$PRG/buffers.pas" --unit-path "$STD" --no-incremental --dynamic --output out
  $RUN debug     --source "$PRG/buffers.pas" --unit-path "$STD" --no-incremental --debug --output out
  $RUN opdf      --source "$PRG/buffers.pas" --unit-path "$STD" --no-incremental --debug-opdf --output out
  $RUN asm       --source "$PRG/dynarrays.pas" --unit-path "$STD" --emit-asm
  $RUN ast       --source "$PRG/dynarrays.pas" --unit-path "$STD" --dump-ast
  $RUN check     --source "$PRG/dynarrays.pas" --unit-path "$STD" --check
  $RUN xref      --source "$PRG/dynarrays.pas" --unit-path "$STD" --check --emit-xref xref.tsv
  $RUN tokens    --source "$PRG/dynarrays.pas" --emit-tokens tokens.tsv
  $RUN iface     --source "$PRG/dynarrays.pas" --unit-path "$STD" --emit-iface . --no-incremental --output out
  $RUN narrowing --source "$PRG/buffers.pas" --unit-path "$STD" --check --warn-narrowing
  $RUN faulty    --source "$HERE/tests/faulty.pas" --output out
  $RUN faultyjs  --source "$HERE/tests/faulty.pas" --check --diagnostics=json
  $RUN broken    --source "$HERE/tests/broken.pas" --output out
  $RUN missing   --source "$W/no-such-file.pas" --output out
  $RUN run-external --source "$PRG/buffers.pas" --unit-path "$STD" --no-incremental --assembler external --linker external --output out
  for T in linux-arm64 macos-arm64 windows-x86_64 freebsd-x86_64 linux-i386; do
    $RUN "asm-$T" --source "$PRG/dynarrays.pas" --unit-path "$STD" --target "$T" --emit-asm
    $RUN "bin-$T" --source "$PRG/dynarrays.pas" --unit-path "$STD" --target "$T" --no-incremental --output out
  done
  $RUN asm-self-arm64 --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --target macos-arm64 --emit-asm
}

for V in up ir; do
  cp "blaise.$V" bin/blaise
  rm -rf cache ucache "res.$V"
  mkdir "res.$V"
  RUN=plain
  workloads
done
if ! diff -r res.up res.ir > diff.out 2>&1; then
  echo "FAIL: the compiler with IR routines writes something else than upstream's"
  head -20 diff.out
  exit 1
fi
N=$(ls res.ir | wc -l)
FAILED=$(grep -L '^0$' res.ir/*/exitcode | wc -l)
echo "ok  workloads: $N runs of the compiler with IR routines write what upstream's writes ($FAILED of them end in an error, the same one)"
if [ "$1" = --coverage ]; then
  rm -rf cache ucache
  RUN=covered
  workloads
  sort syms.*.unreached | uniq -c | awk -v n="$(ls syms.*.unreached | wc -l)" '$1 == n { print $2 }' > never
  mkdir -p "$HERE/target"
  cp never "$HERE/target/workloads.unreached"
  cp syms "$HERE/target/workloads.syms"
  echo "ok  workloads: IR routines no workload runs: $(wc -l < never) of $(grep -c '^sym' syms) (target/workloads.unreached)"
fi
