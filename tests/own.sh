#!/bin/sh
# The module written without upstream's code generator (--mir-own): the
# routines, the data, the string pool, the unwind table and the imports all
# come from here, and upstream's backend is never called.  Every test
# program built that way must print what upstream's build prints and
# allocate and free as many blocks; the compiler built that way must rebuild
# the compiler as upstream's does.
#   ./tests/own.sh
# A program with a routine the lowering refuses cannot be built this way
# yet.  Those are listed in REFUSED below: the list must be exact, so that
# one more refusal fails and one fewer is noticed.
set -e
cd "$(dirname "$0")/.."
HERE=$PWD
./build.sh > /dev/null
UPS=$PWD/upstream
UP=$UPS/compiler/target/blaise
MIR=$PWD/target/blaise-mir
SRC=$UPS/compiler/src/main/pascal
STD=$UPS/stdlib/src/main/pascal
PRG=$PWD/tests/programs
REFUSED=""
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
cd "$W"
N=0
SKIP=""
for F in "$PRG"/*.pas; do
  P=$(basename "$F" .pas)
  grep -q -i "^program " "$F" || continue
  if ! "$MIR" --source "$F" --unit-path "$STD" --unit-path "$PRG" --output "$P.own" --mir-own > "$P.log" 2>&1; then
    if grep -q 'routines left without a body' "$P.log"; then
      SKIP="$SKIP $P"
      continue
    fi
    echo "FAIL own: $P does not build"
    grep -v '^note:' "$P.log" | tail -3
    exit 1
  fi
  "$UP" --source "$F" --unit-path "$STD" --unit-path "$PRG" --no-incremental --output "$P.up" > /dev/null 2>&1
  (./"$P.up" > "$P.up.out" 2>&1 < /dev/null; echo "exit $?" >> "$P.up.out")
  (./"$P.own" > "$P.own.out" 2>&1 < /dev/null; echo "exit $?" >> "$P.own.out")
  if ! cmp -s "$P.up.out" "$P.own.out"; then
    echo "FAIL own: $P prints differently"
    diff "$P.up.out" "$P.own.out" | head -10
    exit 1
  fi
  if command -v gdb > /dev/null; then
    U="$("$HERE/tests/heapcount.sh" "./$P.up")"
    M="$("$HERE/tests/heapcount.sh" "./$P.own")"
    if ! "$HERE/tests/heapsame.sh" "$P" "$U" "$M"; then
      echo "FAIL own: $P allocates and frees differently: upstream $U, own $M"
      exit 1
    fi
  fi
  N=$((N + 1))
done
if [ "$SKIP" != "$REFUSED" ]; then
  echo "FAIL own: the programs that cannot be built this way are:$SKIP"
  echo "          expected:$REFUSED"
  exit 1
fi
echo "ok  own: $N programs built without upstream's code generator print, allocate and free as upstream's builds do"

# Programs made of units of their own (tests/units):
#   unitcycle: units that use each other, one's implementation using a unit
#     whose interface uses it back, so no order analyses both whole;
#   propunit: a property written from a unit that does not use the unit
#     declaring its setter;
#   qualarr: an element of a module-level array written with its unit, where
#     two units export arrays of one name.
UNITS=$HERE/tests/units
for U in unitcycle propunit qualarr; do
  "$UP" --source "$UNITS/$U.pas" --unit-path "$UNITS" --unit-path "$STD" --no-incremental --output $U.up > /dev/null 2>&1
  ./$U.up > $U.up.out 2>&1
  for M in --mir --mir-own; do
    if ! "$MIR" --source "$UNITS/$U.pas" --unit-path "$UNITS" --unit-path "$STD" $M --output $U.x > $U.log 2>&1; then
      echo "FAIL own: $U (tests/units) does not build with $M"; grep -v '^note:' $U.log | tail -3; exit 1
    fi
    ./$U.x > $U.x.out 2>&1
    if ! cmp -s $U.up.out $U.x.out; then
      echo "FAIL own: $U (tests/units) prints differently with $M"; diff $U.up.out $U.x.out | head -6; exit 1
    fi
    if command -v gdb > /dev/null; then
      if ! "$HERE/tests/heapsame.sh" "$U" "$("$HERE/tests/heapcount.sh" "./$U.up")" "$("$HERE/tests/heapcount.sh" "./$U.x")"; then
        echo "FAIL own: $U (tests/units) allocates and frees differently with $M"; exit 1
      fi
    fi
  done
done
echo "ok  own: the programs made of several units build both ways, print what upstream's builds print, allocate and free as they do"
if [ -z "$SKIP" ]; then
  echo "ok  own: no program has a routine the lowering refuses"
else
  echo "ok  own: $(echo $SKIP | wc -w) programs have a routine the lowering refuses, the ones expected:$SKIP"
fi

# nothing of upstream's text: its string pool and its unwind labels are absent
"$MIR" --source "$PRG/shapes.pas" --unit-path "$STD" --output shapes.x --mir-own --emit-asm > own.asm 2> /dev/null
if grep -q '^__s[0-9]*:\|^\.Lunw_' own.asm; then
  echo "FAIL own: the module holds labels of upstream's backend"
  exit 1
fi
grep -q '^\.Lmir_text_lo:' own.asm
echo "ok  own: the module has no label of upstream's backend"

"$UP" --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --no-incremental --output blaise.up
"$MIR" --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --output blaise.own --mir-own
./blaise.own --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --rtl-src "$SRC" --no-incremental --output blaise.byown
cmp blaise.up blaise.byown
echo "ok  own: the compiler built without upstream's code generator rebuilds the compiler identically"
