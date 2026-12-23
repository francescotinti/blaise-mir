#!/bin/sh
# Usage: weakallocs.sh program [arguments]
# Prints how many blocks the runtime's table of weak references asked the
# allocator for in a run of the program: its tables of buckets (WeakReady)
# and its boxes (WeakBoxFor).  Both depend on the addresses of the objects
# weakly referred to: the table is split in stripes by a hash of the
# address, each stripe with its own buckets and its own list of spare
# boxes.  Two builds that free different blocks (docs/UPSTREAM.md) place
# their objects differently, so these blocks are counted apart from the
# others (check.sh).
set -eu
cmds=$(mktemp)
trap 'rm -f "$cmds"' EXIT
objdump -d --no-show-raw-insn "$1" |
  awk '/^[0-9a-f]+ <.*>:$/ { fn = $2 }
       /call.*<_BlaiseGetMem>/ && (fn == "<WeakReady>:" || fn == "<WeakBoxFor>:") {
         sub(":", "", $1); n++
         print "break *0x" $1; print "ignore " n " 100000000" }' > "$cmds"
if [ ! -s "$cmds" ]; then
  echo 0
  exit 0
fi
{ echo 'tty /dev/null'; echo 'run'; echo 'info breakpoints'; } >> "$cmds"
gdb -q -batch -nx -x "$cmds" --args "$@" 2>/dev/null |
  awk '/breakpoint already hit/ { n += $4 } END { print n + 0 }'
