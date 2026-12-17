#!/bin/sh
# Usage: heapsame.sh PROGRAM "UPSTREAM-COUNTS" "OUR-COUNTS"
# True when a program built here allocates and frees as upstream's build
# does (the counts are heapcount.sh's), but for the blocks heap-differences.txt
# says blaise-mir frees and upstream leaks.
set -eu
f="$(dirname "$0")/heap-differences.txt"
extra=$(awk -v p="$1" '$1 == p { print $2; exit }' "$f")
want=$(echo "$2" | awk -v e="${extra:-0}" '{ print $1, $2, $3 + e, $4 }')
[ "$want" = "$3" ]
