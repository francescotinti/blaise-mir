#!/bin/sh
# Builds blaise-mir, then checks it against the pinned upstream compiler.
#   ./tests/check.sh          the two sample programs and the splice
#   ./tests/check.sh --self   also the upstream compiler itself (about a minute)
set -e
cd "$(dirname "$0")/.."
HERE=$PWD
# always the driver of the sources as they are now: a stale one checks nothing
./build.sh > /dev/null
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
"$UP" --source widths.pas --no-incremental --output widths.up
"$MIR" --source widths.pas --output widths.mir --mir
./widths.up > widths.up.out
./widths.mir > widths.mir.out
cmp widths.up.out widths.mir.out
echo "ok  ir: integer widths, case, loops and var parameters give the same output"
"$UP" --source arcs.pas --no-incremental --output arcs.up
"$MIR" --source arcs.pas --output arcs.mir --mir
./arcs.up > arcs.up.out
./arcs.mir > arcs.mir.out
cmp arcs.up.out arcs.mir.out
"$UP" --source methods.pas --no-incremental --output methods.up
"$MIR" --source methods.pas --output methods.mir --mir
./methods.up > methods.up.out
./methods.mir > methods.mir.out
echo "ok  ir: strings and class references are released at the same moments, also when an exception unwinds"
cmp methods.up.out methods.mir.out
echo "ok  ir: methods, fields and virtual calls give the same output"
"$UP" --source temps.pas --no-incremental --output temps.up
"$MIR" --source temps.pas --output temps.mir --mir
./temps.up > temps.up.out
./temps.mir > temps.mir.out
cmp temps.up.out temps.mir.out
echo "ok  ir: temporary objects die at the same moments"
"$UP" --source strs.pas --no-incremental --output strs.up
"$MIR" --source strs.pas --output strs.mir --mir
./strs.up > strs.up.out
./strs.mir > strs.mir.out
cmp strs.up.out strs.mir.out
echo "ok  ir: string literals, Length, string equality, casts and is give the same output"
"$UP" --source order.pas --no-incremental --output order.up
"$MIR" --source order.pas --output order.mir --mir
./order.up > order.up.out
./order.mir > order.mir.out
cmp order.up.out order.mir.out
echo "ok  ir: receiver, arguments and indexed properties are evaluated in the same order"
"$UP" --source ctor.pas --no-incremental --output ctor.up
"$MIR" --source ctor.pas --output ctor.mir --mir
./ctor.up > ctor.up.out
./ctor.mir > ctor.mir.out
cmp ctor.up.out ctor.mir.out
echo "ok  ir: constructor calls, Free and raise give the same output, also when a constructor raises"
"$UP" --source strops.pas --no-incremental --output strops.up
"$MIR" --source strops.pas --output strops.mir --mir
./strops.up > strops.up.out
./strops.mir > strops.mir.out
cmp strops.up.out strops.mir.out
echo "ok  ir: concatenation and the runtime's string routines give the same output"
"$UP" --source byref.pas --no-incremental --output byref.up
"$MIR" --source byref.pas --output byref.mir --mir
./byref.up > byref.up.out
./byref.mir > byref.mir.out
cmp byref.up.out byref.mir.out
echo "ok  ir: arguments passed by reference give the same output"
"$UP" --source tries.pas --no-incremental --output tries.up
"$MIR" --source tries.pas --output tries.mir --mir
./tries.up > tries.up.out
./tries.mir > tries.mir.out
cmp tries.up.out tries.mir.out
"$UP" --source formats.pas --no-incremental --output formats.up
"$MIR" --source formats.pas --output formats.mir --mir
./formats.up > formats.up.out
./formats.mir > formats.mir.out
cmp formats.up.out formats.mir.out
echo "ok  ir: Format gives the same output"
"$UP" --source records.pas --no-incremental --output records.up
"$MIR" --source records.pas --output records.mir --mir
./records.up > records.up.out
./records.mir > records.mir.out
cmp records.up.out records.mir.out
echo "ok  ir: plain records (locals, parameters, fields, copies) give the same output"
"$UP" --source globals.pas --no-incremental --output globals.up
"$MIR" --source globals.pas --output globals.mir --mir
./globals.up > globals.up.out
./globals.mir > globals.mir.out
cmp globals.up.out globals.mir.out
echo "ok  ir: module-level variables give the same output"
for P in paths frees arrays pointers output dynarrays buffers libtour globals2 externals frees2 addresses nested builtins2 recresults mrecords casts2 procvals ptrmanaged builtins3 localarrays weakrec quietindex threadvars floats builtins4 intfs nestedrec recarrays forinstr tail1 callindex methodptr2 globalrecv f32vals openarr tail2 closures openarr2 openarr3 openarr4 builtins5 classrefs strwrite nestedref builtins6 closureparams openarr5 nestedsib incelem openarr6 recmethods genrecs fixedarr smallsets metacreate closureenv closureenv2 arrayaddr pairresult float32conv openarr7 fixedrecarr intfplaces intfglobal ctorstmt cdeclptr threadobj threadrec mathcalls attrrtti condrecord condrecord2 addrplaces ascastenum closureval closureval2 closureret closurenil closurefld stringpin fieldcalls intfpin refargs2 strfieldchar recvhold bigsets recarr2 elemrefs forinkinds forinsets closurerec blockvars nesteddeep cleanups mainbody threadfini unitsect elemhooks genstatics writefloats ownstrings asmproc holdends holdrecs forinobj charcalls threadplaces strpointers arcpairs constbyte arrconst genfuncs elemorder emptyrecref storeorder ctorargs unwindres unwindorder propstr weakchain; do
  "$UP" --source $P.pas --no-incremental --output $P.up
  "$MIR" --source $P.pas --output $P.mir --mir
  ./$P.up > $P.up.out
  ./$P.mir > $P.mir.out
  cmp $P.up.out $P.mir.out
