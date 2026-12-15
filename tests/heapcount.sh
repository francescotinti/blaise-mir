#!/bin/sh
# Usage: heapcount.sh program [arguments]
# Prints how many times a program entered the runtime's allocation and
# release routines: "small-alloc large-alloc small-free large-free".
# The check suite compares the counts of a program built by upstream and
# built through the IR: output alone does not show a reference that is
# never released.
set -eu
gdb -q -batch -nx \
  -ex 'break SmallGetMem' -ex 'break LargeGetMem' \
  -ex 'break SmallFreeMem' -ex 'break LargeFreeMem' \
  -ex 'ignore 1 100000000' -ex 'ignore 2 100000000' \
  -ex 'ignore 3 100000000' -ex 'ignore 4 100000000' \
  -ex 'tty /dev/null' -ex 'run' -ex 'info breakpoints' --args "$@" 2>/dev/null |
  awk '/^[1-4] +breakpoint/ { n = $1; hits[n] = 0 }
       /breakpoint already hit/ { hits[n] = $4 }
       END { print hits[1], hits[2], hits[3], hits[4] }'
