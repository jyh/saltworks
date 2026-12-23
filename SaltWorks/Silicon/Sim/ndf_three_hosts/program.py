#!/usr/bin/env python3
"""program.py N COMPARATORS OUT.hex: write a test program as bytes, low byte first, and print its length.

The program is the sort program of saltworks (SaltWorks/Stack/Program.lean, `cmpEx` and `batcherSort`; the network is
`batcher8` in SaltWorks/Stack/ZeroOne.lean), written out again here from its text and not extracted from Lean: five
instructions for each comparator, the first COMPARATORS of 24. With N > 0 a jump `BEQ x0, x0, +N` stands at address 0,
the program starts at N, and the gap holds `ADDI x1, x1, 1`, which spoils the result of a host that lands in it.
"""
import sys

NET = [(0, 1), (3, 2), (4, 5), (7, 6), (0, 2), (1, 3), (6, 4), (7, 5), (0, 1), (2, 3), (5, 4), (7, 6),
       (0, 4), (1, 5), (2, 6), (3, 7), (0, 2), (1, 3), (4, 6), (5, 7), (0, 1), (2, 3), (4, 5), (6, 7)]
SLT, XOR = 2, 4


def r_type(f3, rd, a, b):
    return b << 20 | a << 15 | f3 << 12 | rd << 7 | 0x33


def beq(a, b, off):
    assert off % 2 == 0 and 0 <= off < 4096
    return (off >> 5 & 63) << 25 | b << 20 | a << 15 | (off >> 1 & 15) << 8 | (off >> 11 & 1) << 7 | 0x63


jump, count, out = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3]
code = []
if jump:
    code = [beq(0, 0, jump)] + [1 << 20 | 1 << 15 | 1 << 7 | 0x13] * (jump // 4 - 1)
for lo, hi in NET[:count]:
    a, b = lo + 1, hi + 1                 # the data registers are x1 to x8, x9 is scratch
    code += [r_type(SLT, 9, b, a), beq(9, 0, 16), r_type(XOR, a, a, b), r_type(XOR, b, a, b), r_type(XOR, a, a, b)]
data = [w >> 8 * k & 255 for w in code for k in range(4)]
with open(out, "w") as f:
    f.write("\n".join(f"{x:02x}" for x in data + [0] * (4096 - len(data))) + "\n")
print(len(data))
