#!/bin/sh
# The program linked by blaise-mir itself: the module's own object and the
# runtime's units, each compiled here (--mir-unit), put together by
# mir.link.elf.  Nothing of upstream's generates, assembles or links.
#
# The linker is checked against upstream's on the same objects: the same
# bytes, for every test program, for the compiler and for objects written
# by hand.  The runtime's objects are checked against upstream's by what
# they define and need.  The programs run and print what upstream's builds
# print; the compiler linked here rebuilds upstream's compiler identically.
# A program that cannot stand on its own (it binds a C library), or is asked
# not to (--dynamic), is linked here too, for the loader to finish, and is
# again the image upstream's linker writes.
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
SST="$ROOT/upstream/stdlib/src/test/pascal"
PRG="$ROOT/tests/programs"
export BLAISE_MIR_UPSTREAM="$UP/target/blaise"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"
FAIL=0
SAME="the program is the one upstream's linker writes"

ls "$PRG"/*.pas | xargs -P "$(nproc)" -I{} sh -c '
  p=$(basename {} .pas)
  "$0" --source {} --unit-path "$1" --unit-path "$2" --output $p.x --mir-own --mir-check-link > $p.log 2>&1
  "$0" --source {} --unit-path "$1" --unit-path "$2" --output $p.d --mir-own --mir-check-link --dynamic > $p.dlog 2>&1
  "$3" --source {} --unit-path "$1" --unit-path "$2" --no-incremental --output $p.up > /dev/null 2>&1
  ./$p.x > $p.out 2>&1 < /dev/null; echo "exit $?" >> $p.out
  ./$p.d > $p.dout 2>&1 < /dev/null; echo "exit $?" >> $p.dout
  ./$p.up > $p.upout 2>&1 < /dev/null; echo "exit $?" >> $p.upout
  ' "$MIR" "$STD" "$PRG" "$BLAISE_MIR_UPSTREAM"
N=0
for f in "$PRG"/*.pas; do
  p=$(basename "$f" .pas)
  N=$((N + 1))
  if ! grep -q "$SAME" "$p.log"; then
    echo "FAIL link: $p: $(grep 'linker:\|link:\|blaise-mir:' "$p.log" | head -1 | cut -c1-200)"
    FAIL=1
  elif ! cmp -s "$p.out" "$p.upout"; then
    echo "FAIL link: $p: the program linked here does not print what upstream's does"
    FAIL=1
  elif ! grep -q "$SAME" "$p.dlog"; then
    echo "FAIL link: $p, for the loader: $(grep 'linker:\|link:\|blaise-mir:' "$p.dlog" | head -1 | cut -c1-200)"
    FAIL=1
  elif ! cmp -s "$p.dout" "$p.upout"; then
    echo "FAIL link: $p: the program linked here for the loader does not print what upstream's does"
    FAIL=1
  fi
done
[ $FAIL = 0 ] && echo "ok  link: $N programs linked here with the runtime compiled here, standing on their own and again for the loader to finish: the linker writes what upstream's writes from the same objects, and they run as upstream's builds do"

# programs that bind the C library: one by a bare name, which only the
# loader can resolve, one by naming libraries
cat > cbare.pas <<'EOF'
program cbare;
function labs(x: Int): Int; external name 'labs';
threadvar tv: Int;
begin
  tv := 5;
  WriteLn('bare ', labs(-7), ' ', tv);
end.
EOF
cat > clibs.pas <<'EOF'
program clibs;
function abs(x: Int32): Int32; external 'c' name 'abs';
function cos(x: Float64): Float64; external 'm' name 'cos';
var s: string;
begin
  s := 'libs';
  WriteLn(s, ' ', abs(-7), ' ', cos(0.0):0:2);
end.
EOF
CB=0
for p in cbare clibs; do
  "$MIR" --source $p.pas --output $p.x --mir-own --mir-check-link > $p.log 2>&1
  "$BLAISE_MIR_UPSTREAM" --source $p.pas --no-incremental --output $p.up > $p.uplog 2>&1
  ./$p.x > $p.out 2>&1; echo "exit $?" >> $p.out
  ./$p.up > $p.upout 2>&1; echo "exit $?" >> $p.upout
  grep '^note:' $p.log > $p.note
  grep '^note:' $p.uplog > $p.upnote
  if ! grep -q "$SAME" $p.log; then
    echo "FAIL link: $p: $(grep 'linker:\|link:\|blaise-mir:' $p.log | head -1 | cut -c1-200)"
    CB=1
  elif ! cmp -s $p.out $p.upout || ! grep -q "^exit 0" $p.out; then
    echo "FAIL link: $p does not run as upstream's build does: $(head -1 $p.out | cut -c1-120)"
    CB=1
  elif ! cmp -s $p.note $p.upnote || [ ! -s $p.note ]; then
    echo "FAIL link: $p: the note is not upstream's: $(head -1 $p.note)"
    CB=1
  elif [ "$(readelf -d $p.x | grep NEEDED)" != "$(readelf -d $p.up | grep NEEDED)" ]; then
    echo "FAIL link: $p does not ask the loader for the libraries upstream's build asks for"
    CB=1
  fi
done
"$MIR" --source clibs.pas --output clibs.s --mir-own --static > static.log 2>&1
if [ -e clibs.s ] || ! grep -q "^blaise-mir: --static: the program binds external C libraries" static.log; then
  echo "FAIL link: --static on a program that binds a library: $(head -1 static.log | cut -c1-160)"
  CB=1
fi
if [ $CB = 0 ]; then
  echo "ok  link: programs that bind the C library, by a bare name and by naming libraries, are linked here for the loader as upstream links them, with upstream's note; --static on one is refused"
else
  FAIL=1
fi

# the runtime's objects against upstream's: the same global definitions,
# bound the same way, and no need upstream's object does not have
# (both sets: the one of a program that stands on its own and the one of a
# program the loader finishes; the newest object of each unit)
OWN=$(ls -t "$ROOT"/target/rtl/$MIRDIR/*/*.o 2>/dev/null | awk -F/ '!seen[$NF]++')
RN=0
RBAD=0
if [ -z "$OWN" ]; then
  echo "FAIL link: the runtime's objects were not found under $ROOT/target/rtl/$MIRDIR"
  FAIL=1
