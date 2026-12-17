#!/bin/sh
# A program built with --debug reports at exit the objects, strings and
# arrays it never gave back, each object with the unit and line that made
# it.  The report of a program blaise-mir builds is upstream's:
#
#  - every test program, built on its own (--mir-own), with upstream's
#    backend for the rest (--mir) and by upstream, prints the same lines,
#    report included, and ends the same;
#  - the image built on its own is the one upstream's linker writes from
#    the same objects (--debug asks for the loader, as upstream has it);
#  - the compiler built with --debug either way reports the same after a
#    compilation.
#
# Lines are compared sorted: the report walks a table keyed by address, and
# the loader places a program elsewhere at every run, so upstream's own
# report changes order from one run to the next.
set -u
cd "$(dirname "$0")/.."
ROOT=$(pwd)
MIR="$ROOT/target/blaise-mir"
UP="$ROOT/upstream/compiler"
STD="$ROOT/upstream/stdlib/src/main/pascal"
PRG="$ROOT/tests/programs"
HERE="$ROOT/tests/leak"
export BLAISE_MIR_UPSTREAM="$UP/target/blaise"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"
FAIL=0

ls "$PRG"/*.pas "$HERE"/*.pas | xargs -P "$(nproc)" -I{} sh "$HERE/one.sh" {} "$MIR" "$UP/target/blaise" "$STD" "$PRG"
N=0; REPORTS=0
for src in "$PRG"/*.pas "$HERE"/*.pas; do
  p=$(basename "$src" .pas)
  N=$((N+1))
  if grep -q "not built" $p.up.out; then
    echo "FAIL leak: $p: upstream did not build it"; FAIL=1; continue
  fi
  if ! grep -q "the program is the one upstream's linker writes" $p.log; then
    echo "FAIL leak: $p: $(grep -v '^note' $p.log | head -1)"; FAIL=1; continue
  fi
  if ! cmp -s $p.up.out $p.own.out; then
    echo "FAIL leak: $p: built on its own it prints otherwise"; diff $p.up.out $p.own.out | head -6; FAIL=1; continue
  fi
  if ! cmp -s $p.up.out $p.hyb.out; then
    echo "FAIL leak: $p: built with upstream's backend for the rest it prints otherwise"; diff $p.up.out $p.hyb.out | head -6; FAIL=1; continue
  fi
  grep -q "Blaise leak report" $p.up.out && REPORTS=$((REPORTS+1))
done
if ! grep -q " at leaks:" leaks.up.out; then
  echo "FAIL leak: upstream's build of leaks.pas names no line: the check checks nothing"; FAIL=1
fi
[ $FAIL -eq 0 ] && echo "ok  leak: $N programs built with --debug print what upstream's builds print and end the same, $REPORTS of them with a leak report"

# the compiler
"$MIR" --source "$UP/src/main/pascal/Blaise.pas" --unit-path "$UP/src/main/pascal" --unit-path "$STD" --mir-own --debug --mir-check-link --output bc.own > bc.log 2>&1
"$UP/target/blaise" --source "$UP/src/main/pascal/Blaise.pas" --unit-path "$UP/src/main/pascal" --unit-path "$STD" --no-incremental --debug --output bc.up > bc.uplog 2>&1
if ! grep -q "the program is the one upstream's linker writes" bc.log || [ ! -x bc.up ]; then
  echo "FAIL leak: the compiler: $(grep -v '^note' bc.log | tail -1)"; FAIL=1
else
  for b in up own; do
    ./bc.$b --source "$HERE/leaks.pas" --unit-path "$STD" --no-incremental --output l.$b > r.$b 2>&1
    echo "exit $?" >> r.$b
    sort r.$b > rs.$b
  done
  if cmp -s rs.up rs.own && cmp -s l.up l.own; then
    echo "ok  leak: the compiler built with --debug writes the same program and reports the same ($(grep -c '^  - ' rs.up) lines)"
  else
    echo "FAIL leak: the compiler built with --debug reports otherwise"; diff rs.up rs.own | head -8; FAIL=1
  fi
fi
exit $FAIL
