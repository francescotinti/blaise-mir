#!/bin/sh
# One program built with --debug three ways: by blaise-mir on its own, by
# blaise-mir with upstream's backend for the rest, and by upstream.  What
# each run prints is kept sorted: the report walks a table keyed by address,
# and a program the loader places has other addresses at every run.
# usage: one.sh SOURCE MIR UP STD PRG   (the work directory is the current one)
src=$1; MIR=$2; UP=$3; STD=$4; PRG=$5
p=$(basename "$src" .pas)
"$MIR" --source "$src" --unit-path "$STD" --unit-path "$PRG" --mir-own --debug --mir-check-link --output $p.own > $p.log 2>&1
"$MIR" --source "$src" --unit-path "$STD" --unit-path "$PRG" --mir --debug --output $p.hyb > $p.hlog 2>&1
"$UP" --source "$src" --unit-path "$STD" --unit-path "$PRG" --no-incremental --debug --output $p.up > $p.uplog 2>&1
for b in up own hyb; do
  if [ -x ./$p.$b ]; then
    ./$p.$b < /dev/null 2>&1 | sort > $p.$b.out
    ./$p.$b < /dev/null > /dev/null 2>&1; echo "exit $?" >> $p.$b.out
  else
    echo "not built" > $p.$b.out
  fi
done
