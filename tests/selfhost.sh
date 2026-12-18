#!/bin/sh
# blaise-mir built by itself.  target/blaise-mir (built by upstream's
# compiler) compiles BlaiseMir.pas with nothing of upstream's backend
# (--mir-own: its own lowering, emitter, assembler, linker and build of the
# runtime); the result compiles BlaiseMir.pas again, and the two must be the
# same file: the compiler is a fixed point of itself.  From there on no
# binary of upstream's is reachable ($BLAISE_MIR_UPSTREAM names nothing):
# the self-built compiler builds the runtime, every test program (the same
# executables target/blaise-mir builds) and upstream's compiler, which
# rebuilds itself identically.
set -u
cd "$(dirname "$0")/.."
ROOT=$(pwd)
# the runtime's objects of an optimised build are kept apart
MIRDIR=mir
[ "${BLAISE_MIR_OPT:-}" = 1 ] && MIRDIR=mir-opt
MIR="$ROOT/target/blaise-mir"
UP="$ROOT/upstream/compiler"
SRC="$UP/src/main/pascal"
STD="$ROOT/upstream/stdlib/src/main/pascal"
OWN="$ROOT/src/main/pascal"
PRG="$ROOT/tests/programs"
REF="$UP/target/blaise"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"
FAIL=0
SELF="--mir-own --source $OWN/BlaiseMir.pas --unit-path $OWN --unit-path $SRC --unit-path $STD --rtl-src $SRC"

if ! "$MIR" $SELF --output stage2 > stage2.log 2>&1; then
  echo "FAIL selfhost: blaise-mir does not compile itself: $(head -1 stage2.log | cut -c1-200)"
  exit 1
fi
export BLAISE_MIR_UPSTREAM="$WORK/no-upstream-here"
if ! ./stage2 $SELF --output stage3 > stage3.log 2>&1; then
  echo "FAIL selfhost: the self-built compiler does not compile itself: $(head -1 stage3.log | cut -c1-200)"
  exit 1
fi
if cmp -s stage2 stage3; then
  echo "ok  selfhost: blaise-mir built by itself builds itself again, the same $(wc -c < stage3) bytes"
else
  echo "FAIL selfhost: the second and third generations differ"
  FAIL=1
fi

# the runtime it compiled for itself against the one target/blaise-mir compiled
# (both sets: for a program that stands on its own and for one the loader finishes)
"$MIR" --mir-own --source "$PRG/shapes.pas" --unit-path "$STD" --output warm.x > /dev/null 2>&1
"$MIR" --mir-own --dynamic --source "$PRG/shapes.pas" --unit-path "$STD" --output warm.d > /dev/null 2>&1
./stage3 --mir-own --dynamic --source "$PRG/shapes.pas" --unit-path "$STD" --unit-path "$PRG" --rtl-src "$SRC" --output warm.self > warm.log 2>&1
RN=0
RBAD=0
RD=0
for B in "$WORK"/rtl/$MIRDIR/*/; do
  # the same sources: the last part of the directory's name
  A=$(ls -td "$ROOT"/target/rtl/$MIRDIR/*-"$(basename "$B" | sed 's/.*-//')"/ 2>/dev/null | head -1)
  [ -n "$A" ] || { echo "FAIL selfhost: target/blaise-mir has no runtime set $(basename "$B")"; RBAD=1; continue; }
  RD=$((RD + 1))
  for o in "$A"*.o; do
    RN=$((RN + 1))
    cmp -s "$o" "$B$(basename "$o")" || { echo "FAIL selfhost: the runtime's $(basename "$o") differs"; RBAD=1; }
  done
done
if [ $RBAD = 0 ] && [ $RD = 2 ] && cmp -s warm.d warm.self; then
  echo "ok  selfhost: the $RN objects of the runtime, in its $RD sets, are the same bytes from either compiler, and so is a program the loader finishes"
else
  echo "FAIL selfhost: the runtime's objects ($RD sets) or the program the loader finishes differ: $(head -1 warm.log | cut -c1-160)"
  FAIL=1
fi

ls "$PRG"/*.pas | xargs -P "$(nproc)" -I{} sh -c '
  p=$(basename {} .pas)
  ./stage3 --source {} --unit-path "$1" --unit-path "$2" --rtl-src "$3" --output $p.self --mir-own > $p.log 2>&1
  BLAISE_MIR_UPSTREAM="$4" "$0" --source {} --unit-path "$1" --unit-path "$2" --output $p.ref --mir-own > $p.reflog 2>&1
  ' "$MIR" "$STD" "$PRG" "$SRC" "$REF"
N=0
PB=0
for f in "$PRG"/*.pas; do
  p=$(basename "$f" .pas)
  N=$((N + 1))
  if [ ! -x "$p.self" ]; then
    echo "FAIL selfhost: $p: $(head -1 "$p.log" | cut -c1-200)"
    PB=1
  elif ! cmp -s "$p.self" "$p.ref"; then
    echo "FAIL selfhost: $p: not the executable target/blaise-mir builds"
    PB=1
  fi
done
if [ $PB = 0 ]; then
  echo "ok  selfhost: $N programs built by the self-built compiler, with no binary of upstream's reachable, are the executables target/blaise-mir builds"
else
  FAIL=1
fi

if ./stage3 --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --rtl-src "$SRC" --output cc.self --mir-own > cc.log 2>&1 &&
   ./cc.self --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --output cc.again > again.log 2>&1 &&
   cmp -s cc.again "$REF"; then
  echo "ok  selfhost: upstream's compiler built by the self-built compiler rebuilds itself identically"
else
  echo "FAIL selfhost: upstream's compiler built by the self-built compiler: $(head -1 cc.log | cut -c1-200)"
  FAIL=1
fi
exit $FAIL