else
  for o in $OWN; do
    u=$(basename "$o")
    THEIRS=$(ls -t "$UP"/target/rtl/linux-x86_64-*/"$u" 2>/dev/null | head -1)
    if [ -z "$THEIRS" ]; then
      echo "FAIL link: upstream has no object for the runtime's $u"
      FAIL=1
      continue
    fi
    THEIRS=$(dirname "$THEIRS")/
    RN=$((RN + 1))
    readelf -sW "$o" | awk '$7 != "UND" && ($5 == "GLOBAL" || $5 == "WEAK") { print $5, $8 }' | sort > mine.def
    readelf -sW "$THEIRS$u" | awk '$7 != "UND" && ($5 == "GLOBAL" || $5 == "WEAK") { print $5, $8 }' | sort > up.def
    readelf -sW "$o" | awk '$7 == "UND" && $8 != "" && $4 != "SECTION" { print $8 }' | grep -v '^\.' | sort > mine.und
    readelf -sW "$THEIRS$u" | awk '$7 == "UND" && $8 != "" { print $8 }' | sort > up.und
    if ! cmp -s mine.def up.def; then
      echo "FAIL link: the runtime's $u does not define what upstream's does: $(diff mine.def up.def | grep '^[<>]' | head -3 | tr '\n' ' ')"
      RBAD=1
    elif [ -n "$(comm -23 mine.und up.und)" ]; then
      echo "FAIL link: the runtime's $u needs what upstream's does not: $(comm -23 mine.und up.und | head -3 | tr '\n' ' ')"
      RBAD=1
    fi
  done
  if [ $RBAD = 0 ] && [ $RN -gt 0 ]; then
    echo "ok  link: $RN objects of the runtime compiled here define what upstream's define, bound the same way, and need nothing more"
  else
    FAIL=1
  fi
fi

