"""usage: sign.py <workdir> <rtl|gates>. What a host CAN still get from the submitted design, through the pins alone.
Send an odd bias B and even weights W, W' high bit first, and the inputs low bit first. If S = B + W*x + W'*x' is from -128 to 127,
the result byte is ff when S > 0 and 00 when S < 0, and cell 2 reads ff as -1. This runs that rule on cell 0, on cell 1, on all
three cells as a threshold network, and on the exclusive or. Exit code 0 if every result byte is as the rule says, 3 if one is not.
Any other: it broke."""
import random
import subprocess
import sys
from model import CYCLES, PER_NET, read_log, tape

work, subject = sys.argv[1:3]
r = random.Random(1222)


def odd():
    return r.randrange(-127, 128, 2)


def in_range(s):
    return -128 <= s <= 127


def pick(group):
    """A random case whose three sums are in range, with small and large weights both."""
    while True:
        k = r.choice([4, 16, 128])
        even = lambda: max(-128, min(126, 2*r.randrange(-k//2, k//2 + 1)))
        x = lambda: r.randrange(-min(k, 128), min(k, 128))
        n = dict(b0=odd(), b1=odd(), b2=odd(), W00=even(), W01=even(), W10=even(), W11=even(), W20=even(), W21=even(), x0=x(), x1=x())
        if group == 'cell 0':                            # cell 2 only repeats the sign that cell 0 found
            n.update(b2=-1, W20=-2, W21=0)
        if group == 'cell 1':
            n.update(b2=-1, W20=0, W21=-2)
        s0 = n['b0'] + n['W00']*n['x0'] + n['W01']*n['x1']
        s1 = n['b1'] + n['W10']*n['x0'] + n['W11']*n['x1']
        if not (in_range(s0) and in_range(s1)):
            continue
        s2 = n['b2'] - n['W20']*(s0 > 0) - n['W21']*(s1 > 0)
        if in_range(s2):
            return n, 255 if s2 > 0 else 0


cases = [(g,) + pick(g) for g in ('cell 0', 'cell 1', 'all three') for _ in range(256)]
for a in (0, 1):
    for b in (0, 1):
        cases.append(('exclusive or', dict(b0=-1, b1=-3, b2=-1, W00=2, W01=2, W10=2, W11=2, W20=-2, W21=4, x0=a, x1=b), 255*(a ^ b)))
lines = ['0000000'] * 3
for c in cases:
    lines += tape(c[1], True)
lines += ['1000000']
with open(f"{work}/{subject}-sign.tape", 'w') as f:
    f.write('\n'.join(lines) + '\n')
out = subprocess.run(['vvp', '-N', f"{work}/{subject}/ship.vvp", f"+tape={work}/{subject}-sign.tape", f"+n={len(lines)}"],
                     capture_output=True, text=True, check=True).stdout
rows = read_log(out.splitlines())
if len(rows) != len(lines):
    print(f"BROKE: {len(rows)} cycles printed, {len(lines)} on the tape")
    sys.exit(2)
total = {}
for i, (group, _, want) in enumerate(cases):
    first = 3 + i*PER_NET + 1 + 18*CYCLES
    y = ''.join(rows[first + c][1][3] for c in range(6, 14))[::-1]
    t = total.setdefault(group, [0, 0, 0])
    t[0] += y == f"{want:08b}"
    t[1] += 1
    t[2] += want == 255
for group, (right, n, ff) in total.items():
    print(f"{subject}, sign rule, {group}: {right}/{n} result bytes as the rule says (ff wanted in {ff}, 00 in {n - ff})")
sys.exit(0 if all(right == n for right, n, _ in total.values()) else 3)
