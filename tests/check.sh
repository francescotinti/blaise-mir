#!/bin/sh
# Stage-0 checks: blaise-mir must reproduce the pinned upstream compiler.
#   ./tests/check.sh          the two sample programs and the splice
#   ./tests/check.sh --self   also the upstream compiler itself (about a minute)
set -e
cd "$(dirname "$0")/.."
UP=$PWD/upstream/compiler/target/blaise
MIR=$PWD/target/blaise-mir
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
cp tests/programs/* "$W"
cd "$W"
for t in routines shapes; do
  "$UP" --source $t.pas --no-incremental --output $t.up
  "$MIR" --source $t.pas --output $t.mir
  cmp $t.up $t.mir
  ./$t.up > $t.up.out
  ./$t.mir > $t.mir.out
  cmp $t.up.out $t.mir.out
  echo "ok  $t: binary and output identical"
done
"$MIR" --source routines.pas --output spliced --replace Fib=fib_body.s
[ "$(./spliced | head -1)" = 6765 ]
echo "ok  splice: replaced Fib returns the same value"
if "$MIR" --source routines.pas --output bad --replace Greet=fib_body.s 2>/dev/null; then
  echo "FAIL: a routine in the unwind table was replaced"; exit 1
fi
echo "ok  splice: a routine in the unwind table is refused"
"$UP" --source intmath.pas --no-incremental --output intmath.up
"$MIR" --source intmath.pas --output intmath.mir --mir-report 2> intmath.rep
./intmath.up > intmath.up.out
./intmath.mir > intmath.mir.out
cmp intmath.up.out intmath.mir.out
grep -q '^9 routine(s) through the IR, 0 kept from upstream$' intmath.rep
echo "ok  ir: nine routines compiled through the IR give the same output"
if [ "$1" = "--self" ]; then
  SRC=$OLDPWD/upstream/compiler/src/main/pascal
  STD=$OLDPWD/upstream/stdlib/src/main/pascal
  "$UP" --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --no-incremental --output blaise.up
  "$MIR" --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --output blaise.mir
  cmp blaise.up blaise.mir
  echo "ok  self: the upstream compiler built through blaise-mir is identical"
  "$MIR" --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --output blaise.ir --mir-report 2> self.rep
  ./blaise.ir --source shapes.pas --no-incremental --rtl-src "$SRC" --unit-path "$STD" --output shapes.byir
  cmp shapes.up shapes.byir
  echo "ok  self: the compiler with IR routines ($(tail -1 self.rep)) compiles identically"
fi
