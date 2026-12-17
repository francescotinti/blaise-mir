#!/bin/sh
# Upstream's own test suites, the standard library's and the compiler's, built
# by upstream and built through the IR: the two runs of each must report the
# same thing, test by test.
#   ./tests/suite.sh             compare the two runs (about fifteen minutes)
#   ./tests/suite.sh --coverage  also count the IR routines the suite executes
#   ./tests/suite.sh --own       the IR run's binaries written without upstream's code generator
# The suite links the compiler's units, so it runs code the self-rebuild of
# check.sh never reaches: the arm64 backend, the Mach-O and PE writers, the
# error paths.  Some of its tests fail here for want of their environment;
# what matters is that they fail the same way in both runs.
set -e
cd "$(dirname "$0")/.."
HERE=$PWD
./build.sh > /dev/null
# --own: the binaries of the IR run are written without upstream's code
# generator (--mir-own) instead of into upstream's text (--mir)
MODE=--mir
WHAT="built through the IR"
if [ "$1" = --own ]; then
  MODE=--mir-own
  WHAT="built without upstream's code generator"
fi
UPS=$PWD/upstream
UP=$UPS/compiler/target/blaise
MIR=$PWD/target/blaise-mir
SRC=$UPS/compiler/src/main/pascal
TST=$UPS/compiler/src/test/pascal
STD=$UPS/stdlib/src/main/pascal
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
START=$(date +%s)
# the suite expects to run in upstream's compiler directory; give it a tree
# of links there, so that what it writes stays out of the submodule
mkdir -p "$W/tree/compiler"
for d in stdlib runtime tests docs bindings plugins tools; do
  [ -e "$UPS/$d" ] && ln -s "$UPS/$d" "$W/tree/$d"
done
ln -s "$UPS/compiler/src" "$W/tree/compiler/src"
cd "$W"

# The standard library's suite: a test runner of its own, in stdlib/target.
SST=$UPS/stdlib/src/test/pascal
mkdir -p "$W/lib/stdlib" "$W/lib/compiler"
ln -s "$UPS/stdlib/src" "$W/lib/stdlib/src"
ln -s "$UPS/compiler/src" "$W/lib/compiler/src"
ln -s "$UPS/tests" "$W/lib/tests"
"$UP" --source "$SST/testrunner.pas" --unit-path "$SST" --unit-path "$STD" --unit-path "$SRC" \
  --no-incremental --output sr.up 2> /dev/null
"$MIR" --source "$SST/testrunner.pas" --unit-path "$SST" --unit-path "$STD" --unit-path "$SRC" \
  --output sr.ir $MODE --mir-symbols 2> sr.syms
for V in up ir; do
  rm -rf lib/stdlib/target
  mkdir lib/stdlib/target
  cp sr.$V lib/stdlib/target/testrunner
  (cd lib/stdlib && ./target/testrunner > "$W/lib.$V.out" 2>&1 || true)
done
if ! cmp -s lib.up.out lib.ir.out; then
  echo "FAIL: the standard library's tests report differently when $WHAT"
  diff lib.up.out lib.ir.out | head -20
  exit 1
fi
grep -q -E '^(OK|FAIL) \(' lib.ir.out
echo "ok  suite: the standard library's tests report the same $WHAT: $(grep -E '^(OK|FAIL) \(' lib.ir.out)"
if [ "$1" = --coverage ]; then
  echo "ok  suite: IR routines executed, of those in the library's test binary: $(cd lib/stdlib && "$HERE/tests/ircoverage.sh" "$W/sr.syms" ./target/testrunner)"
fi

"$MIR" --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --output blaise.up
"$MIR" --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --output blaise.ir $MODE
"$UP" --source "$TST/TestRunner.pas" --unit-path "$TST" --unit-path "$SRC" --unit-path "$STD" \
  --no-incremental --output tr.up 2> /dev/null
"$MIR" --source "$TST/TestRunner.pas" --unit-path "$TST" --unit-path "$SRC" --unit-path "$STD" \
  --output tr.ir $MODE --mir-symbols 2> tr.syms
# The suite finds everything from where its binary is: the compiler beside
# it in compiler/target, with its configuration, and the sources two levels
# up.  Both runs use the same names, since some tests print those paths, and
# each starts from an empty target, so neither sees the other's caches.
run() {
  rm -rf tree/compiler/target
  mkdir tree/compiler/target
  cp "$1" tree/compiler/target/TestRunner
  cp "$2" tree/compiler/target/blaise
  cp "$UPS/compiler/target/blaise.cfg" tree/compiler/target/
  (cd tree/compiler && ./target/TestRunner > "$W/$3" 2>&1 || true)
}
run tr.up blaise.up up.out
run tr.ir blaise.ir ir.out
cp up.out "$HERE/target/suite.up.out"
cp ir.out "$HERE/target/suite.ir.out"
if ! cmp -s up.out ir.out; then
  echo "FAIL: upstream's tests report differently when $WHAT"
  diff up.out ir.out | head -20
  exit 1
fi
grep -q -E '^(OK|FAIL) \(' ir.out
echo "ok  suite: upstream's tests report the same $WHAT: $(grep -E '^(OK|FAIL) \(' ir.out)"
if [ "$1" = --coverage ]; then
  cd tree/compiler
  echo "ok  suite: IR routines executed, of those in the test binary: $("$HERE/tests/ircoverage.sh" "$W/tr.syms" ./target/TestRunner)"
  cp "$W/tr.syms.unreached" "$HERE/target/suite.unreached"
  cp "$W/tr.syms" "$HERE/target/suite.syms"
fi
