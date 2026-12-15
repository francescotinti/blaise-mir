#!/bin/sh
# Upstream's own test suite, built by upstream and built through the IR: the
# two runs must report the same thing, test by test.
#   ./tests/suite.sh             compare the two runs (about four minutes)
#   ./tests/suite.sh --coverage  also count the IR routines the suite executes
# The suite links the compiler's units, so it runs code the self-rebuild of
# check.sh never reaches: the arm64 backend, the Mach-O and PE writers, the
# error paths.  Some of its tests fail here for want of their environment;
# what matters is that they fail the same way in both runs.
set -e
cd "$(dirname "$0")/.."
HERE=$PWD
./build.sh > /dev/null
UPS=$PWD/upstream
UP=$UPS/compiler/target/blaise
MIR=$PWD/target/blaise-mir
SRC=$UPS/compiler/src/main/pascal
TST=$UPS/compiler/src/test/pascal
STD=$UPS/stdlib/src/main/pascal
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
# the suite expects to run in upstream's compiler directory; give it a tree
# of links there, so that what it writes stays out of the submodule
mkdir -p "$W/tree/compiler" "$W/bin"
for d in stdlib runtime tests docs bindings plugins tools; do
  [ -e "$UPS/$d" ] && ln -s "$UPS/$d" "$W/tree/$d"
done
ln -s "$UPS/compiler/src" "$W/tree/compiler/src"
cd "$W"
"$MIR" --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --output blaise.up
"$MIR" --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --output blaise.ir --mir
"$UP" --source "$TST/TestRunner.pas" --unit-path "$TST" --unit-path "$SRC" --unit-path "$STD" \
  --no-incremental --output tr.up 2> /dev/null
"$MIR" --source "$TST/TestRunner.pas" --unit-path "$TST" --unit-path "$SRC" --unit-path "$STD" \
  --output tr.ir --mir --mir-symbols 2> tr.syms
# both runs under the same names: some tests print the path of the binary
run() {
  cp "$1" bin/TestRunner
  cp "$2" bin/blaise
  (cd tree/compiler && rm -rf target && ../../bin/TestRunner > "$W/$3" 2>&1 || true)
}
run tr.up blaise.up up.out
run tr.ir blaise.ir ir.out
if ! cmp -s up.out ir.out; then
  echo "FAIL: upstream's tests report differently when built through the IR"
  diff up.out ir.out | head -20
  exit 1
fi
grep -q -E '^(OK|FAIL) \(' ir.out
echo "ok  suite: upstream's tests report the same built through the IR: $(grep -E '^(OK|FAIL) \(' ir.out)"
if [ "$1" = --coverage ]; then
  cd tree/compiler && rm -rf target
  echo "ok  suite: IR routines executed, of those in the test binary: $("$HERE/tests/ircoverage.sh" "$W/tr.syms" ../../bin/TestRunner)"
fi
