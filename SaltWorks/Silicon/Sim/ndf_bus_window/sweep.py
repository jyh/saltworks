"""usage: sweep.py <workdir> <rtl|gates>. Runs the memory host (host.v) on random programs (program.py) and compares what the pins showed
with the model's trace. Each row below is one kind of host over several programs, with the outcome that is wanted.

A run is right only if every fetch, load and store, with its address and its word, is the model's, in order, and no pin did anything odd.
Else it is `wrong` if the host served a word that is not the one at the address which the pins showed in the end, `stops` if everything up
to some point is the model's and then nothing more is finished, and `strays` if the host served right words and the processor did not do
what the model does. Exit code 0: every row came out as wanted. 3: one did not. Any other: the bench broke.
Environment: J, how many simulations run side by side (default 6)."""
import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

import program

K64, M16 = 1 << 16, 1 << 24
MANY, FEW = 20, 5                                        # programs for a main row, and for a variation
WINDOW = '+pulse=1'                                      # sof for one cycle in phase 2 of each fetch or load loop


def plan(subject):
    """(heading, image size, second image, [(design, name of the row, programs, host options, wanted)])"""
    for size in (256, 512, 4096, K64, M16):
        yield 'sof stays low', size, None, [
            ('ship', 'plain host', MANY, '', 'right' if size == 256 else 'wrong'),
            ('ship', 'host with its own copy of the processor', MANY, '+guess=3', 'right')]
    for size in (256, 4096, K64, M16):
        yield 'one cycle of sof in phase 2 of each fetch and load loop', size, None, [
            ('ship', 'answers in the same cycle', MANY, WINDOW, 'right'),
            ('ship', 'clocked host', MANY, WINDOW + ' +clocked=1', 'right'),
            ('ship', 'only after a wrong guess', FEW, '+guess=2 +pulse=2', 'right'),
            ('ship', 'sof held 0 to 9 cycles more', FEW, WINDOW + ' +hold=9', 'right'),
            ('ship', 'the same, clocked host', FEW, WINDOW + ' +hold=9 +clocked=1', 'right'),
            ('ship', 'and sof at random, 1 cycle in 16', FEW, WINDOW + ' +soak=16', 'right'),
            ('ship', 'the same, held, clocked host', FEW, WINDOW + ' +hold=9 +soak=16 +clocked=1', 'right')]
    yield 'its limit: addresses that differ above bit 23', K64, M16, [
        ('ship', 'one cycle of sof in phase 2', FEW, WINDOW, 'wrong'),
        ('ship', 'host with its own copy of the processor', FEW, '+guess=3', 'right')]
    yield 'sof blindly, one cycle in every T; the host has its own copy of the processor', K64, None, [
        ('ship', f'T = {t}', FEW, f'+guess=3 +every={t}', 'right' if t >= 8 else 'stops') for t in (3, 4, 7, 8, 9, 13, 14, 28)]
    if subject == 'rtl':
        yield 'control: the same chip without its repair of 2026-09-06 (fetch_owed)', K64, None, [
            ('ctl', 'sof stays low, own copy of the processor', MANY, '+guess=3', 'right'),
            ('ctl', 'one cycle of sof in phase 2', MANY, WINDOW, 'not right')]


def broke(why):
    print('BROKE:', why)
    sys.exit(2)


def simulate(design, folder, trace, seed, options):
    r = subprocess.run(['vvp', '-N', f'{work}/{subject}/{design}.vvp', f'+dir={folder}', f'+n={len(trace)}', f'+seed={seed}']
                       + options.split(), capture_output=True, text=True)
    end = re.search(r'^END done (\d+) cycles (\d+) stores (\d+) sof (\d+) longest (\d+) wrong (\d+) errors (\d+)$', r.stdout, re.M)
    if r.returncode or not end:
        raise RuntimeError(f'vvp gave {r.returncode} and no last line: {(r.stdout + r.stderr)[-300:]}')
    done, cycles, stores, sof, longest, wrong, errors = map(int, end.groups())
    seen = [line for line in r.stdout.split('\n') if re.match(r'[FLS?] ', line)]
    first = re.search(r'^FIRST WRONG transaction (\d+)$', r.stdout, re.M)
    outcome = ('right' if seen == trace and not errors else 'wrong' if first else
               'stops' if seen == trace[:len(seen)] and not errors else 'strays')
    return dict(outcome=outcome, cycles=cycles, stores=stores, sof=sof, longest=longest, first=first and int(first[1]), next=trace[min(done, len(trace) - 1)][0])


def describe(runs, traces, edge):
    """What the row's runs have in common. edge: the first address that a host which knows too few address bits gets wrong."""
    outcomes = [r['outcome'] for r in runs]
    if set(outcomes) == {'right'}:
        kinds = [line[0] for t in traces for line in t]
        cycles, stores = sum(r['cycles'] for r in runs), sum(r['stores'] for r in runs)
        each = (cycles - stores) / (kinds.count('F') + kinds.count('L'))
        return (f'{cycles} cycles, {each:.2f} for a fetch or load, {stores / kinds.count("S"):.2f} for a store; sof high in {sum(r["sof"] for r in runs)}, '
                f'low for at most {max(r["longest"] for r in runs)} in a row')
    if set(outcomes) == {'wrong'}:
        beyond = [next((i for i, line in enumerate(t) if line[0] in 'FL' and int(line[2:10], 16) >= edge), None) for t in traces]
        return f'the first wrong word is that of the first fetch or load at or above {edge:#x} in {sum(r["first"] == i for r, i in zip(runs, beyond))}'
    if set(outcomes) == {'stops'}:
        return 'no wrong word; no end to a ' + ' or a '.join(sorted({dict(F='fetch', L='load', S='store')[r['next']] for r in runs}))
    return ', '.join(f'{k} in {outcomes.count(k)}' for k in ('right', 'wrong', 'stops', 'strays') if k in outcomes)


if len(sys.argv) != 3 or sys.argv[2] not in ('rtl', 'gates'):
    broke(__doc__)
work, subject = sys.argv[1:]
otherwise = False
with ThreadPoolExecutor(int(os.environ.get('J', 6))) as pool:
    for heading, size, second, rows in plan(subject):
        most = max(row[2] for row in rows)
        folders = [f'{work}/programs/{size}-{second or 0}-{seed}' for seed in range(1, most + 1)]
        traces = [program.write(folder, seed, size, second) for seed, folder in enumerate(folders, 1)]
        kinds = [line[0] for t in traces for line in t]
        print(f'{subject}: {heading}')
        print(f'  image of {size} bytes{f", and another at {second:#x}" if second else ""}; {most} programs: {kinds.count("F")} fetches, '
              f'{kinds.count("L")} loads, {kinds.count("S")} stores; highest address {max(int(line[2:10], 16) for t in traces for line in t):#x}')
        for design, name, n, options, wanted in rows:
            try:
                runs = list(pool.map(lambda i: simulate(design, folders[i], traces[i], i + 1, options), range(n)))
            except (RuntimeError, OSError) as e:
                broke(e)
            as_wanted = all(r['outcome'] == wanted or wanted == 'not right' and r['outcome'] != 'right' for r in runs)
            otherwise |= not as_wanted
            print(f'    {name:42s} right {sum(r["outcome"] == "right" for r in runs):2d} of {n:2d}   {describe(runs, traces[:n], second or 256)}'
                  + ('' if as_wanted else f'   ⛔ wanted: {wanted}'), flush=True)
sys.exit(3 if otherwise else 0)
