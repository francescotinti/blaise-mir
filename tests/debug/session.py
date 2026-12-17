import re, sys
# Compare two pdr sessions.  The line of a frame other than the innermost is
# where its call comes back to, which is the next statement's when the call
# is the last thing the statement does: it depends on the code generator.
def norm(p):
    out = []
    for l in open(p, encoding='utf-8', errors='replace'):
        l = l.rstrip('\n')
        m = re.match(r'^(#([1-9]\d*) \S+ at [^:]+):\d+ (.*)$', l)
        if m: l = m.group(1) + ':N ' + m.group(3)
        out.append(l)
    return out
a, b = norm(sys.argv[1]), norm(sys.argv[2])
import difflib
d = [x for x in difflib.unified_diff(a, b, lineterm='', n=0) if x[:1] in '+-' and x[:3] not in ('+++', '---')]
for x in d[:int(sys.argv[3]) if len(sys.argv) > 3 else 10]: print(x[:200])
sys.exit(1 if d else 0)
