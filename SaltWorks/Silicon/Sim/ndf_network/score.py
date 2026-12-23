"""usage: score.py <workdir> <rtl|gates> <ship|ctl> <mode> <low|high>
Sends 256 networks through the pins and compares the design with arithmetic. Exit code 0: PASS. 3: FAIL. Any other: the run broke.

ship = the submitted files, untouched. ctl = the same files after mkctl.py: mode 0 leaves the load as shipped, mode 1 turns its
direction round, mode 2 feeds the full 32-bit word. low|high = which of the eight value bits of a load is sent first.

PASS needs all four: every load leaves its int8 value, sign-extended, in the register; the accumulators of cells 0 and 1 hold the
right sums; every result frame has its valid window; every result byte is bits 13 to 6 of the right sum.
The fourth is NOT what the design document promises. It promises the low byte, and no design here sends that: the serialiser is
the chip's second fault, and no control here mends it. The low byte is counted and printed, and it does not enter the verdict."""
import subprocess
import sys
from model import CYCLES, FIRST_USE, FRAMES, SLOTS, expect, nets, read_log, relu, s32, tape


def broke(why):
    print("BROKE:", why)
    sys.exit(2)


if len(sys.argv) != 6:
    broke(__doc__)
work, subject, variant, mode, order = sys.argv[1:]
if subject not in ('rtl', 'gates') or variant not in ('ship', 'ctl') or order not in ('low', 'high') or mode not in ('0', '1', '2'):
    broke(__doc__)
if variant == 'ship' and mode != '0':
    broke("the submitted files have no modes")

networks = nets()
N = len(networks)
lines, start = ['0000000'] * 3, []                       # three cycles of reset
for net in networks:
    lines += tape(net, order == 'high')
    start.append(len(lines) - FRAMES*CYCLES)
lines += ['1000000']
name = f"{subject}-{variant}-mode{mode}-{order}"
with open(f"{work}/{name}.tape", 'w') as f:
    f.write('\n'.join(lines) + '\n')
with open(f"{work}/{name}.log", 'w') as f:
    r = subprocess.run(['vvp', '-N', f"{work}/{subject}/{variant}.vvp", f"+tape={work}/{name}.tape", f"+n={len(lines)}",
                        f"+mode={mode}"], stdout=f)
rows = read_log(f"{work}/{name}.log")
if r.returncode or len(rows) != len(lines):
    broke(f"{name}: vvp gave {r.returncode} and {len(rows)} cycles; the tape has {len(lines)}")


def at(i, frame, cycle):
    return rows[start[i] + frame*CYCLES + cycle]


loads = sums = valid = shifted_right = low_right = shifted_own = unknown = 0
values = set()
for i, net in enumerate(networks):
    for k in SLOTS:
        got = at(i, *FIRST_USE[k])[3 + int(k[1])]
        unknown += 'x' in got.lower()
        if got == f"{net[k] & 0xffffffff:08x}":
            loads += 1
            values.add(net[k])
    promised, shifted = expect(net, 'low'), expect(net, 'b13_6')
    sums += at(i, 12, 0)[6] == f"{promised['a0'] & 0xffffffff:08x}"
    sums += at(i, 13, 0)[7] == f"{promised['a1'] & 0xffffffff:08x}"
    pins = [at(i, 18, c)[1] for c in range(CYCLES)]      # uio_out[7:4]: valid, 0, valid of the edge, data of the edge
    valid += [p[0] for p in pins] == ['0']*6 + ['1']*8
    y = ''.join(p[3] for p in pins[6:])[::-1]            # the first payload bit is the lowest
    shifted_right += y == f"{shifted['y']:08b}"
    low_right += y == f"{promised['y']:08b}"
    held = at(i, 18, 0)[8]                               # what cell 2's accumulator holds, right or wrong
    if 'x' not in held.lower():
        shifted_own += y == f"{(relu(s32(int(held, 16))) >> 6) & 255:08b}"

ok = loads == 9*N and sums == 2*N and valid == N and shifted_right == N and unknown == 0
print(f"{name}: {'PASS' if ok else 'FAIL'}")
print(f"   loads that leave their value     {loads}/{9*N}   (int8 values that ever load: "
      f"{sorted(values) if len(values) < 12 else len(values)})")
print(f"   sums of cells 0 and 1 right      {sums}/{2*N}")
print(f"   valid window right               {valid}/{N}")
print(f"   result = bits 13..6, right sum   {shifted_right}/{N}")
print(f"   not in the verdict: result = bits 13..6 of the sum that cell 2 holds {shifted_own}/{N}, "
      f"result = low byte of the right sum {low_right}/{N}, registers read as unknown {unknown}")
sys.exit(0 if ok else 3)
