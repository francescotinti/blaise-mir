#!/bin/sh
# One program, built for a debugger by blaise-mir on its own and by upstream:
# the debug records of each, and a session of pdr on each.
# usage: one.sh SOURCE MIR UP STD PRG PDR HERE   (the work directory is the current one)
src=$1; MIR=$2; UP=$3; STD=$4; PRG=$5; PDR=$6; HERE=$7
p=$(basename "$src" .pas)
"$MIR" --source "$src" --unit-path "$STD" --unit-path "$PRG" --mir-own --debug-opdf --mir-check-link --output $p.own > $p.log 2>&1
"$UP" --source "$src" --unit-path "$STD" --unit-path "$PRG" --no-incremental --debug-opdf --output $p.up > $p.uplog 2>&1
"$MIR" --source "$src" --unit-path "$STD" --unit-path "$PRG" --mir-own --debug-opdf --emit-asm > $p.own.s 2>/dev/null
"$UP" --source "$src" --unit-path "$STD" --unit-path "$PRG" --no-incremental --debug-opdf --emit-asm > $p.up.s 2>/dev/null
python3 -I "$HERE/canon.py" $p.own.s > $p.own.rec 2>&1
python3 -I "$HERE/canon.py" $p.up.s > $p.up.rec 2>&1
# the routines in the order the module has them: a debugger asked for the
# line of an address between two statements answers with the nearest below
for b in up own; do
  awk '/^[A-Za-z_][A-Za-z0-9_.$]*:$/{cur=$0} /^\.Ldbg_end_[0-9]*:/{print cur}' $p.$b.s > $p.$b.ord
done
rm -f $p.own.s $p.up.s
[ -n "$PDR" ] || exit 0
# a breakpoint on the first line of each of the first routines of the
# program's own file; at each stop the stack, the variables, a line further
grep "recLineInfo" $p.up.rec | grep "/$p.pas\"" | grep -v "^main " |
  sed -E 's/^([^ ]+) \| # recLineInfo: line ([0-9]+) .*/\1 \2/' |
  awk '!s[$1]++ {print $2}' | sort -n | head -8 > $p.bps
: > $p.cmd
while read l; do echo "break $p.pas:$l" >> $p.cmd; done < $p.bps
echo run >> $p.cmd; echo continue >> $p.cmd
i=0
while [ $i -lt 12 ]; do
  printf 'callstack\nlocals\nnext\nlocals\nnext\ncontinue\n' >> $p.cmd
  i=$((i+1))
done
for b in up own; do
  if [ ! -x $p.$b ]; then echo "no binary" > $p.$b.pdr; continue; fi
  timeout 120 "$PDR" -q --batch -ex "source $p.cmd" ./$p.$b < /dev/null 2>&1 |
    sed -E "s/$p\.$b/PROG/g; s/0x[0-9A-Fa-f]+/ADDR/g; s/[$][0-9A-Fa-f]{6,16}/ADDR/g; s/Loaded .*/Loaded/" > $p.$b.pdr
done
