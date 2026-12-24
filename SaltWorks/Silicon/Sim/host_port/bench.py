#!/usr/bin/env python3
"""The submitted chip's Verilog with its memory host (Formal/host_link/rv32i_port.v) beside it, in simulation, against an interpreter of RV32I.

Lean proves that the two together run RV32I but for FENCE, ECALL and EBREAK (`chip_runs_on_a_ram`, Refine/HostPortRam.lean), of Lean models of both, and
SAT ties the models to the Verilog. Here the two Verilog texts themselves stand on one clock, with no Lean and no SAT between them. Random programs of the
37 instructions run on them, and EVERY transfer on the port, its address, its strobes and its data, in order, must be the one that the interpreter below makes:
so an access made twice is seen as well as a wrong value. The clocks from fetch to fetch must be `price` of Refine/HostPortClocks.lean, and 8 more for
each turn that `Req.loops` there counts for an answer that comes late.
CONTROLS: the two conditions of the theorem, each broken (`sof` low; the chip and the host leave reset in one clock), and faults in the host and in the chip.

`bench.py gates` does the same, with half of the programs and 0 to 2 waits, on the signed-off netlist in the chip's place, and the PDK's own Verilog for its cells. That the netlist is the Verilog is
proved by SAT (Formal/refine_w5/run_w5.sh), by yosys's reading of both, the liberty file and ABC: none of the three is in this run. Its faults are single
gates, a NAND made a NOR: of 16 taken at random the first two programs saw 12 (2026-12-23), and six of the 12 are the controls here.

usage: bench.py [gates]      python3, iverilog and vvp on the path; one or two minutes on 14 cores, about four on a hosted runner. CHIP: a clone of jyh/tt-neural-dataflow-fabric; NETLIST: the netlist; without
them the files are fetched, each held to its hash. `gates` needs sky130A of open_pdks 8afc8346 under ~/.volare, or PDK: the folder with its verilog files.
exit 0: as it should be · 1: something came out otherwise · 2: it could not look
WHAT IT IS NOT: a proof (random programs), nor a run of a chip; the netlist runs without delays. FENCE, ECALL, EBREAK, traps and misaligned accesses are not in it."""
import collections, hashlib, os, pathlib, random, subprocess, sys, tempfile, urllib.request
from concurrent.futures import ThreadPoolExecutor
HERE = pathlib.Path(__file__).resolve().parent; HOST = HERE.parents[1] / "Formal/host_link/rv32i_port.v"
COMMIT = "01e19f7ef1d1c68255ea424265251c0a377e4b7e"; RAW = "https://raw.githubusercontent.com/jyh/tt-neural-dataflow-fabric/"
PINS = """9d33cc8f416038993d7b28009aedf3d4db0d802e src/banyan_fabric.v
6acf153fc2579c28e9e2738335e5f35b2e89c597 src/bitserial_switch.v
c06e10a301d3adf61cefea352d4ebd8841cff648 src/busadapt8.v
e8a918015484e542d3d0cee2ded4722add55910a src/core32.v
354c379610b734ff83d3f3771b6aa50666cec6e9 src/mac_cell_signed_shell.v
d13825ee1314230ee2a9a36302bbf7b4ba0c9749 src/plane32bus.v
8ac5bc0ebbfa95fd79a6a551bf1944d6b1307c86 src/ser_organ.v
cfcc4b126114d5c40c5cbc5f3c98c9afa92b4c9f src/tt_um_saltworks_ndf_c32.v
631b369575b93e5b10b11844a2a1d801707919cc test/sky130_models.v"""
NETLIST = """38a4686f264fe8143f2a1e6939bd2058c14c28abd5d77a05f9f85fd3aede209c
https://raw.githubusercontent.com/TinyTapeout/tinytapeout-sky-26c/17b56199e6b77b35e2da9fd6bbbd2fe21506d846/projects/tt_um_saltworks_ndf_c32/tt_um_saltworks_ndf_c32.v"""
CELL_PINS = """7d4b1441d06b0f2b9662befa675a0484d77149e04eb42a5f1fa2d4cfded7b2ce primitives.v
12d5d6448ccf265c544d88402d5c10ab6de9bee8b8cde48eee1f31ea8c3c3e45 sky130_fd_sc_hd.v"""
CELLS = ".volare/**/8afc8346a57fe1ab7934ba5a6056ea8b43078e71/sky130A/libs.ref/sky130_fd_sc_hd/verilog"
M = 0xffffffff; DATA = 0x2000; END = 0x3ffc
def sx(v, b): v &= (1 << b) - 1; return v - (1 << b) if v >> (b - 1) else v

