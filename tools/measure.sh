#!/bin/sh
# What the optimiser buys: for the Blaise compiler and for blaise-mir itself,
# built by upstream, by blaise-mir (--mir-own) and by blaise-mir with
# --mir-opt, the size of the code, the number of instructions, and how long
# the compiler so built takes to compile the compiler.
# usage: tools/measure.sh [RUNS]      (RUNS: timed runs of each build, default 3)
set -e
cd "$(dirname "$0")/.."
ROOT=$(pwd)
MIR=$ROOT/target/blaise-mir
UP=$ROOT/upstream/compiler/target/blaise
SRC=$ROOT/upstream/compiler/src/main/pascal
STD=$ROOT/upstream/stdlib/src/main/pascal
RUNS=${1:-3}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"

text() { size "$1" | tail -1 | awk '{print $1}'; }
instr() { grep -c '^	[a-z]' "$1"; }
# the best of RUNS runs, user + system seconds
best() {
  b=""
  i=0
  while [ $i -lt "$RUNS" ]; do
    t=$( { /usr/bin/time -f "%U %S" "$@" > /dev/null 2> time.err; } 2>&1; tail -1 time.err | awk '{printf "%.2f", $1 + $2}')
    if [ -z "$b" ] || [ "$(echo "$t < $b" | bc)" = 1 ]; then b=$t; fi
    i=$((i + 1))
  done
  echo "$b"
}

one() {  # NAME SOURCE UNITPATHS...
  name=$1; src=$2; shift 2
  paths=""
  for p in "$@"; do paths="$paths --unit-path $p"; done
  "$UP" --source "$src" $paths --no-incremental --output $name.up > /dev/null 2>&1
  "$UP" --source "$src" $paths --no-incremental --emit-asm > $name.up.s 2> /dev/null
  "$MIR" --source "$src" $paths --mir-own --output $name.own > /dev/null 2>&1
  "$MIR" --source "$src" $paths --mir-own --emit-asm > $name.own.s 2> /dev/null
  "$MIR" --source "$src" $paths --mir-own --mir-opt --output $name.opt > /dev/null 2>&1
  "$MIR" --source "$src" $paths --mir-own --mir-opt --emit-asm > $name.opt.s 2> /dev/null
  for b in up own opt; do
    echo "$name $b: code $(text $name.$b) bytes, $(instr $name.$b.s) instructions"
  done
}

one blaise "$SRC/Blaise.pas" "$SRC" "$STD"
one blaise-mir "$ROOT/src/main/pascal/BlaiseMir.pas" "$ROOT/src/main/pascal" "$SRC" "$STD"
for b in up own opt; do
  echo "blaise $b: compiles the compiler in $(best ./blaise.$b --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --rtl-src "$SRC" --no-incremental --output out.$b) s"
done
cmp -s out.up out.own && cmp -s out.up out.opt && echo "the three compilers write the same compiler" || echo "DIFFERENT: the three compilers do not write the same compiler"
