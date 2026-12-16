#!/bin/sh
# Splits upstream's uSemantic.pas and uParser.pas and proves the split changes
# nothing.
#   ./tools/split-frontend.sh           generate, build, compare (two minutes)
#   ./tools/split-frontend.sh --suite   also run upstream's tests on the split
#                                       compiler (ten minutes more)
# The units are written to target/split.  The proof is upstream's own: the
# compiler built from the split units compiles the unsplit sources to the
# same bytes as upstream's compiler does.  Needs python3.
set -e
cd "$(dirname "$0")/.."
HERE=$PWD
UPS=$PWD/upstream
UP=$UPS/compiler/target/blaise
SRC=$UPS/compiler/src/main/pascal
TST=$UPS/compiler/src/test/pascal
STD=$UPS/stdlib/src/main/pascal
OUT=$PWD/target/split
rm -rf "$OUT"
mkdir -p "$OUT"
python3 -I tools/split-class.py "$SRC/uSemantic.pas" TSemanticAnalyser TSem tools/split-semantic.rules "$OUT"
python3 -I tools/split-class.py "$SRC/uParser.pas" TParser TPar tools/split-parser.rules "$OUT"
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
# upstream's sources with the split units in place of the two it has
mkdir "$W/src"
for f in "$SRC"/*; do
  case $(basename "$f") in
    uSemantic.pas|uParser.pas) ;;
    *) ln -s "$f" "$W/src/" ;;
  esac
done
cp "$OUT"/*.pas "$W/src/"
cd "$W"
(cd src && "$UP" --source Blaise.pas --unit-path . --unit-path "$STD" --no-incremental --output "$W/blaise.split")
"$UP" --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --no-incremental --output by.up
./blaise.split --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --rtl-src "$SRC" \
  --no-incremental --output by.split
cmp by.up by.split
echo "ok  split: the compiler built from the split units compiles the compiler to the same bytes"
if [ "$1" = --suite ]; then
  # upstream's tests link the semantic units: built from the split ones and
  # run beside the split compiler, they must report what they report unsplit
  mkdir -p tree/compiler
  for d in stdlib runtime tests docs bindings plugins tools; do
    [ -e "$UPS/$d" ] && ln -s "$UPS/$d" "tree/$d"
  done
  ln -s "$UPS/compiler/src" tree/compiler/src
  "$UP" --source "$TST/TestRunner.pas" --unit-path "$TST" --unit-path "$SRC" --unit-path "$STD" \
    --no-incremental --output tr.up 2> /dev/null
  (cd src && "$UP" --source "$TST/TestRunner.pas" --unit-path "$TST" --unit-path . --unit-path "$STD" \
    --no-incremental --output "$W/tr.split" 2> /dev/null)
  run() {
    rm -rf tree/compiler/target
    mkdir tree/compiler/target
    cp "$1" tree/compiler/target/TestRunner
    cp "$2" tree/compiler/target/blaise
    cp "$UPS/compiler/target/blaise.cfg" tree/compiler/target/
    (cd tree/compiler && ./target/TestRunner > "$W/$3" 2>&1 || true)
  }
  run tr.up by.up up.out
  run tr.split blaise.split split.out
  if ! cmp -s up.out split.out; then
    echo "FAIL: upstream's tests report differently on the split compiler"
    diff up.out split.out | head -20
    exit 1
  fi
  grep -q -E '^(OK|FAIL) \(' split.out
  echo "ok  split: upstream's tests report the same on the split compiler: $(grep -E '^(OK|FAIL) \(' split.out)"
fi
