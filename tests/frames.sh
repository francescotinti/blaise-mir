#!/bin/sh
# Compares the frame of every routine in two builds of one program.
#   ./tests/frames.sh UPSTREAM_BINARY IR_BINARY [LIMIT]
# Prints the totals and the routines whose frame in the second is above
# LIMIT bytes (4096 by default) and more than three times the first's; exits
# 1 when there is one.  A frame that large in a recursive routine lowers the
# depth of recursion the stack bears, where upstream's does not.
set -e
LIMIT=${3:-4096}
sizes() {
  objdump -d --no-show-raw-insn "$1" | awk '
    /^[0-9a-f]+ <.*>:$/ { name = $2; n = 0; next }
    { n++ }
    n <= 4 && /sub .*,%rsp/ { v = $3; sub(/^\$/, "", v); sub(/,.*/, "", v); print name, strtonum(v) }' | sort -u -k1,1
}
A=$(mktemp)
B=$(mktemp)
trap 'rm -f "$A" "$B"' EXIT
sizes "$1" > "$A"
sizes "$2" > "$B"
join "$A" "$B" | awk -v limit="$LIMIT" '
  { up += $2; ir += $3 }
  $3 > limit && $3 > 3 * $2 { bad++; print "  " $3 " bytes against " $2 ": " $1 }
  END { print "frames: " ir " bytes in all against " up "; " bad + 0 " above " limit " bytes and three times upstream"; exit bad > 0 }'
