import re, sys
# Canonical listing of the .opdf section of an assembly text: one line per
# record, without what must differ between two code generators (offsets,
# labels, scope numbers), sorted.
txt = open(sys.argv[1], encoding='latin-1').read()
i = txt.find('.section .opdf')
if i < 0:
    sys.exit('no .opdf section')
recs = re.split(r'\n\s*\n', txt[i:])
scope_name = {}
out = []
cur = ''
DROP = ('ScopeID', 'DeclIndex', 'LocationData', 'Address', 'HighPC', 'RecordOffset', 'TotalRecords', 'RecordCount', 'HighOffset', 'CompanionData')
pending = []
for r in recs:
    lines = [l.strip() for l in r.strip().split('\n') if l.strip()]
    if not lines or not lines[0].startswith('# rec'):
        continue
    head = re.sub(r'\s*\((rbp|\[rbp)[^)]*\)', '', lines[0])
    kind = head.split(':')[0]
    body = []
    parent = None
    sid = None
    for l in lines[1:]:
        m = re.search(r'#\s*(.*)$', l)
        c = m.group(1) if m else ''
        if c.startswith('ScopeID') and kind == '# recFunctionScope':
            sid = l.split()[1]
        if c.startswith('ParentScopeID'):
            parent = l.split()[1]
            continue
        if any(c.startswith(d) for d in DROP):
            continue
        body.append(re.sub(r'\s+', ' ', l))
    if kind == '# recFunctionScope':
        cur = head.split(':', 1)[1].strip()
        scope_name[sid] = cur
        pending.append((cur, head, body, parent))
        continue
    if kind in ('# recParameter', '# recLocalVar', '# recLineInfo'):
        out.append(cur + ' | ' + head + ' | ' + ' ; '.join(body))
    else:
        out.append('- | ' + head + ' | ' + ' ; '.join(body))
for cur, head, body, parent in pending:
    out.append(cur + ' | ' + head + ' | parent=' + scope_name.get(parent, '-') + ' | ' + ' ; '.join(body))
for l in sorted(out):
    print(l)
