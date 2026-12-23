"""Random RV32I programs for the memory host, and the bus trace that a right processor makes of each.

The model is written from the RISC-V manual, not from the chip's Verilog. The processor's known faults (docs/ERRATUM-core32-2026-10-05.md)
are kept out of the programs and are not modelled: no SRA, no SRAI, and every LW stands twice, because the first gives the last load's word.
Code and data are scattered over an image of `size` bytes, or over two such images, the second one at `base`."""
import os
import random

M = 0xffffffff


def sx(v, n):
    v &= (1 << n) - 1
    return v - (1 << n) if v >> (n - 1) else v


# ---- encoders ------------------------------------------------------------------------------------------------------------------
def R(f7, rs2, rs1, f3, rd):
    return f7 << 25 | rs2 << 20 | rs1 << 15 | f3 << 12 | rd << 7 | 0x33


def I(imm, rs1, f3, rd, op):
    return (imm & 0xfff) << 20 | rs1 << 15 | f3 << 12 | rd << 7 | op


def SW(imm, rs2, rs1):
    return ((imm >> 5) & 0x7f) << 25 | rs2 << 20 | rs1 << 15 | 2 << 12 | (imm & 0x1f) << 7 | 0x23


def B(imm, rs2, rs1, f3):
    return (((imm >> 12) & 1) << 31 | ((imm >> 5) & 0x3f) << 25 | rs2 << 20 | rs1 << 15 | f3 << 12
            | ((imm >> 1) & 0xf) << 8 | ((imm >> 11) & 1) << 7 | 0x63)


def U(imm, rd, op):
    return (imm & 0xfffff000) | rd << 7 | op


def JAL(imm, rd):
    return (((imm >> 20) & 1) << 31 | ((imm >> 1) & 0x3ff) << 21 | ((imm >> 11) & 1) << 20
            | ((imm >> 12) & 0xff) << 12 | rd << 7 | 0x6f)


ALUI, LOAD, JALR, LUI, AUIPC = 0x13, 0x03, 0x67, 0x37, 0x17


# ---- the model -----------------------------------------------------------------------------------------------------------------
def run(mem, end, limit=200000):
    """mem: address -> word. Returns the bus transactions (kind, address, word), up to and including the first fetch at `end`."""
    x, written, pc, out, mem = [0] * 32, {0}, 0, [], dict(mem)

    def reg(r):
        assert r in written, f'reads x{r} before it is written'
        return x[r]

    while True:
        assert len(out) < limit, 'program too long'
        w = mem[pc]
        out.append(('F', pc, w))
        if pc == end:
            return out
        op, rd, f3, rs1, rs2, f7 = w & 0x7f, w >> 7 & 31, w >> 12 & 7, w >> 15 & 31, w >> 20 & 31, w >> 25
        nxt, val = (pc + 4) & M, None
        if op == LUI:
            val = w & 0xfffff000
        elif op == AUIPC:
            val = (pc + (w & 0xfffff000)) & M
        elif op == 0x6f:
            imm = sx((w >> 31) << 20 | (w >> 12 & 0xff) << 12 | (w >> 20 & 1) << 11 | (w >> 21 & 0x3ff) << 1, 21)
            val, nxt = nxt, (pc + imm) & M
        elif op == JALR:
            val, nxt = nxt, (reg(rs1) + sx(w >> 20, 12)) & M & ~1
        elif op == 0x63:
            a, b = reg(rs1), reg(rs2)
            imm = sx((w >> 31) << 12 | (w >> 7 & 1) << 11 | (w >> 25 & 0x3f) << 5 | (w >> 8 & 0xf) << 1, 13)
            if {0: a == b, 1: a != b, 4: sx(a, 32) < sx(b, 32), 5: sx(a, 32) >= sx(b, 32), 6: a < b, 7: a >= b}[f3]:
                nxt = (pc + imm) & M
        elif op == LOAD:
            assert f3 == 2
            a = (reg(rs1) + sx(w >> 20, 12)) & M
            val = mem[a]
            out.append(('L', a, val))
        elif op == 0x23:
            assert f3 == 2
            a = (reg(rs1) + sx(f7 << 5 | rd, 12)) & M
            mem[a] = reg(rs2)
            out.append(('S', a, mem[a]))
        elif op in (ALUI, 0x33):
            a, b = reg(rs1), reg(rs2) if op == 0x33 else sx(w >> 20, 12) & M
            sh = b & 31
            assert not (f3 == 5 and f7 == 0x20), 'SRA or SRAI'
            val = {0: a - b if op == 0x33 and f7 == 0x20 else a + b, 1: a << sh, 2: int(sx(a, 32) < sx(b, 32)), 3: int(a < b),
                   4: a ^ b, 5: a >> sh, 6: a | b, 7: a & b}[f3] & M
        else:
            raise AssertionError(f'opcode {op:x}')
        if val is not None and rd:
            x[rd] = val
            written.add(rd)
        pc = nxt


