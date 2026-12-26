"""The first day of the chip: a small host for the tile tt_um_saltworks_ndf_c32, one clock at a time.

The same file runs in two places:
  on the demo board, under its MicroPython:   import first_day; first_day.on_board()
  here, against the submitted Verilog:        run.sh (python3 first_day.py VVP)
It asks for four calls only: put(ui, uio), get() -> (uo, uio), clk(v), rst(v).

The expected values are those of the submitted design in simulation, its known errors included
(docs/ERRATUM-core32-2026-10-05.md, docs/ERRATUM-ndf-mac-weights-2026-12-23.md). Where a right RV32I
processor would give another word, the line names that word too. Exit 0: all as expected. 1: something else.

The host serves memory as the datasheet says: byte k of a word goes out in the clock that shows byte k of
the address, so it can go by the low address byte alone, and a program has at most 256 bytes.
"""

NOP = 0x13
IDLE, FETCH, LOAD, STORE = 0, 1, 2, 3  # the type of a loop, on uio[1:0] at phase 0
SOF, DAT = 0x40, 0x04  # uio[6] and uio[2]
DRIVEN = 0x4C  # the host drives uio[2], [3] and [6]; the chip drives the others (uio_oe is 1011_0011)


class Host:
    def __init__(self, pins, program=(), data=None):
        self.p = pins
        self.mem = {4 * i: w for i, w in enumerate(program)}
        self.mem.update(data or {})
        self.news = []

    def say(self, words):
        if len(self.news) < 6:
            self.news.append("clock %d: %s" % (self.n, words))

    def reset(self):
        p = self.p
        self.n = 0
        self.clear()
        self.flag = None
        self.fetched = []
        self.stores = []
        self.moved = [0xFF, 0]
        p.clk(0)
        p.rst(0)
        p.put(0, 0)
        for _ in range(4):
            p.clk(1)
            p.clk(0)
        p.rst(1)
        self.cycle(sof=1)
        self.flag = 0  # realign in the first clock, so no transaction is broken

    def clear(self):
        self.hp = 0
        self.kind = IDLE
        self.low = 0
        self.word = 0
        self.beat = None

    def cycle(self, dat=0, sof=0):
        """One clock: look, answer, look again, edge. Returns uio_out as it stood before the edge."""
        p = self.p
        k = self.hp
        uo, uio = p.get()
        if k == 0:
            self.kind = uio & 3
            self.low = uo & 0xFC
            self.word = 0
        elif uio & 3 != k:
            self.say("the phase pins show %d in phase %d" % (uio & 3, k))
        w = self.mem.get(self.low, NOP) if self.kind in (FETCH, LOAD) else 0
        p.put((w >> 8 * k) & 0xFF, (SOF if sof else 0) | (DAT if dat else 0))
        again = p.get()
        if not sof and again != (uo, uio):
            self.say(
                "the outputs changed with the inputs: %02x %02x, then %02x %02x"
                % (uo, uio, again[0], again[1])
            )
        self.word |= uo << 8 * k
        self.moved[0] &= uo
        self.moved[1] |= uo
        if self.flag is not None:
            want = 0xA0 if self.flag % 14 >= 6 else 0
            if uio & 0xA0 != want:
                self.say("uio[7], uio[5] show %02x in clock %d of the frame" % (uio & 0xA0, self.flag % 14))
        if k == 3 and not sof:
            if self.kind == FETCH:
                self.fetched.append(self.word)
            if self.kind == STORE:
                if self.beat is None:
                    self.beat = self.word
                else:
                    self.stores.append((self.beat, self.word))
                    self.mem[self.beat & 0xFC] = self.word
                    self.beat = None
        p.clk(1)
        p.clk(0)
        self.n += 1
        if sof:
            self.clear()
            self.flag = 0
        else:
            self.hp = (k + 1) & 3
            if self.flag is not None:
                self.flag += 1
        return uio


def packet(dest, value, high_first):
    b = [(value >> i) & 1 for i in range(8)]
    return [1, dest >> 2 & 1, 1, dest >> 1 & 1, 1, dest & 1] + (b[::-1] if high_first else b)


