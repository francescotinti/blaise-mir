import re, sys
# Compare two canonical OPDF listings (upstream's, ours).  Accepted:
#  - a variable upstream leaves untyped and we type (same routine and name);
#  - an untyped second record upstream writes for a name it also types;
#  - held directly by one and through an address by the other;
#  - a type we describe and upstream does not, for such a variable.
UNTYPED = '.4byte 704662986 # TypeID'
def load(p):
    rows = []
    for l in open(p, encoding='latin-1'):
        l = l.rstrip('\n')
        l = re.sub(r' ; \.byte \d+ # LocationExpr \(RBP-relative( indirect)?\)', '', l)
        rows.append(l)
    return rows
def key(l):
    a = l.split(' | ')
    return (a[0], a[1])
up, own = load(sys.argv[1]), load(sys.argv[2])
from collections import Counter
cu, co = Counter(up), Counter(own)
onlyu = list((cu - co).elements()); onlyo = list((co - cu).elements())
ko = {}
for l in onlyo: ko.setdefault(key(l), []).append(l)
allo = {}
for l in own: allo.setdefault(key(l), []).append(l)
left = []
for l in onlyu:
    k = key(l)
    if UNTYPED in l and ('recLocalVar' in k[1] or 'recParameter' in k[1]):
        if ko.get(k):
            ko[k].pop(); continue           # we type what upstream leaves untyped
        if allo.get(k):
            continue                         # upstream's untyped duplicate
        if '_cap_' in k[1]:
            continue                         # a capture upstream leaves raw
    left.append('< ' + l)
for k, v in ko.items():
    for l in v:
        # a type only we describe: that of a variable upstream leaves untyped
        if k[0] == '-' and k[1].startswith(('# recRecord', '# recEnum', '# recClass', '# recArray', '# recSet', '# recInterface', '# recPointer')):
            continue
        left.append('> ' + l)
for l in sorted(left, key=lambda s: s[2:]): print(l[:int(sys.argv[3]) if len(sys.argv) > 3 else 230])
sys.exit(1 if left else 0)
