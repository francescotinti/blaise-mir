#!/bin/sh
# Which of the routines the IR wrote does a run really execute?
#   ./tests/ircoverage.sh SYMBOLS PROGRAM [ARGS...]
# SYMBOLS holds the 'sym   <label>' lines blaise-mir prints with --mir-symbols
# when it builds PROGRAM.  Prints '<executed> of <routines>' and writes the
# labels never reached to SYMBOLS.unreached.  Needs gdb with Python.
set -e
SYMS=$1
shift
PY=$(mktemp --suffix=.py)
trap 'rm -f "$PY"' EXIT
cat > "$PY" <<'EOF'
import gdb, os
SYMFILE = os.environ['IRCOV_SYMS']
syms = [l.split()[1] for l in open(SYMFILE) if l.startswith('sym   ')]
hit = set()
class Once(gdb.Breakpoint):
    def stop(self):
        hit.add(self.location)
        self.enabled = False
        return False
made = 0
for s in syms:
    try:
        Once(s, internal=True)
        made += 1
    except gdb.error:
        pass
gdb.execute('tty /dev/null')
gdb.execute('run')
open(SYMFILE + '.unreached', 'w').write(''.join(s + '\n' for s in syms if s not in hit))
print('IRCOVERAGE %d of %d' % (len(hit), len(syms)))
EOF
IRCOV_SYMS="$SYMS" gdb -q -batch -x "$PY" --args "$@" 2>/dev/null | grep '^IRCOVERAGE' | sed 's/^IRCOVERAGE //'