def network(pins, biases, first, second, x):
    """One run of the three cells: the result byte that leaves in frame 18, and what the host saw go wrong.
    Weights and biases go high bit first (the erratum on the MAC cells), inputs low bit first."""
    f = {c: packet(c, biases[c], True) for c in (0, 1, 2)}
    f.update({3 + c: packet(c, first[c], True) for c in (0, 1, 2)})
    f.update(
        {
            6: packet(0, x[0], False),
            7: packet(1, x[0], False),
            8: packet(0, second[0], True),
            9: packet(1, second[1], True),
            11: packet(0, x[1], False),
            12: packet(1, x[1], False),
            14: packet(2, second[2], True),
        }
    )
    h = Host(pins)
    h.reset()
    out = 0
    for n in range(19 * 14):
        bits = f.get(n // 14)
        u = h.cycle(dat=bits[n % 14] if bits else 0)
        if n // 14 == 18 and n % 14 >= 6:
            out |= (u >> 4 & 1) << (n % 14 - 6)
    return out, h.news


# --- the CPU: a program made here, so that nothing has to be carried to the board
def i(op, f3, rd, rs1, imm):
    return (imm & 0xFFF) << 20 | rs1 << 15 | f3 << 12 | rd << 7 | op


def r(f7, f3, rd, rs1, rs2):
    return f7 << 25 | rs2 << 20 | rs1 << 15 | f3 << 12 | rd << 7 | 0x33


def sw(rs2, off):
    return (off >> 5 & 0x7F) << 25 | rs2 << 20 | 2 << 12 | (off & 31) << 7 | 0x23


PROGRAM = [
    i(0x13, 0, 1, 0, 7),
    i(0x13, 0, 2, 0, -3),
    r(0, 0, 3, 1, 2),
    sw(3, 0x80),
    0x80000237,
    i(0x13, 5, 5, 4, 0x404),
    sw(5, 0x84),
    i(3, 2, 6, 0, 0xC0),
    sw(6, 0x88),
    i(3, 2, 6, 0, 0xC0),
    sw(6, 0x8C),
    r(0, 4, 7, 3, 1),
    sw(7, 0x90),
    0x0000006F,
]
DATA = {0xC0: 0x12345678}
STORES = [  # (address, on this chip, on a right CPU, what it is)
    (0x80, 4, 4, "ADDI, ADD, SW"),
    (0x84, 0x08000000, 0xF8000000, "SRAI, a known error: it shifts logically"),
    (0x88, 0, 0x12345678, "the first LW, a known error: it gives the word of the load before it"),
    (0x8C, 0x12345678, 0x12345678, "the same LW a second time"),
    (0x90, 3, 3, "XOR"),
]
# --- PROBES, made by probes.py
# (its name in the report, the program, the image, tohost, the first result, the number of stores,
#  [(what it is, on this chip, on a right CPU)])
PROBES = [
    ("SRA", "sra_probe",
     "ff0000930020019301f00513800006b700f003930a000a134020d113002a2023"
     "4030d233004a22230020d293005a24230030d333006a26234013d413008a2823"
     "41f0d493009a2a2340a0d5b300ba2c234000d61300ca2e234046d71302ea2023"
     "403007b302fa2223c0000813030a2423001005130900059300a5a0230000006f"
     "0000006f00000000000000000000000000000000000000000000000000000000"
     "0000000000000000000000000000000000000000000000000000000000000000"
     "0000000000000000000000000000000000000000000000000000000000000000",
     0x90, 0xa0, 12, [
         ("SRAI -16,2", 0x3ffffffc, 0xfffffffc),
         ("SRA  -16,2", 0x3ffffffc, 0xfffffffc),
         ("SRLI -16,2", 0x3ffffffc, 0x3ffffffc),
         ("SRL  -16,2", 0x3ffffffc, 0x3ffffffc),
         ("SRAI 15,1", 0x00000007, 0x00000007),
         ("SRAI -16,31", 0x00000001, 0xffffffff),
         ("SRA  -16,31", 0x00000001, 0xffffffff),
         ("SRAI -16,0", 0xfffffff0, 0xfffffff0),
         ("SRAI 0x80000000,4", 0x08000000, 0xf8000000),
         ("SUB 0-2", 0xfffffffe, 0xfffffffe),
         ("ADDI -1024", 0xfffffc00, 0xfffffc00),
     ]),
    ("LW", "lw_probe",
     "06c00a1306000a93000aa283005a2023004aa303006a2223008aa383007a2423"
     "008aa403008a2623000aa483009a282304d0051300aa2a230010051305000593"
     "00a5a0230000006f0000006f0000000000000000000000000000000000000000"
     "1111111122222222333333330000000000000000000000000000000000000000"
     "000000000000000000000000",
     0x50, 0x6c, 7, [
         ("LW dat[0]", 0x00000000, 0x11111111),
         ("LW dat[1]", 0x11111111, 0x22222222),
         ("LW dat[2]", 0x22222222, 0x33333333),
         ("LW dat[2] again", 0x33333333, 0x33333333),
         ("LW dat[0]", 0x33333333, 0x11111111),
         ("ADDI 77", 0x0000004d, 0x0000004d),
     ]),
    ("LW2", "workaround_probe2",
     "09c00a1309000a93aaaa54b755548493000aa283049a2023000aa283005a2023"
     "004aa303009aa223004aa303006a2223004aa303004aa303006a2423000a8393"
     "0083a0030083a383007a2623000aa003000aa403008a2823000a83930083a383"
     "007a2a23001005130800059300a5a0230000006f0000006f0000000000000000"
     "0000000000000000000000000000000011111111222222223333333300000000"
     "0000000000000000000000000000000000000000000000000000000000000000"
     "0000000000000000000000000000000000000000000000000000000000000000",
     0x80, 0x9c, 9, [
         ("LWx2, a store to another address between", 0x11111111, 0x11111111),
         ("LWx2, a store to the LOADED address between", 0x22222222, 0xaaaa5555),
         ("LWx2 of that address, after the store", 0xaaaa5555, 0xaaaa5555),
         ("LW x0, then LW with rd = rs1", 0x33333333, 0x33333333),
         ("LW x0, then LW with rd != rs1", 0x11111111, 0x11111111),
         ("a single LW with rd = rs1", 0x11111111, 0x33333333),
     ]),
]
# --- end of PROBES
class Report:
    """prints a line for each check and counts those that are not as expected"""

    def __init__(self, say):
        self.say = say
        self.bad = 0

    def line(self, name, ok, words):
        self.bad += not ok
        self.say("%-8s %s  %s" % (name, "as expected" if ok else "NEWS       ", words))

    def word(self, name, got, at, made, right, what):
        """one stored word; got is (address, word), or None when the store never came"""
        words = "%08x at %x, %s" % (got[1], got[0], what) if got else "no store at %x, %s" % (at, what)
        if made != right:
            words += " (a right CPU: %08x)" % right
            if got == (at, right):
                words += " - THE KNOWN ERROR IS NOT THERE"
        self.line(name, got == (at, made), words)


def test_fetches(pins, report):
    """nothing but NOPs: the program counter, each address pin, the window flag"""
    h = Host(pins)
    h.reset()
    while len(h.fetched) < 65 and h.n < 400:
        h.cycle()
    ok = h.fetched == [4 * n for n in range(65)]
    first = " ".join("%x" % a for a in h.fetched[:6])
    report.line("COUNT", ok, "65 fetches, the address from 0 up by 4" if ok else "the first fetches ask for " + first)
    stuck = [b for b in range(2, 8) if h.moved[0] >> b & 1 or not h.moved[1] >> b & 1]
    report.line("PINS", not stuck, "never moved: uo_out%s" % stuck if stuck else "uo_out[7:2] have each been 0 and 1")
    good = "the phases, the window flag, and outputs that do not hang on the inputs"
    report.line("FLAG", not h.news, "; ".join(h.news) or good)


def test_network(pins, report):
    """the three cells with the weights that load as sent, 0 and -1, then the exclusive or of the datasheet"""
    got = [
        network(pins, [b] * 3, [w] * 3, [w] * 3, (x, 127)) for b in (0, 0xFF) for w in (0, 0xFF) for x in (1, 0x80)
    ]
    ok = all(g == (0, []) for g in got)
    report.line("ZERO", ok, "weights and biases of 0 and -1: the result is 00 in 8 of 8 runs" if ok else str(got))
    want = {(0, 0): 0, (0, 1): 0xFF, (1, 0): 0xFF, (1, 1): 0}
    got = {x: network(pins, (0xFF, 0xFD, 0xFF), (2, 2, 0xFE), (2, 2, 4), x) for x in want}
    ok = all(got[x] == (want[x], []) for x in want)
    report.line("XOR", ok, "00, ff, ff, 00" if ok else str(got))


def test_program(pins, report):
    """the short program above: each store in its order"""
    h = Host(pins, PROGRAM, DATA)
    h.reset()
    while len(h.stores) < len(STORES) and h.n < 600:
        h.cycle()
    ok = len(h.stores) == len(STORES) and not h.news
    report.line("CPU", ok, "; ".join(["%d stores in %d clocks" % (len(h.stores), h.n)] + h.news))
    for n, (at, made, right, what) in enumerate(STORES):
        report.word("  %02x" % at, h.stores[n] if n < len(h.stores) else None, at, made, right, what)


def test_probes(pins, report):
    """the probe programs of Sim/conformance: each runs until it stores to `tohost`, then its results are read"""
    for tag, name, image, tohost, out, count, rows in PROBES:
        h = Host(pins, [int(image[n : n + 8], 16) for n in range(0, len(image), 8)])
        h.reset()
        while (not h.stores or h.stores[-1][0] != tohost) and h.n < 1200:
            h.cycle()
        ok = len(h.stores) == count and h.stores[-1] == (tohost, 1) and not h.news
        words = "%s: %d stores of %d in %d clocks" % (name, len(h.stores), count, h.n)
        report.line(tag, ok, "; ".join([words] + h.news))
        last = dict(h.stores)
        for n, (what, made, right) in enumerate(rows):
            at = out + 4 * n
            got = (at, last[at]) if at in last else None
            report.word("  %s.%d" % (tag.lower(), n), got, at, made, right, what)


def tests(pins, say=print):
    report = Report(say)
    for test in (test_fetches, test_network, test_program, test_probes):
        test(pins, report)
    say("%d LINES OF NEWS" % report.bad if report.bad else "ALL AS EXPECTED")
    return report.bad


def on_board():
    """On the demo board, through its own library (tt-micropython-firmware f2e54ebe). NEVER RUN on a board; board/run.py
    runs it in simulation. The eight input switches must be off: the library leaves an input that reads high alone."""
    from ttboard.demoboard import DemoBoard
    from ttboard.mode import RPMode

    tt = DemoBoard.get()
    tt.ui_in.value = 0  # low before the mode lets the pins go: a pin of the RP2350 let go from high can stay high
    tt.mode = RPMode.ASIC_RP_CONTROL
    tt.ui_in.value = 0
    if int(tt.ui_in.value):
        raise RuntimeError("an input switch is on: ui_in reads %02x" % int(tt.ui_in.value))
    if not tt.shuttle.tt_um_saltworks_ndf_c32.enable():
        raise RuntimeError("the board did not select the tile")
    tt.clock_project_stop()  # after enable(), which starts the clock at the frequency of info.yaml
    tt.uio_oe_pico.value = DRIVEN
    tt.pins.project_clk_driven_by_RP2(True)
    tt.reset_project(True)

    class Pins:
        def put(self, ui, uio):
            tt.ui_in.value = ui
            tt.uio_in.value = uio

        def get(self):
            return int(tt.uo_out.value), int(tt.uio_out.value) & ~DRIVEN & 0xFF

        def clk(self, v):
            tt.clk(v)

        def rst(self, v):
            tt.reset_project(not v)  # high is let go to the board's pull-up: the reset button pulls this line to ground

    return tests(Pins())


class Simulated:
    """pins.v, asked by lines: ui, uio, clk and rst_n go in, uo_out, uio_out and uio_oe come back"""

    def __init__(self, command):
        import subprocess

        pipe = subprocess.PIPE
        self.q = subprocess.Popen(command, stdin=pipe, stdout=pipe, text=True, bufsize=1)
        self.s = [0, 0, 0, 0]
        self.ask()

    def ask(self):
        self.q.stdin.write("%x %x %x %x\n" % tuple(self.s))
        line = self.q.stdout.readline().split()
        if len(line) != 4 or line[0] != "PINS":
            raise SystemExit("the simulator said %r" % line)
        self.out = line[1:]

    def put(self, ui, uio):
        self.s[:2] = ui, uio
        self.ask()

    def clk(self, v):
        self.s[2] = v
        self.ask()

    def rst(self, v):
        self.s[3] = v
        self.ask()

    def get(self):
        if "x" in "".join(self.out).lower() or self.out[2] != "b3":
            raise SystemExit("the pins show %s; uio_oe should be b3" % self.out)
        return int(self.out[0], 16), int(self.out[1], 16) & ~DRIVEN & 0xFF


if __name__ == "__main__":
    import sys

    sys.exit(1 if tests(Simulated(["vvp", "-n", sys.argv[1]])) else 0)