# ---- the generator -------------------------------------------------------------------------------------------------------------
class Full(Exception):
    pass


def build(seed, size, base=None):
    for t in range(1000):                                # a small image can come out too full: draw again
        try:
            return draw(random.Random(f'{seed}/{size}/{base}/{t}'), size, base)
        except Full:
            pass
    raise RuntimeError('no program fits')


def draw(r, size, base):
    small = size <= 512
    used = list(range(1, 6 if small else 16))            # the registers that the program computes with
    TB, TC = 30, 31                                      # one for addresses, one to count loops
    words, taken = {}, set()
    regions = [0] + ([base] if base is not None else [])

    def place(n, fixed=None, low=0):
        for _ in range(500):
            a = fixed if fixed is not None else r.choice(regions) + 4 * r.randrange(low >> 2, (size >> 2) - n + 1)
            span = range(a, a + 4 * n, 4)
            if not any(s in taken for s in span):
                taken.update(span)
                return a
        raise Full

    def li(rd, v):
        return [U((v - sx(v, 12)) & M, rd, LUI), I(sx(v, 12), rd, 0, rd, ALUI)]

    def alu():
        rd, a, b = r.choice(used), r.choice(used), r.choice(used)
        two_registers, f3 = r.random() < .5, r.randrange(8)
        if two_registers:
            return R(0x20 if f3 == 0 and r.random() < .5 else 0, b, a, f3, rd)
        return I(r.randrange(32) if f3 in (1, 5) else r.randrange(4096), a, f3, rd, ALUI)

    data = [place(1, low=192 if small else 512) for _ in range(4 if small else 24)]
    for d in data:
        words[d] = r.getrandbits(32)

    def access(store, d, reg):
        pre, b, lo = ([], 0, d) if d < 2048 else ([U((d - sx(d, 12)) & M, TB, LUI)], TB, sx(d, 12))
        return pre + ([SW(lo, reg, b)] if store else [I(lo, b, 2, reg, LOAD)] * 2)

    blocks, per = (3, 4) if small else (12, 10)
    bodies = []
    for k in range(blocks):
        c = []
        if k == 0:
            for q in used:
                c += [I(r.randrange(4096), 0, 0, q, ALUI)] if small else li(q, r.getrandbits(32))
        for _ in range(per):
            t = r.random()
            if t < .45:
                c.append(alu())
            elif t < .52:
                c.append(U(r.getrandbits(32), r.choice(used), r.choice((LUI, AUIPC))))
            elif t < .64:                                # a branch over one instruction
                c += [B(8, r.choice(used), r.choice(used), r.choice((0, 1, 4, 5, 6, 7))), alu()]
            elif t < .70:                                # a loop of 2 to 4 rounds
                c += [I(r.randrange(2, 5), 0, 0, TC, ALUI), alu(), I(-1, TC, 0, TC, ALUI), B(-8, 0, TC, 1)]
            else:
                c += access(r.random() < .45, r.choice(data), r.choice(used))
        bodies.append(c)
    last = []                                            # at the end every register goes to memory, so that a wrong one shows
    for i, q in enumerate(used[:4] if small else used):
        last += access(True, data[i % len(data)], q)
    bodies.append(last)
    at = [place(len(b) + (1 if small else 2), 0 if k == 0 else None) for k, b in enumerate(bodies)]
    for k, b in enumerate(bodies):                       # from block to block: JAL where it reaches, else LUI and JALR
        a = at[k]
        pc = end = a + 4 * len(b)
        if k + 1 == len(bodies):
            b = b + [JAL(0, 0)]
        elif small or (abs(at[k + 1] - pc) < 1 << 20 and r.random() < .5):
            b = b + [JAL(at[k + 1] - pc, r.choice((0, r.choice(used))))]
        else:
            t = at[k + 1]
            b = b + [U((t - sx(t, 12)) & M, TB, LUI), I(sx(t, 12), TB, 0, r.choice((0, r.choice(used))), JALR)]
        for i, w in enumerate(b):
            words[a + 4 * i] = w
    return words, end


def write(folder, seed, size, base=None):
    """Writes image.hex and taddr.hex for host.v. Returns the trace as the lines that host.v prints for a right run."""
    words, end = build(seed, size, base)
    trace = run(words, end)
    os.makedirs(folder, exist_ok=True)
    with open(f'{folder}/image.hex', 'w') as f:
        f.writelines(f'{a:08x} {words[a]:08x}\n' for a in sorted(words))
    with open(f'{folder}/taddr.hex', 'w') as f:
        f.writelines(f'{a:08x}\n' for _, a, _ in trace)
    return [f'{k} {a:08x} {w:08x}' for k, a, w in trace]
