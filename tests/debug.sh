#!/bin/sh
# A program blaise-mir builds on its own (--mir-own) with --debug-opdf can be
# debugged as upstream's build of it can.  For every test program:
#
#  - the image is the one upstream's linker writes from the same objects,
#    the .opdf section included;
#  - the routines come in upstream's order in the module;
#  - the debug records (routines, lines with their columns, parameters,
#    variables, types, globals) are upstream's, positions aside;
#  - pdr, given the same commands on the two builds (a breakpoint on the
#    first line of each routine, the call stack, the variables, two lines
#    further), prints the same.
#
# What is left out is listed below, each with its reason: where upstream
# describes a variable by a raw address or not at all and blaise-mir by its
# value, the sessions cannot print the same.
#
# pdr is https://github.com/graemeg/opdebugger, built unmodified; the
# sessions are skipped when $PDR does not name it.
set -u
cd "$(dirname "$0")/.."
ROOT=$(pwd)
MIR="$ROOT/target/blaise-mir"
UP="$ROOT/upstream/compiler"
STD="$ROOT/upstream/stdlib/src/main/pascal"
PRG="$ROOT/tests/programs"
HERE="$ROOT/tests/debug"
export BLAISE_MIR_UPSTREAM="$UP/target/blaise"
PDR=${PDR:-}
if [ -n "$PDR" ] && [ ! -x "$PDR" ]; then
  echo "debug: no pdr at $PDR"; exit 1
fi
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"
FAIL=0

# Sessions that are not compared.
#   value   upstream shows a raw address, or reads the frame as the value:
#           a Result returned through a hidden address, Self in a record's
#           method, a variable of a routine two levels out, a record or an
#           interface of the parent in a nested routine, the parent's
#           Result in a nested routine (nestkinds, which also differs by
#           a 'return' line); blaise-mir
#           describes each by its type and place.  A small record's Result
#           is not cleared by upstream before its first assignment; an
#           interface's Result has no type in upstream's description, nor
#           has the Result of a record type without fields (emptyrecref).
#           Self in a [Weak Self] closure (weakself): on the closure's first
#           line upstream's build has not yet read it out of the weak box,
#           and shows it only a line later.
#   twice   upstream describes a var parameter a nested routine reaches a
#           second time, untyped
#   block   a variable declared in a block and shared with a closure:
#           upstream shows the frame's unused copy, blaise-mir the shared one
#   asm     a routine written in assembly: upstream places its arguments in
#           a frame it does not have
#   return  the line a routine returns to, when the call is the last thing
#           its statement does, is the next statement's in one build and
#           not in the other: stepping out stops one line apart
#   runs    the program does not run the same twice (threads, a process id),
#           or unwinds through frames the two builds lay differently
SKIP=" value:weakchain value:emptyrecref value:bigsets value:condrecord2 value:fixedarr value:forinkinds value:genfuncs value:genrecs value:holdrecs value:intfplaces value:mrecords value:nestedrec value:recarr2 value:recmethods value:recresults value:recvhold value:threadrec value:closurerec value:nested value:pairresult value:recvrec value:arrcall value:intfargs value:recjump value:constrec value:nestrec value:recregs value:intfcallargs value:intfchain value:intfcast value:intfrec value:intfvals value:nestcap value:recclos value:indrec value:intfcmp value:callidx value:fltmix value:indintf value:intfrecv value:nestkinds value:weakself value:unwindres value:unwindorder twice:nestedref twice:nestedsib block:blockvars asm:asmproc return:cdeclptr return:nesteddeep runs:threadvars runs:builtins4 runs:ctorstmt runs:ctorargs "

ls "$PRG"/*.pas | xargs -P "$(nproc)" -I{} sh "$HERE/one.sh" {} "$MIR" "$BLAISE_MIR_UPSTREAM" "$STD" "$PRG" "$PDR" "$HERE"

N=0; S=0; SK=0
for f in "$PRG"/*.pas; do
  p=$(basename "$f" .pas)
  N=$((N + 1))
  if ! grep -q "the program is the one upstream's linker writes" "$p.log"; then
    echo "FAIL debug: $p: $(grep 'linker:\|link:\|blaise-mir:' "$p.log" | head -1 | cut -c1-200)"
    FAIL=1; continue
  fi
  if ! cmp -s "$p.up.ord" "$p.own.ord"; then
    echo "FAIL debug: $p: the routines are not in upstream's order"
    diff "$p.up.ord" "$p.own.ord" | head -6
    FAIL=1; continue
  fi
  # the variables of a routine written in assembly are left out on purpose
  if [ "$p" != asmproc ] && ! python3 -I "$HERE/records.py" "$p.up.rec" "$p.own.rec" > "$p.rdiff"; then
    echo "FAIL debug: $p: the debug records are not upstream's"
    head -6 "$p.rdiff"
    FAIL=1; continue
  fi
  [ -n "$PDR" ] || continue
  case "$SKIP" in
    *":$p "*) SK=$((SK + 1)); continue ;;
  esac
  if grep -q "^#0 " "$p.up.pdr" && ! grep -q "^#0 " "$p.own.pdr"; then
    echo "FAIL debug: $p: the session stopped nowhere"
    FAIL=1; continue
  fi
  if ! python3 -I "$HERE/session.py" "$p.up.pdr" "$p.own.pdr" > "$p.sdiff"; then
    echo "FAIL debug: $p: pdr does not print what it prints for upstream's build"
    cat "$p.sdiff"
    FAIL=1; continue
  fi
  S=$((S + 1))
done
if [ $FAIL = 0 ]; then
  echo "ok  debug: $N programs built here for a debugger: the image upstream's linker writes, the routines in upstream's order, upstream's debug records"
  if [ -n "$PDR" ]; then
    echo "ok  debug: $S sessions of pdr print what they print for upstream's builds ($SK left out, each for a reason the script gives)"
  else
    echo "    debug: the sessions were skipped: set PDR to opdebugger's pdr"
  fi
fi
exit $FAIL
