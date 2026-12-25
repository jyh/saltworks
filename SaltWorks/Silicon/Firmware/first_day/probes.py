"""probes.py WORKDIR [--write]: three probe programs of Sim/conformance as the PROBES table of first_day.py.

Nothing in the table is typed. The images come from build.sh (it needs riscv64-elf-gcc). The values come from
the tables of docs/silicon-step0-core32-conformance-1004.md: the column "RV32I expects" is a right CPU, "gl"
(the signed-off netlist) is this chip, and "rtl" must agree with it. The number of stores is the number of
`sw` in the source. Without --write it only compares. Exit 0: first_day.py holds this table. 1: it does not.
"""

import os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
TREE = os.path.normpath(os.path.join(HERE, '../../../..'))
WORK = os.path.abspath(sys.argv[1])
SIM = os.path.join(TREE, 'SaltWorks/Silicon/Sim/conformance')
PAGE = os.path.join(TREE, 'docs/silicon-step0-core32-conformance-1004.md')
FROM, TO = '# --- PROBES, made by probes.py\n', '# --- end of PROBES\n'


def rows(page, name):
    """[(label, on this chip, on a right CPU)] of the table under the heading `### name  (`"""
    part = page.split('\n### %s  (' % name)
    assert len(part) == 2, '%d headings for %s' % (len(part) - 1, name)
    lines = part[1].split('\n\n')[0].splitlines()[1:]
    head = [c.strip() for c in lines[0].split('|')]
    at = {c: head.index(c) for c in ('RV32I expects', 'rtl', 'gl')}
    out = []
    for l in lines[2:]:
        c = [x.strip() for x in l.split('|')]
        if c[1] == 'run':
            assert c[at['gl']] == 'halted=1 phase_mismatch=0', l
            break
        v = {k: re.match(r'`([0-9a-f]{8})`', c[n]).group(1) for k, n in at.items()}
        assert v['rtl'] == v['gl'], l
        assert (v['gl'] == v['RV32I expects']) == ('✅' in c[at['gl']]), l
        out.append(
            (
                re.sub(r' \(ctl\)', '', c[1]).replace('×', 'x').replace('≠', '!='),
                int(v['gl'], 16),
                int(v['RV32I expects'], 16),
            )
        )
    else:
        raise AssertionError('no line `run` under ' + name)
    return out


def image(name):
    subprocess.run(
        ['sh', os.path.join(SIM, 'build.sh'), os.path.join(SIM, 'progs', name + '.S'), WORK],
        check=True,
        capture_output=True,
    )
    b, at = {}, 0
    for t in open(os.path.join(WORK, name + '.hex')).read().split():
        if t[0] == '@':
            at = int(t[1:], 16)
        else:
            b[at] = int(t, 16)
            at += 1
    size = max(b) + 1
    assert size <= 256, '%s is %d bytes: the pins tell a host the low address byte only' % (name, size)
    b = [b.get(n, 0) for n in range((size + 3) & ~3)]
    words = [int.from_bytes(bytes(b[n : n + 4]), 'little') for n in range(0, len(b), 4)]
    nm = {
        l.split()[2]: int(l.split()[0], 16)
        for l in subprocess.run(
            ['riscv64-elf-nm', os.path.join(WORK, name + '.elf')], check=True, capture_output=True, text=True
        ).stdout.splitlines()
    }
    return words, nm['tohost'], nm['out']


def main():
    page = open(PAGE, encoding='utf-8').read()
    os.makedirs(WORK, exist_ok=True)
    s = FROM + '# (its name in the report, the program, the image, tohost, the first result, the number of stores,\n'
    s += '#  [(what it is, on this chip, on a right CPU)])\nPROBES = [\n'
    for tag, name in (('SRA', 'sra_probe'), ('LW', 'lw_probe'), ('LW2', 'workaround_probe2')):
        words, tohost, out = image(name)
        r = rows(page, name)
        code = '\n'.join(
            l.split('//')[0] for l in open(os.path.join(SIM, 'progs', name + '.S'), encoding='utf-8')
        )
        stores = len(re.findall(r'\bsw\b', code))
        s += '    ("%s", "%s",\n' % (tag, name)
        for n in range(0, len(words), 8):
            s += '     "%s"\n' % ''.join('%08x' % w for w in words[n : n + 8])
        s = s[:-1] + ',\n     0x%x, 0x%x, %d, [\n' % (tohost, out, stores)
        s += ''.join('         ("%s", 0x%08x, 0x%08x),\n' % x for x in r) + '     ]),\n'
    s += ']\n' + TO
    path = os.path.join(HERE, 'first_day.py')
    t = open(path, encoding='utf-8').read()
    assert t.count(FROM) == t.count(TO) == 1, 'the two marks do not stand once each in first_day.py'
    a, b = t.index(FROM), t.index(TO) + len(TO)
    same = t[a:b] == s
    if '--write' in sys.argv and not same:
        with open(path + '.new', 'w', encoding='utf-8') as f:
            f.write(t[:a] + s + t[b:])
        os.replace(path + '.new', path)
        print('PROBES written: %d bytes' % len(s))
        return 0
    print('PROBES in first_day.py: %s' % ('the same' if same else 'NOT the same'))
    return 0 if same else 1


sys.exit(main())
