#!/bin/sh
# Writes the data of the classes and interfaces of every test program, of the
# two test suites and of the compiler from the declarations alone, and
# requires each block to be the one upstream's backend wrote: none written
# differently, none that upstream's text lacks.  The same run requires the
# walk to meet exactly the routines upstream's text has, each bound the same
# way, and the rule for a variable's label to give the label that text has.
#   ./tests/data.sh
set -e
cd "$(dirname "$0")/.."
./build.sh > /dev/null
UPS=$PWD/upstream
MIR=$PWD/target/blaise-mir
SRC=$UPS/compiler/src/main/pascal
STD=$UPS/stdlib/src/main/pascal
PRG=$PWD/tests/programs
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
cd "$W"
FAIL=0
SAME=0
LEFT=0
HEADS=0
LABELS=0
N=0
one() {
  NAME=$1
  shift
  "$MIR" "$@" --output out --mir-report > /dev/null 2> rep || true
  if ! grep -q 'label(s) of data' rep || grep -q '^data[dxf] ' rep ||
     ! grep -q ' 0 written differently, .* 0 written here that' rep ||
     ! grep -q ' 0 bound another way, 0 expected that' rep ||
     ! grep -q 'as the assembly does, 0 otherwise' rep ||
     ! grep -q 'copied as upstream copies them, 0 otherwise' rep; then
    echo "FAIL data: $NAME"
    grep '^data[dxf] \|^headd \|^extra \|^labeld \|^asmd \|label(s) of data\|bound as\|variable label' rep | head -8
    FAIL=1
  else
    SAME=$((SAME + $(sed -n 's/.*: \([0-9]*\) written the same here.*/\1/p' rep)))
    LEFT=$((LEFT + $(sed -n 's/.* \([0-9]*\) not written here.*/\1/p' rep)))
    HEADS=$((HEADS + $(sed -n 's/^\([0-9]*\) routine(s) bound as.*/\1/p' rep)))
    LABELS=$((LABELS + $(sed -n 's/^\([0-9]*\) variable label(s).*/\1/p' rep)))
  fi
  N=$((N + 1))
}
for P in "$PRG"/*.pas; do
  one "$(basename "$P" .pas)" --source "$P" --unit-path "$STD" --unit-path "$PRG"
done
one stdlib-suite --source "$UPS/stdlib/src/test/pascal/testrunner.pas" \
  --unit-path "$UPS/stdlib/src/test/pascal" --unit-path "$STD" --unit-path "$SRC"
one compiler-suite --source "$UPS/compiler/src/test/pascal/TestRunner.pas" \
  --unit-path "$UPS/compiler/src/test/pascal" --unit-path "$SRC" --unit-path "$STD"
one compiler --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD"
[ $FAIL -eq 0 ] || exit 1
echo "ok  data: $N programs, $SAME blocks written as upstream writes them; $LEFT labels of upstream's not written here (its string pool and its own scratch)"
echo "ok  routines: $HEADS met by the walk and bound as upstream binds them, none missing or extra; $LABELS variable labels given by rule as upstream's text has them"
