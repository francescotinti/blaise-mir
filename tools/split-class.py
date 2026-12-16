#!/usr/bin/env python3
"""Splits one of upstream's one-class units into a chain of units, without
changing it.

    split-class.py [--suggest-order] UNIT.pas CLASS PREFIX RULES OUTPUT_DIR

uSemantic.pas is TSemanticAnalyser, one class of some 450 methods in 30,000
lines; uParser.pas is TParser, 127 methods in 8,000.  This writes the same
code as a chain of classes, one a unit: a core that holds the fields, the
routines that are not methods and the methods no rule names, then one layer
for each line of RULES, and last a unit of the original name whose CLASS is
the top of the chain, so that nothing outside changes.  The classes of the
chain are named PREFIX and the layer: TSemCore, TParTokens.
No method body is rewritten.  A method that a lower layer calls in a higher
one is declared in the core as virtual and abstract, and overridden where it
is: the count of those is the measure of how tangled the layers are.

With --suggest-order it writes nothing: it looks for the order of the layers
that leaves the fewest such methods, and prints it.

It is a program and not a patch: it reads whatever unit it is given
and is run again when upstream moves.  It prints what it did.
"""
import re
import sys

HEAD = re.compile(r'^(procedure|function|constructor|destructor)\s+(?:(\w+)\.)?(\w+)')
SECTION = re.compile(r'^(type|const|var|threadvar|resourcestring)\b')
MEMBER = re.compile(r'^    (procedure|function|constructor|destructor)\s+(\w+)')
CLASS = ''          # set from the command line
CORE = 'core'


def fail(msg):
    sys.exit('split-class: ' + msg)


def read_rules(path):
    """The rules, and the order of the chain when an @order line gives one."""
    rules = []
    order = None
    for line in open(path, encoding='utf-8'):
        line = line.split('#')[0].strip()
        if line.startswith('@order'):
            order = line.split()[1:]
        elif line:
            layer, pattern = line.split(None, 1)
            rules.append((layer, re.compile(pattern)))
    return rules, order


def layer_of(name, rules, pinned):
    if name in pinned:
        return CORE
    for layer, pattern in rules:
        if pattern.search(name):
            return layer
    return CORE


def comment_start(lines, at):
    """The first line of the comment block that ends right above line AT, or AT."""
    i = at
    while i > 0:
        above = lines[i - 1].strip()
        if above.startswith('//'):
            i -= 1
            continue
        if above.endswith('}') or above.endswith('*)'):
            j = i - 1
            while j >= 0 and not lines[j].strip().startswith(('{', '(*')):
                if '{' in lines[j] or '(*' in lines[j]:
                    return i        # the comment trails a declaration: not ours
                j -= 1
            if j < 0:
                return i
            i = j
            continue
        break
    return i


def decl_end(lines, at):
    """The last line of the method declaration that starts at line AT."""
    depth = 0
    i = at
    while True:
        code = re.sub(r'\{.*?\}', '', lines[i])
        depth += code.count('(') - code.count(')')
        if depth == 0 and ';' in code:
            return i
        i += 1