# ---- a program: 90 pieces, then every register is stored, then a word to END
def rtype(f7, b, a, f3, d, o=0x33): return f7 << 25 | b << 20 | a << 15 | f3 << 12 | d << 7 | o
def itype(i, a, f3, d, o): return (i & 0xfff) << 20 | a << 15 | f3 << 12 | d << 7 | o
def stype(i, b, a, f3): return (i >> 5 & 127) << 25 | b << 20 | a << 15 | f3 << 12 | (i & 31) << 7 | 0x23
def btype(i, b, a, f3): return (i >> 12 & 1) << 31 | (i >> 5 & 63) << 25 | b << 20 | a << 15 | f3 << 12 | (i >> 1 & 15) << 8 | (i >> 11 & 1) << 7 | 0x63
def jal(i, d): return (i >> 20 & 1) << 31 | (i >> 1 & 0x3ff) << 21 | (i >> 11 & 1) << 20 | (i >> 12 & 0xff) << 12 | d << 7 | 0x6f
def li(d, v): lo = sx(v, 12); return [((v - lo) & 0xfffff000) | d << 7 | 0x37, itype(lo, d, 0, d, 0x13)]
def program(seed):
    r = random.Random(seed); p = []; g = lambda: r.randrange(32); t = lambda: r.randrange(1, 32); junk = lambda: itype(1, g(), 0, g(), 0x13)
    value = lambda: [r.getrandbits(32), 0x80000000, M, 0x7fffffff, r.getrandbits(8), 0][r.randrange(6)]
    high = lambda: r.getrandbits(18) << 14                            # the memory has 16 KiB and repeats: so each address has all of its 32 bits
    pair = lambda: (g(),) * 2 if r.randrange(3) == 0 else (g(), g()); kind = lambda: [0, 1, 4, 5, 6, 7][r.randrange(6)]; to = lambda: 0 if r.randrange(8) == 0 else g()
    for x in range(1, 32): p += li(x, value())
    for turn in range(90):
        k = r.randrange(16); see = lambda: p.append(stype(-4 * r.randrange(2, 512), p[-1] >> 7 & 31, 0, 2))                  # an arithmetic result is stored at once, so that a wrong one is seen
        if turn == 30: n = r.randrange(2, 700); c = g(); p += [btype(4 * n + 4, c, c, [0, 5, 7][r.randrange(3)])] + [junk() for _ in range(n)]   # a far branch, taken
        if turn == 60: n = r.randrange(2, 700); c = g(); p += [jal(4 * n + 8, 0)] * 2 + [junk() for _ in range(n)] + [btype(-4 * n - 4 & 0x1fff, c, c, [0, 5, 7][r.randrange(3)])]   # and back
        if k < 3: f = r.randrange(8); a = g(); p.append(rtype(32 * (f in (0, 5) and r.randrange(2)), a if r.randrange(6) == 0 else g(), a, f, to())); see()
        elif k < 6: f = r.randrange(8); p.append(itype(r.randrange(32) | 0x400 * (f == 5 and r.randrange(2)) if f in (1, 5) else r.getrandbits(12), g(), f, to(), 0x13)); see()
        elif k == 6: p.append(r.getrandbits(20) << 12 | g() << 7 | 0x37)
        elif k == 7: p.append(r.getrandbits(20) << 12 | g() << 7 | 0x17)
        elif k < 13:                                                  # a load or a store; the base may be the register that is loaded or stored
            f = [0, 1, 2, 4, 5, 0, 1, 2][r.randrange(8) if k > 9 else r.randrange(5)]; i = sx(r.getrandbits(12), 12); b = t()
            at = high() | DATA | r.randrange([256, 0x1800][r.randrange(3) == 0]) & ~((1 << (f & 3)) - 1); other = b if r.randrange(4) == 0 else g()
            p += li(b, (at - i) & M) + [itype(i, b, f, other, 3) if k < 11 else stype(i, other, b, f & 3)]
            i = r.randrange(-2048, -8) & ~((1 << (f & 3)) - 1); p.append(itype(i, 0, f, g(), 3) if r.randrange(2) else stype(i, g(), 0, f & 3))   # and with x0 as the base
        elif k == 13: p += [btype(8, *pair(), kind()), junk()]
        elif k == 14:
            c = t()
            far = lambda: jal(8 + 0x4000 * r.randrange(-64, 64) & 0x1fffff, g())                                     # the same word, for the memory repeats
            p += [[far(), junk()], [far(), far(), jal(-4 & 0x1fffff, g())],                                          # forward; and back
                  [itype(r.randrange(1, 4), 0, 0, c, 0x13), itype(-1, c, 0, c, 0x13), btype(-4 & 0x1fff, 0, c, 1)],  # a loop
                  [far(), far(), btype(-4 & 0x1fff, *pair(), kind())]][r.randrange(4)]                                   # any branch, back
        elif 4 * len(p) < 2000 and r.randrange(2): p += [itype(4 * len(p) + 8 + r.randrange(2), 0, 0, g(), 0x67), junk()]                          # jalr with x0 as the base
        else: b = t(); i = sx(r.getrandbits(12), 12); p += li(b, ((high() | 4 * len(p) + 16) + r.randrange(2) - i) & M) + [itype(i, b, 0, g(), 0x67), junk()]
    p += [stype(4 * x, x, 0, 2) for x in range(1, 32)] + li(31, END) + [stype(0, 0, 31, 2), jal(0, 0)]
    assert 4 * len(p) < DATA
    return p + [0] * (DATA // 4 - len(p)) + [r.getrandbits(32) for _ in range(64)] + [0] * (4096 - DATA // 4 - 64)

# ---- the interpreter: the transfers (fetch or not, address, strobes, data under the strobes), and for each fetch the name and the price of its word
ALU = "add sll slt sltu xor srl or and".split()
def interpret(m):
    m = list(m); x = [0] * 32; pc = 0; T = []; names = []; prices = []
    while True:
        w = m[pc >> 2 & 4095]; T.append((1, pc, 0, 0)); o = w & 127; d = w >> 7 & 31; f = w >> 12 & 7; a = x[w >> 15 & 31]; b = x[w >> 20 & 31]
        im = sx(w >> 20, 12); nx = pc + 4; v = None; price = 12; alt = w >> 30 & 1
        if o == 0x37: name = "lui"; v = w & 0xfffff000
        elif o == 0x17: name = "auipc"; v = pc + (w & 0xfffff000)
        elif o == 0x6f: name = "jal"; v = nx; nx = pc + sx((w >> 31) << 20 | (w >> 12 & 255) << 12 | (w >> 20 & 1) << 11 | (w >> 21 & 1023) << 1, 21)
        elif o == 0x67: name = "jalr"; v = nx; nx = (a + im) & ~1
        elif o == 0x63:
            name = ["beq", "bne", "", "", "blt", "bge", "bltu", "bgeu"][f]
            if [a == b, a != b, 0, 0, sx(a, 32) < sx(b, 32), sx(a, 32) >= sx(b, 32), a < b, a >= b][f]:
                nx = pc + sx((w >> 31) << 12 | (w >> 7 & 1) << 11 | (w >> 25 & 63) << 5 | (w >> 8 & 15) << 1, 13)
        elif o == 3:
            name = ["lb", "lh", "lw", "", "lbu", "lhu"][f]; e = (a + im) & M; T.append((0, e & ~3, 0, 0)); price = 52
            y = m[e >> 2 & 4095] >> 8 * (e & 3); v = [sx(y, 8), sx(y, 16), y, 0, y & 255, y & 65535][f]
        elif o == 0x23:
            name = ["sb", "sh", "sw"][f]; e = (a + sx((w >> 25) << 5 | d, 12)) & M; n = 1 << f; price = 20 if f == 2 else 36
            k = ((1 << 8 * n) - 1) << 8 * (e & 3); y = b << 8 * (e & 3) & k; T.append((0, e & ~3, ((1 << n) - 1) << (e & 3), y))
            m[e >> 2 & 4095] = m[e >> 2 & 4095] & ~k | y
            if e == END: names.append(name); return T, names, prices
        else:
            assert o in (0x13, 0x33); r = o == 0x33; y = b if r else im & M; s = y & 31; sub = alt and r and f == 0; sra = alt and f == 5
            name = "sub" if sub else ("sra" if sra else ALU[f]) + ("" if r else "i"); price = 52 if sra else 12
            v = [a - y if sub else a + y, a << s, sx(a, 32) < sx(y, 32), a < y, a ^ y, (sx(a, 32) if sra else a) >> s, a | y, a & y][f]
        if v is not None and d: x[d] = int(v) & M
        names.append(name); prices.append(price); pc = nx & M

# ---- one run, and a line of the report
class Blind(Exception): pass
def sh(*c):
    r = subprocess.run([str(x) for x in c], capture_output=True, text=True, timeout=600)
    if r.returncode or r.stderr: raise Blind("%s ended with %d: %s" % (c[0], r.returncode, (r.stderr or r.stdout)[:300]))
    return r.stdout
def loops(ins, we, y):
    """`Req.loops` of Refine/HostPortClocks.lean: the turns of eight clocks that a request costs if its answer comes in the y-th clock that it stands"""
    if ins or we not in (0, 15): return (y + 4) // 8
    return max(y - 3, 0) // 8 if we == 0 else 0 if y < 4 else 1 + y // 8
def run(vvp, prog, late=0, sof=-1, waits=0):
    """None if the chip and its host do what the interpreter does; else what they do first that it does not"""
    T, _, prices = prog["ran"]
    # vvp prints X or Z for a digit of which only some bits are unknown
    out = [l.replace("X", "x").replace("Z", "z").split() for l in sh("vvp", "-n", vvp, "+f=%s" % prog["file"], "+late=%d" % late, "+sof=%d" % sof, "+waits=%d" % waits, "+seed=%d" % (prog["seed"] + 1),
                                 "+max=%d" % (sum(prices) + 10 * waits * len(T) + 200)).splitlines()]
    if not out or out[-1][0] != "E" or any(l[0] != "T" for l in out[:-1]): raise Blind("vvp printed something else: %s" % out[-1:])
    at = []; cost = []
    for k, (_, n, ins, a, ws, wd, end) in enumerate(out[:-1]):
        if any(c in "xz" for c in ins + a + ws) or k >= len(T): return "transfer %d is %s %s %s" % (k, ins, a, ws)
        st = int(ws, 16); keep = sum(255 << 8 * i for i in range(4) if st >> i & 1)
        if any(c in "xz" for i in range(4) if st >> i & 1 for c in wd[6 - 2 * i:8 - 2 * i]): return "transfer %d stores %s" % (k, wd)
        got = (int(ins), int(a, 16), st, int(wd.replace("x", "0").replace("z", "0"), 16) & keep)
        if got != T[k]: return "transfer %d is %s, not %s" % (k, "%d %08x %x %08x" % got, "%d %08x %x %08x" % T[k])
        if got[0]: at.append(int(n)); cost.append(prices[len(cost)] if len(cost) < len(prices) else 0)
        cost[-1] += 8 * loops(got[0], st, int(end) - int(n) + 1)
    if len(out) - 1 != len(T): return "%d transfers of %d, then none" % (len(out) - 1, len(T))
    if out[-1][2] != "0": return "a request that did not stand until its answer, or one that is neither 0 nor 1"
    for k, (a, b, c) in enumerate(zip(at, at[1:], cost)):
        if b - a != c: return "instruction %d takes %d clocks, not %d" % (k, b - a, c)
def main(gates):
    src = W / "src"; src.mkdir(); cells = []; words = []
    if gates:
        sha, url = NETLIST.split(); own = os.environ.get("NETLIST")
        text = pathlib.Path(own).read_bytes() if own else urllib.request.urlopen(url, timeout=60).read()
        if hashlib.sha256(text).hexdigest() != sha: raise Blind("the netlist is not sha256 " + sha)
        (src / "netlist.v").write_bytes(text)
        pdk = [pathlib.Path(os.environ["PDK"])] if os.environ.get("PDK") else sorted(pathlib.Path.home().glob(CELLS))
        if not pdk: raise Blind("no Verilog of the cells: " + CELLS)
        cells = [pdk[0] / l.split()[1] for l in CELL_PINS.splitlines()]
        for l, f in zip(CELL_PINS.splitlines(), cells):
            if hashlib.sha256(f.read_bytes()).hexdigest() != l.split()[0]: raise Blind("%s is not sha256 %s" % (f, l.split()[0]))
        words = ["-DGATES", "-DFUNCTIONAL", "-DUSE_POWER_PINS", "-DUNIT_DELAY=#1"]
    for line in [] if gates else PINS.splitlines():
        blob, path = line.split()
        if os.environ.get("CHIP"): text = subprocess.run(["git", "-C", os.environ["CHIP"], "show", COMMIT + ":" + path], capture_output=True, check=True).stdout
        else: text = urllib.request.urlopen(RAW + COMMIT + "/" + path, timeout=60).read()
        if hashlib.sha1(b"blob %d\0" % len(text) + text).hexdigest() != blob: raise Blind("%s is not blob %s" % (path, blob))
        (src / pathlib.Path(path).name).write_bytes(text)
    (src / HOST.name).write_bytes(HOST.read_bytes())
    def build(name, fault=None):
        d = W / name; d.mkdir(); files = []
        for f in sorted(src.iterdir()):
            text = f.read_text(encoding="utf-8")
            if fault and fault[0] == f.name:
                if text.count(fault[1]) != 1: raise Blind("%s: the text to change stands %d times in %s" % (fault[1], text.count(fault[1]), f.name))
                text = text.replace(fault[1], fault[2])
            (d / f.name).write_text(text, encoding="utf-8"); files.append(d / f.name)
        sh("iverilog", "-g2012", *words, "-s", "tb", "-o", d / "tb.vvp", HERE / "tb_host_port.v", *files, *cells); return d / "tb.vvp"
    progs = []
    for seed in range(30 if gates else 60):
        m = program(seed); f = W / ("%d.hex" % seed); f.write_text("\n".join("%08x" % w for w in m)); progs.append({"seed": seed, "file": f, "ran": interpret(m)})
    c = collections.Counter(n for p in progs for n in p["ran"][1]); least = min(c, key=c.get)
    print("%d programs, %d instructions run, %d kinds, each at least %d times (%s)" % (len(progs), sum(c.values()), len(c), c[least], least)); good = len(c) == 37
    P = "rv32i_port.v"
    FAULTS = [("the host does no instruction itself: the chip's own errors show", P, "mode <= own ? PK1 : GIVE", "mode <= GIVE"),
              ("lb without its sign", P, "{24{sign & byt[7]}}", "{24{1'b0}}"), ("the wrong half of a word is loaded", P, "x[1] ? mem_rdata[31:16]", "!x[1] ? mem_rdata[31:16]"),
              ("sra without its sign", P, "sx >>> by", "sx >> by"), ("the wrong half of a word is stored", P, "{{2{x[1]}}, {2{~x[1]}}}", "{{2{~x[1]}}, {2{x[1]}}}"),
              ("sb on the lowest lane alone", P, "4'b0001 << x[1:0]", "4'b0001"), ("an offset without its sign", P, "{{20{imm[11]}}, imm}", "{20'd0, imm}"),
              ("a store with a load's offset", P, "store ? d[11:7] : d[24:20]", "d[24:20]"), ("an address of 14 bits", P, "{x[31:2], 2'b00}", "{18'd0, x[13:2], 2'b00}"),
              ("a load that may ask twice", P, "mode == PK2 && t == 2'd0", "mode == PK2 && t <= 2'd1"), ("a word is stored, and the next fetch does not wait", P, "LOOK:  if (req) mode <= BACK;", "LOOK:  if (1'b0) mode <= BACK;", 25),
              ("a wait of more than one loop has no end", P, "AGAIN: mode <= BACK;", "AGAIN: mode <= AGAIN;", 25),
              ("a load asks one clock late", P, "mode == PK2 && t == 2'd0", "mode == PK2 && t == 2'd1", 25), ("a load asks two clocks late", P, "mode == PK2 && t == 2'd0", "mode == PK2 && t == 2'd2", 25),
              ("a load or a small store with x0 as its base takes x1", P, "{7'h00, d[19:15], 20'h02023}", "{7'h00, (!shift && d[19:15] == 5'd0 ? 5'd1 : d[19:15]), 20'h02023}"),
              ("no branch but bne goes back", P, "GIVE:    word = d;", "GIVE:    word = d[6:0] == 7'h63 && d[14:12] != 3'd1 && d[31] ? 32'h00000013 : d;"),
              ("the request is not held low in reset", P, "mem_valid = rst_n && req", "mem_valid = req"),
              ("the host takes `ready` for an answer while it asks nothing", P, "req && mem_ready", "mem_ready"),
              ("an address whose bits 13 to 8 are fixed", P, "{x[31:2], 2'b00}", "{x[31:14], 6'b100000, x[7:2], 2'b00}"),
              ("a zero byte is stored as an unknown one", P, "assign mem_wdata = d;", "assign mem_wdata = {d[31:8], d[7:0] == 8'd0 ? 8'hxx : d[7:0]};", 2, " stores "),
              ("the chip's branch takes bit 30 for bit 31", "core32.v", "{{19{instr[31]}}, instr[31], instr[7]", "{{19{instr[31]}}, instr[30], instr[7]"),
              ("the chip's jal takes bit 30 for bit 31", "core32.v", "{{11{instr[31]}}, instr[31], instr[19:12]", "{{11{instr[31]}}, instr[30], instr[19:12]"),
              ("the chip's jal takes bit 19 for bit 20", "core32.v", "instr[19:12], instr[20], instr[30:21]", "instr[19:12], instr[19], instr[30:21]"),
              ("the chip adds where it should subtract", "core32.v", "rf1 - b_op", "rf1 + b_op"), ("the chip's jalr keeps bit 0", "core32.v", "(rf1 + imm) & ~32'd1", "(rf1 + imm)")]
    ok = build("ok"); some = progs[:12]
    parts = [("no wait, and each instruction takes its price in clocks", "all", ok, progs, {}), ("0 to 2 waits, and the same prices", "all", ok, progs, {"waits": 2}), ("0 to 25 waits, and the prices with the turns lost", "all", ok, progs, {"waits": 25})]
    parts += [("the host leaves reset %d clock%s %s the chip" % (abs(k), "s" * (abs(k) > 1), "after" if k > 0 else "before"), "none", ok, some, {"late": k}) for k in (-3, -2, -1, 1, 2, 3)]
    parts += [("one clock of `sof`, clock %d" % k, "none", ok, some, {"sof": k}) for k in (40, 41, 42)]
    parts += [] if gates else [("fault: " + f[0], (f[5:] or ("not all",))[0], build("f%d" % i, f[1:4]), some, {"waits": (f[4:] or (2,))[0]}) for i, f in enumerate(FAULTS)]
    if gates:
        nand = "sky130_fd_sc_hd__nand2_2 %s ("; nor = "sky130_fd_sc_hd__nor2_2 %s ("
        parts = [("the netlist, 0 to 2 waits, and each instruction takes its price in clocks", "all", ok, progs, {"waits": 2}),
                 ("the host leaves reset 1 clock after the chip", "none", ok, progs[:2], {"late": 1}), ("one clock of `sof`, clock 41", "none", ok, progs[:2], {"sof": 41})]
        parts += [("fault: the gate %s is a NOR" % g, "not all", build(g, ("netlist.v", nand % g, nor % g)), progs[:2], {"waits": 2})
                  for g in "_06661_ _07956_ _08024_ _08256_ _08404_ _09046_".split()]
    with ThreadPoolExecutor(os.cpu_count() or 4) as e:
        jobs = [[e.submit(run, vvp, p, **k) for p in ps] for _, _, vvp, ps, k in parts]
        for (title, want, _, ps, _), js in zip(parts, jobs):
            bad = [j.result() for j in js]; n = bad.count(None); is_ok = {"all": n == len(ps), "none": n == 0, "not all": n < len(ps)}.get(want, any(want in b for b in bad if b)); good &= is_ok   # any other want: words that a finding must have
            print("%s %-82s agree %2d of %d, wanted: %s%s" % ("ok " if is_ok else "BAD", title, n, len(ps), want, next((" · " + b for b in bad if b), "")), flush=True)
    print("AS IT SHOULD BE" if good else "NOT AS IT SHOULD BE"); return 0 if good else 1
if __name__ == "__main__":
    sys.stdout.reconfigure(errors="backslashreplace"); rc = 2
    try:
        if sys.argv[1:] not in ([], ["gates"]): raise Blind("usage: bench.py [gates]")
        with tempfile.TemporaryDirectory() as d: W = pathlib.Path(d); rc = main(len(sys.argv) > 1)
    except (Blind, OSError, subprocess.SubprocessError, AssertionError, UnicodeError) as e: print("COULD NOT LOOK: %s: %s" % (type(e).__name__, e)); rc = 2
    sys.exit(rc)