done
echo "ok  ir: path routines, SizeOf, Free on fields and var parameters, arrays in fields, pointers, Write and static members give the same output"
"$UP" --source places.pas --no-incremental --output places.up
"$MIR" --source places.pas --output places.mir --mir
./places.up > places.up.out
./places.mir > places.mir.out
cmp places.up.out places.mir.out
echo "ok  ir: fields as places and comparisons with a call's object give the same output"
"$UP" --source chars.pas --no-incremental --output chars.up
"$MIR" --source chars.pas --output chars.mir --mir
./chars.up > chars.up.out
./chars.mir > chars.mir.out
cmp chars.up.out chars.mir.out
echo "ok  ir: string subscripts and set membership give the same output"
"$UP" --source manyargs.pas --no-incremental --output manyargs.up
"$MIR" --source manyargs.pas --output manyargs.mir --mir
./manyargs.up > manyargs.up.out
./manyargs.mir > manyargs.mir.out
cmp manyargs.up.out manyargs.mir.out
echo "ok  ir: arguments past the sixth, passed on the stack, give the same output"
echo "ok  ir: try/finally and try/except give the same output, temporaries and exception objects dying at the same moments"
# Debug builds.  Without IR routines the program is upstream's, byte for
# byte.  With them it still runs the same, and a routine the IR wrote has
# line records of its own: pdr, when there is one, steps through it.
STDLIB=$HERE/upstream/stdlib/src/main/pascal
"$UP" --source tries.pas --unit-path "$STDLIB" --no-incremental --debug-opdf --output tries.dbg.up
"$MIR" --source tries.pas --unit-path "$STDLIB" --debug-opdf --output tries.dbg.plain
cmp tries.dbg.up tries.dbg.plain
"$MIR" --source tries.pas --unit-path "$STDLIB" --debug-opdf --mir --output tries.dbg.mir
./tries.dbg.mir > tries.dbg.out
cmp tries.up.out tries.dbg.out
echo "ok  debug: a debug build is upstream's without IR routines and runs the same with them"
PDR=${PDR:-$HOME/IdeaProjects/opdebugger/pdr-cli/target/pdr}
if [ -x "$PDR" ]; then
  "$PDR" -q --batch -ex "break Work" -ex run -ex continue -ex next -ex next -ex finish ./tries.dbg.mir > pdr.out 2>&1 || true
  grep -q "Stepped to line: tries.pas:63" pdr.out
  grep -q "Stepped to line: tries.pas:65" pdr.out
  grep -q "Stepped to line: tries.pas:77" pdr.out
  echo "ok  debug: pdr steps by source line through routines the IR wrote"
else
  echo "skip debug: no pdr at $PDR (set PDR), stepping not checked"
fi
rm -f tries.dbg.up tries.dbg.plain tries.dbg.mir