def main():
    global CLASS
    suggest = '--suggest-order' in sys.argv
    if suggest:
        sys.argv.remove('--suggest-order')
    if len(sys.argv) != 6:
        fail('usage: split-class.py UNIT.pas CLASS PREFIX RULES OUTPUT_DIR')
    src = open(sys.argv[1], encoding='utf-8').read().split('\n')
    CLASS = sys.argv[2]
    prefix = sys.argv[3]
    rules, chain = read_rules(sys.argv[4])
    out = sys.argv[5]
    layers = []
    for layer, _ in rules:
        if layer not in layers:
            layers.append(layer)
    if chain is not None:
        if sorted(chain) != sorted(layers):
            fail('@order does not name every layer once')
        layers = chain

    unit_at = next(i for i, l in enumerate(src) if l.startswith('unit '))
    intf_at = src.index('interface')
    impl_at = src.index('implementation')
    cls_at = next(i for i, l in enumerate(src) if l.startswith('  ' + CLASS + ' = class'))
    cls_end = next(i for i in range(cls_at, impl_at) if src[i] == '  end;')
    end_at = max(i for i, l in enumerate(src) if l.startswith('end.'))
    unit = re.match(r'unit\s+([\w.]+)', src[unit_at]).group(1)
    m = re.search(r'class\((\w+)\)', src[cls_at])
    parent = '(' + m.group(1) + ')' if m else ''

    # the interface: its uses clause, what comes before the class and after
    uses_at = next(i for i in range(intf_at, cls_at) if src[i].startswith('uses'))
    uses_end = next(i for i in range(uses_at, cls_at) if src[i].rstrip().endswith(';'))
    intf_uses = ' '.join(src[uses_at:uses_end + 1])
    intf_uses = intf_uses[len('uses'):].rstrip(';').strip()
    type_at = next(i for i in range(uses_end, cls_at) if src[i].startswith('type'))
    before_class = src[type_at + 1:comment_start(src, cls_at)]
    after_class = src[cls_end + 1:impl_at]

    # the implementation: its uses clause, then chunks
    i = impl_at + 1
    while src[i].strip() == '':
        i += 1
    impl_uses = ''
    if src[i].startswith('uses'):
        j = next(k for k in range(i, end_at) if src[k].rstrip().endswith(';'))
        impl_uses = ' '.join(src[i:j + 1])[len('uses'):].rstrip(';').strip()
        i = j + 1

    chunks = []         # (kind, class, name, first line, last line + 1)
    start = i
    init_at = end_at
    while i < end_at:
        line = src[i]
        if line.startswith(('initialization', 'finalization')):
            init_at = i
            break
        m = HEAD.match(line)
        if m:
            j = i
            if re.search(r';\s*forward\b', line):
                fail('forward routine at line %d: not handled' % (i + 1))
            if re.search(r';\s*external\b', line):
                # a routine written elsewhere: its declaration is all there is
                chunks.append(('external', '', m.group(3), start, i + 1))
                i = start = i + 1
                continue
            while src[j] != 'end;':
                j += 1
                if j >= end_at:
                    fail('no end of the routine at line %d' % (i + 1))
            chunks.append(('routine', m.group(2) or '', m.group(3), start, j + 1))
            i = start = j + 1
        elif SECTION.match(line):
            j = i + 1
            while j < end_at and not HEAD.match(src[j]) and not SECTION.match(src[j]) \
                    and not src[j].startswith(('initialization', 'finalization')):
                j += 1
            # the comment above the next routine belongs to that routine
            k = comment_start(src, j)
            while k > i + 1 and src[k - 1].strip() == '':
                k -= 1
            chunks.append(('section', '', line.split()[0], start, k))
            i = start = k
        else:
            i += 1

    methods = [c for c in chunks if c[0] == 'routine' and c[1] == CLASS]
    names = [c[2] for c in methods]
    overloaded = {n for n in names if names.count(n) > 1}

    # the class: every line stays in the core but the declarations of the
    # methods that move, which go with the comment right above them
    body = src[cls_at + 1:cls_end]
    decl = {}           # name -> (visibility, text)
    core_body = []
    visibility = 'public'
    pinned = set(overloaded)
    i = 0
    spans = []
    while i < len(body):
        s = body[i].strip()
        if s in ('private', 'protected', 'public', 'published', 'strict private',
                 'strict protected'):
            visibility = s
        m = MEMBER.match(body[i])
        if m:
            e = decl_end(body, i)
            text = '\n'.join(body[i:e + 1])
            if re.search(r'\b(override|overload|virtual|static|abstract)\s*;', text) or \
                    m.group(1) in ('constructor', 'destructor'):
                pinned.add(m.group(2))
            spans.append((m.group(2), comment_start(body, i), i, e, visibility))
            i = e + 1
        else:
            i += 1
    for name, _, _, _, _ in spans:
        if name not in names:
            fail('method %s is declared but has no body' % name)
    where = {n: layer_of(n, rules, pinned) for n in names}
    taken = [False] * len(body)
    for name, c, d, e, vis in spans:
        if where[name] != CORE:
            decl[name] = ('public' if vis == 'public' else 'protected',
                          '\n'.join(body[c:e + 1]))
            for k in range(c, e + 1):
                taken[k] = True
    for k, line in enumerate(body):
        if taken[k]:
            continue
        s = line.strip()
        if s in ('private', 'strict private', 'strict protected'):
            line = line.replace(s, 'protected')
        core_body.append(line)

    # which methods a lower layer names in a higher one
    order = [CORE] + layers
    rank = {l: k for k, l in enumerate(order)}
    text_of = {}
    for kind, cls, name, a, b in methods:
        text_of.setdefault(where[name], []).append('\n'.join(src[a:b]))
    forward = []
    for name in names:
        if where[name] == CORE or name in forward:
            continue
        pattern = re.compile(r'\b' + name + r'\b')
        for layer in order[:rank[where[name]]]:
            if any(pattern.search(t) for t in text_of.get(layer, [])):
                forward.append(name)
                break

    if suggest:
        # the order of the layers that leaves the fewest such methods: start
        # from the order given, move one layer at a time while it helps
        refs = {}       # method -> the layers whose text names it
        for name in names:
            if where[name] == CORE:
                continue
            pattern = re.compile(r'\b' + name + r'\b')
            refs[name] = {l for l in order if l != where[name] and
                          any(pattern.search(t) for t in text_of.get(l, []))}

        def cost(seq):
            r = {l: k for k, l in enumerate([CORE] + seq)}
            return sum(1 for n, ls in refs.items() if any(r[l] < r[where[n]] for l in ls))

        best = list(layers)
        improved = True
        while improved:
            improved = False
            for layer in list(best):
                rest = [l for l in best if l != layer]
                for at in range(len(rest) + 1):
                    trial = rest[:at] + [layer] + rest[at:]
                    if cost(trial) < cost(best):
                        best = trial
                        improved = True
        print('order given:  %d methods called from below: %s' % (cost(layers), ' '.join(layers)))
        print('order found:  %d methods called from below: %s' % (cost(best), ' '.join(best)))
        return

    def signature(a):
        j = a
        while not HEAD.match(src[j]):
            j += 1
        e = decl_end(src, j)
        return '\n'.join(src[comment_start(src, j):e + 1])

    shared = [c for c in chunks if not (c[0] == 'routine' and c[1] == CLASS)]
    sections = [c for c in shared if c[0] == 'section']
    free = [c for c in shared if c[0] == 'routine' and c[1] == '']

    def unit_name(layer):
        return unit + '.' + layer

    def class_name(layer):
        return prefix + layer[0].upper() + layer[1:]

    header = src[:unit_at]
    note = ['{ Generated by blaise-mir tools/split-class.py from upstream %s.pas.' % unit,
            '  Not edited by hand: change the rules and run it again. }', '']
    impl_clause = 'uses\n  ' + unit + (', ' + impl_uses if impl_uses else '') + ';'

    # the core
    w = header + note + ['unit ' + unit_name(CORE) + ';', '', 'interface', '',
                         'uses', '  ' + intf_uses + ';', '', 'type']
    w += before_class
    w += ['  ' + class_name(CORE) + ' = class' + parent]
    w += core_body
    if forward:
        w += ['  protected', '    { Defined in a layer above, and called from one below it. }']
        for name in forward:
            w += [decl[name][1].rstrip() + ' virtual; abstract;']
    w += ['  end;', '']
    for kind, cls, name, a, b in shared:
        if kind in ('section', 'external'):
            w += src[a:b] + ['']
    for kind, cls, name, a, b in free:
        w += [signature(a), '']
    w += ['implementation', '', impl_clause, '']
    for kind, cls, name, a, b in shared:
        if kind == 'routine':
            w += src[a:b]
    for kind, cls, name, a, b in methods:
        if where[name] == CORE:
            w += [re.sub(r'\b' + CLASS + r'\.', class_name(CORE) + '.', l, count=1)
                  if HEAD.match(l) else l for l in src[a:b]]
    w += ['', 'end.', '']
    open(out + '/' + unit_name(CORE) + '.pas', 'w', encoding='utf-8').write('\n'.join(w))
    report = [(unit_name(CORE), len(w), sum(1 for n in names if where[n] == CORE))]

    # the layers
    below = CORE
    for layer in layers:
        mine = [c for c in methods if where[c[2]] == layer]
        w = header + note + ['unit ' + unit_name(layer) + ';', '', 'interface', '', 'uses',
                             '  ' + intf_uses + ', ' +
                             ', '.join(unit_name(l) for l in order[:rank[layer]]) + ';',
                             '', 'type',
                             '  ' + class_name(layer) + ' = class(' + class_name(below) + ')']
        for vis in ('protected', 'public'):
            group = [c for c in mine if decl[c[2]][0] == vis]
            if group:
                w += ['  ' + vis]
                for c in group:
                    text = decl[c[2]][1].rstrip()
                    w += [text + (' override;' if c[2] in forward else '')]
        w += ['  end;', '', 'implementation', '', impl_clause, '']
        for kind, cls, name, a, b in mine:
            w += [re.sub(r'\b' + CLASS + r'\.', class_name(layer) + '.', l, count=1)
                  if HEAD.match(l) else l for l in src[a:b]]
        w += ['', 'end.', '']
        open(out + '/' + unit_name(layer) + '.pas', 'w', encoding='utf-8').write('\n'.join(w))
        report.append((unit_name(layer), len(w), len(mine)))
        below = layer

    # the unit itself: the names the rest of the compiler uses
    w = src[:uses_end] + [src[uses_end].rstrip().rstrip(';') + ',',
                          '  ' + ', '.join(unit_name(l) for l in order) + ';', '', 'type']
    for line in before_class:
        m = re.match(r'^  (\w+) = class', line)
        if m:
            w += ['  %s = %s.%s;' % (m.group(1), unit_name(CORE), m.group(1))]
    w += src[comment_start(src, cls_at):cls_at]
    w += ['  ' + CLASS + ' = class(' + class_name(below) + ')', '  end;']
    w += after_class + ['implementation', ''] + src[init_at:end_at] + ['end.', '']
    open(out + '/' + unit + '.pas', 'w', encoding='utf-8').write('\n'.join(w))
    report.append((unit, len(w), 0))

    print('%s.pas: %d lines, %d methods, %d routines that are not methods' %
          (unit, len(src), len(names), len(free)))
    for unit, count, meths in report:
        print('  %-22s %6d lines %4d methods' % (unit, count, meths))
    print('methods a lower layer calls in a higher one: %d of %d' % (len(forward), len(names)))
    print('methods kept in the core because of how they are declared: %d' %
          len([n for n in pinned if n in names]))


main()
