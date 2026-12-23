"""The 2-2-1 network of docs/ndf-council-example-221.md as a pin tape, and the arithmetic that the network promises.

Written from that document and from docs/ndf-top-module-design-v1.md (D4(c), D4(h), D6), not from the RTL.
One tape line is one clock cycle: rst_n sof edge_dat edge_vld cx2 cx1 cx0.
The three cx bits are not pins. Only the control netlists read them, in mode 2 (see mkctl.py)."""
import random

FRAMES, CYCLES = 22, 14                                  # one run of the timetable: 22 frames of 14 cycles
PER_NET = FRAMES * CYCLES + 1                            # plus the one sof cycle that starts it

SLOTS = ['b0', 'b1', 'b2', 'W00', 'W10', 'W20', 'W01', 'W11', 'W21']    # the nine loads: a bias or weight, then its cell
# frame -> (cell that receives it, name). W<cell><input>
LOAD_FRAMES = {0: (0, 'b0'), 1: (1, 'b1'), 2: (2, 'b2'), 3: (0, 'W00'), 4: (1, 'W10'), 5: (2, 'W20'),
               8: (0, 'W01'), 9: (1, 'W11'), 14: (2, 'W21')}
INPUT_FRAMES = {6: (0, 'x0'), 7: (1, 'x0'), 11: (0, 'x1'), 12: (1, 'x1')}
# (frame, cycle) at which each loaded value is first used, sampled before that clock edge
FIRST_USE = {'b0': (2, 11), 'b1': (3, 11), 'b2': (4, 11), 'W00': (6, 6), 'W10': (7, 6), 'W20': (13, 6),
             'W01': (11, 6), 'W11': (12, 6), 'W21': (17, 6)}


def s8(v):
    v &= 255
    return v - 256 if v & 128 else v


def s32(v):
    v &= 0xffffffff
    return v - (1 << 32) if v >> 31 else v


def relu(a):
    return a if a > 0 else 0


def packet(dest, value, high_bit_first=False):
    """Six header cycles (activity bit, address bit, three times), then eight payload bits."""
    header = [1, (dest >> 2) & 1, 1, (dest >> 1) & 1, 1, dest & 1]
    bits = [(value >> k) & 1 for k in range(8)]
    return header + (bits[::-1] if high_bit_first else bits)


def tape(net, loads_high_bit_first=False):
    """The tape of one network. The inputs always go low bit first; the loads as asked."""
    dat = [0] * (FRAMES * CYCLES)
    cx = [[0] * (FRAMES * CYCLES) for _ in range(3)]
    for f, (cell, name) in list(LOAD_FRAMES.items()) + list(INPUT_FRAMES.items()):
        load = f in LOAD_FRAMES
        dat[f*CYCLES:f*CYCLES + CYCLES] = packet(cell, net[name], loads_high_bit_first and load)
        if load:                                         # control mode 2: the full 32-bit word, high bit first
            word = net[name] & 0xffffffff
            for n in range(32):
                cx[cell][f*CYCLES + 6 + n] = (word >> (31 - n)) & 1
    lines = ['1100000']
    for t in range(FRAMES * CYCLES):
        valid = 1 if (t // CYCLES) in LOAD_FRAMES or (t // CYCLES) in INPUT_FRAMES else 0
        lines.append(f"10{dat[t]}{valid}{cx[2][t]}{cx[1][t]}{cx[0][t]}")
    return lines


def expect(net, result):
    """What the arithmetic gives. result 'low': a cell's result is the low byte of its rectified sum, as the design document
    promises. result 'b13_6': it is bits 13 to 6 of the rectified sum, as the submitted serialiser sends it."""
    pick = (lambda a: s8(relu(a))) if result == 'low' else (lambda a: s8(relu(a) >> 6))
    a0 = net['b0'] + net['W00']*net['x0'] + net['W01']*net['x1']
    a1 = net['b1'] + net['W10']*net['x0'] + net['W11']*net['x1']
    h0, h1 = pick(a0), pick(a1)
    a2 = net['b2'] + net['W20']*h0 + net['W21']*h1
    return dict(a0=a0, a1=a1, a2=a2, y=pick(a2) & 255)


def nets():
    """256 networks: each of the nine loads takes every int8 value exactly once; the inputs are random."""
    r = random.Random(20261222)
    perms = {k: r.sample(range(-128, 128), 256) for k in SLOTS}
    out = []
    for i in range(256):
        n = {k: perms[k][i] for k in SLOTS}
        n['x0'], n['x1'] = r.randrange(-128, 128), r.randrange(-128, 128)
        out.append(n)
    return out


def read_log(path_or_lines):
    """The bench's printed lines: cycle, uio_out[7:4], uio_oe, w0, w1, w2, a0, a1, a2."""
    lines = open(path_or_lines) if isinstance(path_or_lines, str) else path_or_lines
    return [l.split() for l in lines if l[:1].isdigit()]