# Output alone does not show a reference that is never released, least of
# all a string, which has no destructor to print.  So each program is run
# again under gdb, counting entries to the runtime's allocation and release
# routines: the IR build must allocate and free exactly as upstream's does,
# but for the blocks upstream leaks and the IR build frees, which
# heap-differences.txt lists program by program.
if command -v gdb > /dev/null; then
  N=0
  for P in *.mir; do
    P="${P%.mir}"
    [ -x "$P.up" ] || continue
    U="$("$HERE/tests/heapcount.sh" "./$P.up")"
    M="$("$HERE/tests/heapcount.sh" "./$P.mir")"
    if ! "$HERE/tests/heapsame.sh" "$P" "$U" "$M"; then
      echo "FAIL heap: $P allocates and frees differently: upstream $U, IR $M"
      exit 1
    fi
    N=$((N + 1))
  done
  echo "ok  heap: $N programs allocate and free as upstream's builds do ($(grep -c '^[a-z]' "$HERE/tests/heap-differences.txt") of them free what upstream leaks, as declared)"
else
  echo "skip heap: gdb not found, allocations and frees not compared"
fi

if [ "$1" = "--self" ]; then
  SRC=$OLDPWD/upstream/compiler/src/main/pascal
  STD=$OLDPWD/upstream/stdlib/src/main/pascal
  "$UP" --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --no-incremental --output blaise.up
  "$MIR" --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --output blaise.mir
  cmp blaise.up blaise.mir
  echo "ok  self: the upstream compiler built through blaise-mir is identical"
  "$MIR" --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --output blaise.ir --mir-report 2> self.rep
  ./blaise.ir --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --rtl-src "$SRC" --no-incremental --output blaise.byir
  cmp blaise.up blaise.byir
  echo "ok  self: the compiler with IR routines ($(grep 'routine(s) through' self.rep)) rebuilds the compiler identically"
  # The same compiler with and without IR routines, compiling one program,
  # must allocate exactly as many blocks, and free no fewer: the IR routines
  # free what upstream's leak (docs/UPSTREAM.md).  The blocks of the
  # runtime's table of weak references are counted apart (weakallocs.sh):
  # how many it takes depends on where the objects lie, and a build that
  # frees more lays them elsewhere.  Both outputs exist
  # before either runs: the compiler lists the working directory, at three
  # allocations a file, so a file one run leaves behind would show in the
  # other's count.
  if command -v gdb > /dev/null; then
    # A compiler's first run builds its cache of the runtime, which shows
    # in the counts too: each runs once before it is counted.
    ./blaise.up --source formats.pas --unit-path "$STD" --rtl-src "$SRC" --no-incremental --output heap.up > /dev/null
    ./blaise.ir --source formats.pas --unit-path "$STD" --rtl-src "$SRC" --no-incremental --output heap.ir > /dev/null
    U="$("$HERE/tests/heapcount.sh" ./blaise.up --source formats.pas --unit-path "$STD" --rtl-src "$SRC" --no-incremental --output heap.up)"
    M="$("$HERE/tests/heapcount.sh" ./blaise.ir --source formats.pas --unit-path "$STD" --rtl-src "$SRC" --no-incremental --output heap.ir)"
    UW="$("$HERE/tests/weakallocs.sh" ./blaise.up --source formats.pas --unit-path "$STD" --rtl-src "$SRC" --no-incremental --output heap.up)"
    MW="$("$HERE/tests/weakallocs.sh" ./blaise.ir --source formats.pas --unit-path "$STD" --rtl-src "$SRC" --no-incremental --output heap.ir)"
    if [ -z "$U" ] || ! echo "$U $M $UW $MW" | awk '{ exit !($1 - $9 == $5 - $10 && $2 == $6 && $7 >= $3 && $8 >= $4 && $7 <= $5 && $8 <= $6) }'; then
      echo "FAIL heap: the compiler with IR routines allocates and frees differently: without $U (weak table $UW), with $M (weak table $MW)"
      exit 1
    fi
    cmp heap.up heap.ir
    echo "ok  heap: the compiler with IR routines allocates as many blocks in a compilation and frees no fewer (without $U, with $M; of those the table of weak references took $UW and $MW)"
  fi
  if command -v objdump > /dev/null; then
    "$HERE/tests/frames.sh" blaise.up blaise.ir 8192 > frames.out || { cat frames.out; echo "FAIL: a routine's frame is far above upstream's"; exit 1; }
    echo "ok  $(tail -1 frames.out)"
  fi
fi