"$MIR" --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --output cc.own --mir-own --mir-check-link > cc.log 2>&1
if grep -q "$SAME" cc.log; then
  echo "ok  link: the compiler: $(grep "$SAME" cc.log | sed 's/.*writes, //')"
  ./cc.own --source "$SRC/Blaise.pas" --unit-path "$SRC" --unit-path "$STD" --output cc.again > again.log 2>&1
  if cmp -s cc.again "$BLAISE_MIR_UPSTREAM"; then
    echo "ok  link: the compiler built and linked here, on the runtime compiled here, rebuilds upstream's compiler identically"
  else
    echo "FAIL link: the compiler linked here does not rebuild upstream's compiler"
    FAIL=1
  fi
else
  echo "FAIL link: the compiler: $(grep 'linker:\|link:\|blaise-mir:' cc.log | head -1 | cut -c1-200)"
  FAIL=1
fi

# binds dl and pthread: a program the loader finishes
"$MIR" --source "$SST/testrunner.pas" --unit-path "$SST" --unit-path "$STD" --unit-path "$SRC" --output sr --mir-own --mir-check-link > sr.log 2>&1
if grep -q "$SAME" sr.log && [ -x sr ] && ./sr > sr.out 2>&1 && tail -1 sr.out | grep -q "^OK ("; then
  echo "ok  link: the standard library's tests, which bind dl and pthread: $(grep "$SAME" sr.log | sed 's/.*writes, //'), and they pass: $(tail -1 sr.out)"
else
  echo "FAIL link: the standard library's tests: $(grep 'linker:\|link:\|blaise-mir:' sr.log | head -1 | cut -c1-200) $(tail -1 sr.out 2>/dev/null | cut -c1-80)"
  FAIL=1
fi

# objects written by hand: thread storage, data without bytes, a weak and
# a strong definition of one name in either order, a section whose bounds
# the linker gives
cat > h1.s <<'EOF'
.text
.globl _start
_start:
	movq counter(%rip), %rax
	leaq msg(%rip), %rsi
	movq %fs:0, %rcx
	movl tv@tpoff(%rcx), %edx
	callq helper
	movl $60, %eax
	xorl %edi, %edi
	syscall
.data
counter:
	.quad 7
ptr:
	.quad msg
	.long msg
.section .rodata
msg:
	.ascii "hi"
.section .tdata,"awT",@progbits
tv:
	.long 5
.section .tbss,"awT",@nobits
tz:
	.skip 16
.section .bss,"aw",@nobits
buf:
	.skip 100
EOF
cat > h2.s <<'EOF'
.text
.globl helper
.weak helper
helper:
	movq __start_blaise_unwind(%rip), %rax
	movq _end(%rip), %rdx
	leaq __bss_start(%rip), %rcx
	ret
.globl other
other:
	ret
.section blaise_unwind,"aw",@progbits
	.quad helper
	.quad other
EOF
cat > h3.s <<'EOF'
.text
.globl helper
helper:
	nop
	ret
EOF
printf '.text\n.globl _start\n_start:\n\tcallq nowhere\n\tret\n' > h4.s
printf 'not an object' > junk.o
HB=0
for h in h1 h2 h3 h4; do
  "$MIR" --mir-assemble $h.s $h.o > $h.log 2>&1 || { echo "FAIL link: $h.s: $(head -1 $h.log)"; HB=1; }
done
for set in "h1.o h2.o" "h1.o h2.o h3.o" "h1.o h3.o h2.o"; do
  if ! "$MIR" --mir-link hand.x $set > hand.log 2>&1 || ! grep -q "$SAME" hand.log; then
    echo "FAIL link: $set: $(head -1 hand.log | cut -c1-200)"
    HB=1
  fi
done
refused() {
  if "$MIR" --mir-link bad.x $2 > bad.log 2>&1; then
    echo "FAIL link: linked: $2"
    HB=1
  elif ! grep -q "$1" bad.log; then
    echo "FAIL link: $2: $(head -1 bad.log | cut -c1-200)"
    HB=1
  fi
}
refused "no object defines nowhere" "h4.o"
refused "entry symbol not found: _start" "h2.o"
refused "not an ELF file" "junk.o"
if [ $HB = 0 ]; then
  echo "ok  link: objects written by hand link as upstream links them; an undefined symbol, a missing entry and a file that is no object are refused"
else
  FAIL=1
fi
exit $FAIL
