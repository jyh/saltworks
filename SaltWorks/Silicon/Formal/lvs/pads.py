#!/usr/bin/env python3
"""From the pads of the shuttle's chip to our tile and back, by the chip's own netlists.

shuttle.py finds the 43 pins of the tile wired to one place of one multiplexer, and believes the multiplexer's labels. This is what lies behind them: Tiny
Tapeout's netlists of the whole chip, of its multiplexer (28 times in it) and of its controller, from the release that went to the foundry.
HOW: the chip is put together from the three netlists, down to the cells. A host resets the controller by its three pads and gives pulses; each step of the
counter is worked out flip-flop by flip-flop. Then each net that a question asks for, and each net behind it, has a value: 0, 1, a pad, an output of a tile, or
the inverse of one of these. An output that is none of them, a net with no source that is on, and a net with two are faults; a pad, a tie
and a supply are sources as a cell is. No solver is needed, because with the address given every choice is made.
What each cell computes is read from the liberty file, and held against its transistors in the library's SPICE as in cells.py.
COUNT: after k pulses, for each k from 0 to 1023, a tile is on if and only if k is its address in the shuttle's index; that is asked of all 242 projects. Without
`ctrl_ena` none is on, and the counter counts the same with it and without. The next state of a flip-flop of the counter hangs on no other, so no two race.
IN, OUT: at our address each input of the tile is its pad, and each output pad is the tile's output, by the pinout in the multiplexer's document.
PADS: each of these pads is set to be an input, an output or both, as the document says, and a pad with both ways is driven when the tile's `uio_oe` is 1.
OTHERS: every other tile gets `ena` 0, zeros on all its inputs, and its supply is off if it has a switch. No analog switch is on.
SUPPLY: the switch of our tile's supply is on, and all cells of the multiplexer and the controller are on the supply that has no switch.
CONTROLS: seventeen faults in the netlists, and each transistor of each kind of cell of the other type or always on; each must be refused, by its own question.

usage: pads.py      PDK: the folder sky130A of open_pdks 8afc8346. FILES: a folder that has the five files; without it they are fetched, by parts of the archives.
Each is held to its hash. About 20 seconds. exit 0: as it should be · 1: something came out otherwise · 2: it could not look
WHAT IT IS NOT: a check that the chip is drawn as these netlists say (macros.py and frame.py look at that), nor of time, of the pads' own cells or of the made part."""
import collections, copy, io, itertools, json, os, pathlib, re, sys, urllib.request, zipfile
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import cells
from cells import Blind, HD
TILE = "tt_um_saltworks_ndf_c32"; REL = "https://github.com/TinyTapeout/tinytapeout-sky-26c/releases/download/tapeout-ci2609/"
DOC = "https://raw.githubusercontent.com/TinyTapeout/tt-multiplexer/8fbe6cd3ebc3808a4cb3d589d1a2728c46a7054c/docs/INFO.md"          # the version that the shuttle's repository names
FILES = {"top.v": (REL + "chipfoundry_submission.zip", "verilog/gl/openframe_project_wrapper.v", "dc20e4f111bfcc9a11a30d15504c280a235002dae78b79f1f9a4b7159dcc6ee2"),
         "index.json": (REL + "chipfoundry_submission.zip", "shuttle_index.json", "a08b647856ee5aa5038279615a09b2f7ab124951c1cae0116c056ae7bb3999a5"),
         "tt_mux.v": (REL + "macros.zip", "ol2/tt_top/verilog/tt_mux.v", "15a7bfa22c69227c13b81bd6e2c63ba0f47172f87e51751303eb5c0d2c5e2743"), "tt_ctrl.v": (REL + "macros.zip", "ol2/tt_top/verilog/tt_ctrl.v", "3e3d84de31340632790fe18e98e07d0bd6381ed9d6d8f41c9935fbc85de39f0b"), "INFO.md": (DOC, None, "212e681556f0a6b21772f78af4bfa44802fddf744fbb61e6a9ebf37ba53a7441")}
class Fault(Exception): pass
class Remote(io.RawIOBase):
    """a file at the forge, read by parts: the two archives have 460 MB, and four files of 6 MB are wanted"""
    def __init__(self, url):
        with urllib.request.urlopen(urllib.request.Request(url, headers={"Range": "bytes=0-0"}), timeout=60) as r: self.url, self.size, self.at = r.geturl(), int(r.headers["Content-Range"].split("/")[1]), 0
    def seekable(self): return True
    def readable(self): return True
    def tell(self): return self.at
    def seek(self, to, whence=0): self.at = (0, self.at, self.size)[whence] + to; return self.at
    def readinto(self, b):
        n = min(len(b), self.size - self.at)
        if n <= 0: return 0
        with urllib.request.urlopen(urllib.request.Request(self.url, headers={"Range": "bytes=%d-%d" % (self.at, self.at + n - 1)}), timeout=60) as r: data = r.read()
        b[:len(data)] = data; self.at += len(data); return len(data)
def fetch(name):
    url, member, sha = FILES[name]; d = os.environ.get("FILES")
    if d: data = (pathlib.Path(d) / name).read_bytes()
    elif member: data = zipfile.ZipFile(io.BufferedReader(Remote(url), 1 << 20)).read(member)
    else: data = urllib.request.urlopen(url, timeout=60).read()
    return cells.held(data, sha, name)
# --- the netlists
TOKEN = re.compile(r"\\\S+|[A-Za-z_$][\w$]*(?:\[\d+\])?|\[\d+:\d+\]|[(){},.;=]|\S")
def parse(text):
    """a module of a netlist: its widths, its instances (kind, name, {pin: nets, the lowest bit first}), its assigns and the nets that come from outside; a name with a backslash keeps it"""
    t = [x for x in TOKEN.findall(re.sub(r"//[^\n]*|\(\*.*?\*\)", "", text))]; i = t.index(";") + 1; width, insts, same, outside = {}, [], [], []
    if t[0] != "module" or t[-1] != "endmodule" or t.count("module") != 1: raise Blind("not one module")
    def nets(i):
        """the nets at t[i], and the place after them"""
        if t[i] == "{":
            out = []
            while t[i] != "}": n, i = nets(i + 1); out = n + out
            return out, i + 1
        if t[i] == ")": return [], i
        if not re.match(r"[\\A-Za-z_]", t[i]): raise Blind("what is %s?" % t[i:i + 4])
        return (["%s[%d]" % (t[i], k) for k in range(width[t[i]])] if width.get(t[i]) else [t[i]]), i + 1
    while t[i] != "endmodule":
        end = t.index(";", i)
        if t[i] in ("input", "output", "inout", "wire"):
            m = re.fullmatch(r"\[(\d+):0\]", t[i + 1])
            if m: width[t[i + 2]] = int(m[1]) + 1
            elif end != i + 2: raise Blind("what is %s?" % t[i:end])
            if t[i] in ("input", "inout"): outside += nets(end - 1)[0]
        elif t[i] == "assign":
            a, j = nets(i + 1); b, k = nets(j + 1)
            if t[j] != "=" or k != end or len(a) != len(b): raise Blind("what is %s?" % t[i:end])
            same += zip(a, b)
        else:
            pins, j = {}, i + 3
            if t[i + 2] != "(" or t[end - 1] != ")": raise Blind("what is %s?" % t[i:i + 6])
            while j < end - 1:
                if t[j] != "." or t[j + 2] != "(": raise Blind("what is %s?" % t[j:j + 6])
                pins[t[j + 1]], k = nets(j + 3)
                if t[k] != ")": raise Blind("what is %s?" % t[j:k + 2])
                j = k + 1 + (t[k + 1] == ",")
            insts.append((t[i], t[i + 1], pins))
        i = end + 1
    return width, insts, same, outside
def function(lib, kind):
    """what a kind of cell computes: its inputs, and for each output the table of its values"""
    fun, ins, ff = lib[kind]
    return ins, {o: {v: cells.value(f, dict(zip(ins, v))) for v in itertools.product((0, 1), repeat=len(ins))} for o, f in fun.items()} if not ff else None
def digest(module, lib):
    """a macro, ready to be put in: only the cells that compute something, and the supplies of all of them"""
    width, insts, same, _ = module; rails = collections.Counter((p["VPWR"][0], p["VGND"][0]) for _, _, p in insts)
    return width, [(k, n, {p: ns[0] for p, ns in ps.items() if ns}) for k, n, ps in insts if lib.get(k, [0])[0]], same, rails
class Chip:
    def __init__(self, mods, lib):
        self.up, self.lib, self.fun, self.state, self.pads, self.memo, self.rails = {}, lib, {}, {}, {}, {}, collections.Counter()
        self.drive, self.flops, self.tiles, self.switches, self.analog = collections.defaultdict(list), [], {}, [], []
        _, insts, same, outside = mods["top"]; macros = [(n, p, mods[k]) for k, n, p in insts if k in ("tt_mux", "tt_ctrl")]
        for a, b in same: self.join(a, b)
        for name, pins, (width, _, own, _) in macros:
            for p, ns in pins.items():
                mine = ["%s[%d]" % (p, k) for k in range(width[p])] if p in width else [p]
                if len(mine) != len(ns): raise Blind("%s: %d nets at %s" % (name, len(ns), p))
                for a, b in zip(mine, ns): self.join(name + "/" + a, b)
            for a, b in own: self.join(name + "/" + a, name + "/" + b)
        for name, _, (_, logic, _, rails) in macros:
            for pair, k in rails.items(): self.rails[tuple(self.net(name + "/" + n) for n in pair)] += k
            for kind, inst, ps in logic:
                cell = (kind, name + "/" + inst, {p: name + "/" + n for p, n in ps.items()})
                if self.lib[kind][2]: self.flops.append(cell)
                for o in self.lib[kind][0]:
                    if o in ps: self.drive[self.net(cell[2][o])].append((kind, o, cell))
        for kind, name, pins in insts:
            if kind.startswith("tt_um_"):
                if kind in self.tiles: raise Blind("two of %s" % kind)
                self.tiles[kind] = pins
                for p in ("uo_out", "uio_out", "uio_oe", "ua"):
                    for i, n in enumerate(pins.get(p, ())): self.drive[self.net(n)].append(("tile", "%s of %s, bit %d" % (p, kind, i), None))
            elif kind.startswith("tt_pg_"): self.switches.append(pins)
            elif kind.startswith("tt_asw_"): self.analog.append(pins)
            elif not kind.startswith(("tt_logo_", "tt_mux", "tt_ctrl")): raise Blind("what is %s?" % kind)
            for p in {"GPWR", "GAPWR", "mod", "bus"} & set(pins if kind.startswith(("tt_pg_", "tt_asw_")) else ()): self.drive[self.net(pins[p][0])].append(("switch", name, None))
        for n in outside: self.drive[self.net(n)].append(("outside", n, None))
    def net(self, n):
        root = n
        while root in self.up: root = self.up[root]
        while n != root: self.up[n], n = root, self.up[n]
        return root
    def join(self, a, b):
        a, b = self.net(a), self.net(b)
        if a != b: self.up[a] = b
    def at(self, n):
        """the value of a net: 0, 1 or (name, is it inverted)"""
        n = self.net(n); v = self.memo.get(n)
        if v is None: self.memo[n] = "open"; v = self.memo[n] = self.work(n)
        if v == "open": raise Fault("the net %s hangs on itself" % n)
        return v
    def work(self, n):
        on = []
        for kind, o, cell in self.drive.get(n, ()):
            if kind.startswith(HD + "ebufn_"):
                off = self.at(cell[2]["TE_B"])
                if off not in (0, 1): raise Fault("%s: whether it is on hangs on %s" % (cell[1], off))
                if off: continue
            on.append((kind, o, cell))
        if len(on) != 1: raise Fault("%d sources are on at %s%s" % (len(on), n, "".join(", " + (cell[1] if cell else o) for _, o, cell in on)))
        kind, o, cell = on[0]
        if kind in ("outside", "switch"):
            m = re.fullmatch(r"gpio_(in|loopback_one|loopback_zero)\[(\d+)\]", o)
            if not m: raise Fault("%s hangs on %s, and that is no signal" % (n, o))
            return {"loopback_one": 1, "loopback_zero": 0}[m[1]] if m[1] != "in" else self.pads.get(int(m[2]), ("pad " + m[2], False))
        if kind == "tile": return (o, False)
        if self.lib[kind][2]: return self.state[cell[1]] if o == "Q" else 1 - self.state[cell[1]]
        if kind not in self.fun: self.fun[kind] = function(self.lib, kind)
        ins, table = self.fun[kind]; vs = tuple(self.at(cell[2][p]) for p in ins)
        if vs in table[o]: return table[o][vs]               # all inputs are 0 or 1
        names = sorted({v[0] for v in vs if v not in (0, 1)}); rows = list(itertools.product((0, 1), repeat=len(names)))
        got = [table[o][tuple(v if v in (0, 1) else r[names.index(v[0])] ^ v[1] for v in vs)] for r in rows]
        if len(set(got)) == 1: return got[0]
        for i, x in enumerate(names):
            if len({g ^ r[i] for g, r in zip(got, rows)}) == 1: return (x, got[0] != rows[0][i])
        raise Fault("%s mixes %s" % (cell[1], names))
    def behind(self, n, seen):
        """adds the cells that the net hangs on, back to the flip-flops"""
        for kind, _, cell in self.drive.get(self.net(n), ()):
            if cell and cell[1] not in seen:
                seen.add(cell[1])
                for p in () if self.lib[kind][2] else self.lib[kind][1]: self.behind(cell[2][p], seen)
        return seen
    def clocks(self): return {n: self.at(p["CLK"]) for _, n, p in self.flops}
    def host(self, **pads):
        """the host puts these values on the controller's pads; then flip-flop after flip-flop, until no clock rises any more"""
        before = self.clocks() if self.state else None; self.pads.update({PIN[p]: v for p, v in pads.items()}); self.memo = {}
        if not self.state:
            if any(self.at(p["RESET_B"]) != 0 for _, _, p in self.flops): raise Fault("the reset does not reach every flip-flop of the counter")
            self.state = {n: 0 for _, n, _ in self.flops}; self.memo = {}; before = self.clocks()
        for _ in range(99):
            now = self.clocks(); reset = {n: self.at(p["RESET_B"]) for _, n, p in self.flops}
            if not {*now.values(), *reset.values()} <= {0, 1}: raise Fault("a clock or a reset of the counter is not known")
            new = {n: self.at(p["D"]) if reset[n] else 0 for _, n, p in self.flops if not reset[n] or (before[n], now[n]) == (0, 1)}; before = now
            if all(self.state[n] == v for n, v in new.items()): return
            self.state.update(new); self.memo = {}
        raise Fault("the counter does not come to rest")
    def pulse(self): self.host(ctrl_sel_inc=1); self.host(ctrl_sel_inc=0)
    def select(self, k):
        self.state = {}; self.host(ctrl_ena=0, ctrl_sel_inc=0, ctrl_sel_rst_n=0); self.host(ctrl_sel_rst_n=1)
        for _ in range(k): self.pulse()
        self.host(ctrl_ena=1)
# --- the questions
PIN, ROLE, INDEX, ADDRESS = {}, {}, {}, None
def pinout(text):
    """signal -> pad and signal -> what it is for, from the table for this kind of chip in the document"""
    part = text[text.index("### SKY130 Open Frame chips"):]; part = part[:part.index("\n###", 5)]
    rows = re.findall(r"^\|[^|]*\| *(\d+) *\| *(Input|Output|Bidirectional|Mux Control) *\| *([\w\[\]]+)[^|]*\|", part, re.M)
    if len(rows) != 29 or len({r[0] for r in rows}) != 29 or len({r[2] for r in rows}) != 29: raise Blind("the pinout has %d rows" % len(rows))
    return {s: int(p) for p, _, s in rows}, {s: r for _, r, s in rows}
def same(c, net, want, what):
    v = c.at(net)
    if v != want: raise Fault("%s: %s, and it should be %s" % (what, v, want))
def user(kind): return [(s, int(m[1])) for s in PIN for m in [re.fullmatch(kind + r"\[(\d)\]", s)] if m]
def count(c):
    if {*c.tiles} != {*INDEX}: raise Fault("the index and the chip name other projects: %s" % ({*c.tiles} ^ {*INDEX}))
    for _, n, p in c.flops:
        more = c.behind(p["D"], set()) & {m for _, m, _ in c.flops} - {n}
        if more: raise Fault("the next state of %s hangs on %s" % (n, sorted(more)))
    c.select(0); on = collections.defaultdict(list)
    for k in range(1024):
        c.host(ctrl_ena=0)
        for kind, t in c.tiles.items(): same(c, t["ena"][0], 0, "ena of %s without ctrl_ena, after %d pulses" % (kind, k))
        here = c.state; c.state = dict(here); c.pulse(); then, c.state, c.memo = c.state, here, {}; c.host(ctrl_ena=1)
        for kind, t in c.tiles.items():
            if c.at(t["ena"][0]) != 0: on[kind].append(k)
        c.pulse()
        if c.state != then: raise Fault("after %d pulses the counter goes on otherwise without ctrl_ena" % k)
    for kind, k in INDEX.items():
        if on[kind] != [k]: raise Fault("%s is on after %s pulses, and its address in the index is %d" % (kind, on[kind], k))
    return "from 0 to 1023 pulses, each of the %d projects is on at its own address and at no other, ours at %d; without ctrl_ena none is" % (len(INDEX), ADDRESS)
def inputs(c):
    c.select(ADDRESS); t = c.tiles[TILE]
    for want, net, what in [(PIN["u_clk"], t["clk"][0], "clk"), (PIN["u_rst_n"], t["rst_n"][0], "rst_n")] + [(PIN[s], t[p][i], "%s[%d]" % (p, i)) for k, p in (("ui", "ui_in"), ("uio", "uio_in")) for s, i in user(k)]:
        same(c, net, ("pad %d" % want, False), what)
    same(c, t["ena"][0], 1, "ena"); return "18 inputs, each its own pad and not inverted; ena is 1"
def outputs(c):
    c.select(ADDRESS)
    for k, p in (("uo", "uo_out"), ("uio", "uio_out")):
        for s, i in user(k): same(c, "gpio_out[%d]" % PIN[s], ("%s of %s, bit %d" % (p, TILE, i), False), "pad %d" % PIN[s])
    return "16 pads, each its own output of the tile and not inverted; one driver is on at each net between"
def pads(c):
    c.select(ADDRESS); bits = dict.fromkeys("holdover analog_en analog_sel analog_pol slow_sel vtrip_sel ib_mode_sel".split(), 0)
    for s, k in PIN.items():
        way = {"Output": (0, 1, 1, 1, 0), "Bidirectional": (("uio_oe of %s, bit %s" % (TILE, s[-2]), True), 0, 1, 1, 0)}.get(ROLE[s], (1, 0, 0, 0, 1))
        for p, want in [*zip(("oeb", "inp_dis", "dm2", "dm1", "dm0"), way), *bits.items()]: same(c, "gpio_%s[%d]" % (p, k), want, "%s of pad %d, %s" % (p, k, s))
    return "29 pads with 12 settings each; the output of a pad with both ways is on when uio_oe is 1"
def gated(c, net):
    """the switches of this supply; it may have no other source beside them"""
    sw = [s for s in c.switches if c.net(s.get("GPWR", s.get("GAPWR"))[0]) == c.net(net)]; all_ = [o for _, o, _ in c.drive.get(c.net(net), ())]
    if sw and len(all_) != len(sw): raise Fault("a switched supply has other sources too: %s" % all_[:4])
    return sw
def others(c):
    c.select(ADDRESS); ways = collections.Counter()
    for kind, t in c.tiles.items():
        if kind == TILE: continue
        for p in ("ena", "clk", "rst_n", "ui_in", "uio_in"):
            for n in t[p]: same(c, n, 0, "%s of %s" % (p, kind))
        for p in set(t) - {"VGND", "ena", "clk", "rst_n", "ui_in", "uio_in", "uo_out", "uio_out", "uio_oe", "ua"}:
            sw = gated(c, t[p][0]); ways[p, bool(sw)] += 1
            if len(sw) > 1: raise Fault("%d switches at %s of %s" % (len(sw), p, kind))
            for s in sw: same(c, s["ctrl"][0], 0, "the switch of " + kind)
    for a in c.analog: same(c, a["ctrl"][0], 0, "an analog switch")
    return "%d tiles, zeros at all their inputs; their supplies: %s; %d analog switches off" % (len(c.tiles) - 1, ", ".join("%d %s %s" % (n, p, "off" if g else "WITHOUT A SWITCH") for (p, g), n in sorted(ways.items())), len(c.analog))
def supply(c):
    c.select(ADDRESS); t = c.tiles[TILE]; sw = gated(c, t["VPWR"][0]); rails = (c.net("vccd1"), c.net("vssd1"))
    if len(sw) != 1: raise Fault("%d switches at the supply of the tile" % len(sw))
    if rails[0] == rails[1]: raise Fault("the supply and the ground are one net")
    same(c, sw[0]["ctrl"][0], 1, "the switch of the tile's supply")
    if (c.net(sw[0]["VPWR"][0]), c.net(t["VGND"][0])) != rails: raise Fault("the switch or the ground is on another net")
    if {*c.rails} != {rails}: raise Fault("cells on other supplies: %s" % dict(c.rails))
    return "one switch, and it is on; all %d cells of the multiplexers and the controller are on vccd and vssd" % sum(c.rails.values())
def three(pins, sw):
    """ebufn: with TE_B 0 the output is A; with TE_B 1 it takes the level that a wire outside gives it"""
    for a, b in itertools.product((0, 1), repeat=2):
        given = {cells.PWR: 1, cells.GND: 0, "A": a, "TE_B": b}
        if not b and cells.settle(sw, given, {}).get("Z") != a: return "Z is not A at A %d" % a
        for x in (0, 1):
            if b and cells.settle(sw + [("r", cells.PWR, "Z", "wire")], {**given, "wire": x}, {})["Z"] != x: return "Z does not leave the wire alone at A %d" % a
    return ""
def flop(pins, sw):
    """dfrbp: as dfxtp in cells.py, with Q_N the inverse of Q, and Q is 0 as long as RESET_B is 0"""
    rails = {cells.PWR: 1, cells.GND: 0}; names = ("CLK", "D", "RESET_B"); alone = {}
    for clk in (0, 1): alone[clk] = cells.settle(sw, {**rails, "CLK": clk, "D": None, "RESET_B": None}, {})
    mine = {n for n in alone[0] if alone[0][n] is not None and alone[1][n] == 1 - alone[0][n]}; seen, todo = set(), []
    for x in itertools.product((0, 1), repeat=3): v = cells.settle(sw, {**rails, **dict(zip(names, x))}, {}); todo.append((v, None if x[2] else 0))
    while todo:
        v, q = todo.pop(); key = (tuple(sorted(v.items(), key=str)), q)
        if key in seen: continue
        seen.add(key)
        if q is not None and (v["Q"], v["Q_N"]) != (q, 1 - q): return "Q is %s and Q_N is %s, and Q should be %d, with %s" % (v["Q"], v["Q_N"], q, {n: v[n] for n in names})
        for n in names:
            new = {m: v[m] ^ (m == n) for m in names}; want = 0 if not new["RESET_B"] else v["D"] if n == "CLK" and new["CLK"] else q
            todo.append((cells.settle(sw, {**rails, **new}, {**v, **{m: alone[new["CLK"]][m] for m in mine}} if n == "CLK" else v), want))
    return "" if {q for _, q in seen} >= {0, 1} else "Q is never 1"
def kind(k, cell, lib):
    """"" if the transistors of this kind compute what the liberty file says, else the first place where they do not"""
    fun, ins, ff = lib
    if set(cell[0]) - {cells.PWR, cells.GND, "VPB", "VNB"} != {*ins, *fun}: return "other pins"
    if "ebufn_" in k: return three(*cell) if (fun, sorted(ins)) == ({"Z": "(A)"}, ["A", "TE_B"]) else "another function"
    if not ff: return cells.gate(*cell, fun, ins)
    want = ({"Q": "IQ", "Q_N": "IQ_N"}, ["CLK", "D", "RESET_B"], ("IQ,IQ_N", {"clear": "!RESET_B", "clocked_on": "CLK", "next_state": "D"}))
    return flop(*cell) if (fun, sorted(ins), ff) == want else "another flip-flop"
def kinds(lib, spice, used):
    todo = sorted(k for k in used if lib.get(k, [0])[0]); bad = {k: r for k in todo for r in [kind(k, spice[k], lib[k])] if r}; rest = sorted(set(used) - set(todo))
    if any(not re.match(HD + r"(fill|decap|tapvpwrvgnd|diode)_", k) for k in rest): raise Blind("no function for %s" % rest)
    if bad: raise Fault("; ".join("%s: %s" % x for x in bad.items()))
    return "%d kinds of cell in the multiplexer and the controller, with %d transistors; %d kinds more compute nothing" % (len(todo), sum(x[0] != "r" for k in todo for x in spice[k][1]), len(rest))
# --- the faults: each takes the three netlists as they were read and changes one thing
def pick(xs, what):
    xs = list(xs)
    if not xs: raise Blind("no place for the fault: " + what)
    return xs[0]
def tile(m): return pick((p for k, _, p in m["top"][1] if k == TILE), "the tile")
def driver(m, net, pin):
    """in the multiplexer: the cell with this net at this pin, over the assigns"""
    names = {net} | {b for a, b in m["tt_mux"][2] if a == net} | {a for a, b in m["tt_mux"][2] if b == net}
    return pick((p for _, _, p in m["tt_mux"][1] if p.get(pin) in names), net)
def ripple(m): f = [p for _, _, p in m["tt_ctrl"][1] if "Q_N" in p]; a, b = pick(((a, b) for a in f for b in f if a["Q_N"] == b["CLK"]), "the counter"); b["CLK"] = a["Q"]
def mux(m): return pick((p for k, _, p in m["top"][1] if k == "tt_mux" and tile(m)["ena"][0] in p["um_ena"]), "the multiplexer")
def strap(m): p = mux(m); p["addr"][1] = p["k_one"][0]
def halves(m):
    """the wires from the controller to the upper half of the chip and those to the lower one"""
    p = pick((p for k, _, p in m["top"][1] if k == "tt_ctrl"), "the controller")
    for w in ("iw", "ow"): p["spine_top_" + w], p["spine_bot_" + w] = p["spine_bot_" + w], p["spine_top_" + w]
def cross(m): u = tile(m)["ui_in"]; u[0], u[1] = u[1], u[0]
def choice(m): p = driver(m, "um_ow[%d]" % (24 * (ADDRESS % 16)), "A%d" % (ADDRESS % 4)); a, b = "A%d" % (ADDRESS % 4), "A%d" % (ADDRESS % 4 ^ 1); p[a], p[b] = p[b], p[a]
def drivers(m, on):
    """a wire that the four groups of a multiplexer share: a second driver is on when ours is, or ours is on when another is and so not for us"""
    ps = [p for k, _, p in m["tt_mux"][1] if "ebufn_" in k]; ours = driver(m, "um_ow[%d]" % (24 * (ADDRESS % 16)), "A%d" % (ADDRESS % 4))["X"]
    a = pick((p for p in ps if p["A"] == ours), "our group"); b = pick((p for p in ps if p["Z"] == a["Z"] and p["TE_B"] != a["TE_B"]), "another driver")
    (b if on else a)["TE_B"] = (a if on else b)["TE_B"]
def leak(m):
    u = mux(m)["um_iw"]; k = pick((u.index(p["clk"][0]) for k, _, p in m["top"][1] if k.startswith("tt_um_") and k != TILE and p["clk"][0] in u), "another tile"); p = driver(m, "um_iw[%d]" % k, "X")
    e = max("AB", key=lambda x: sum(p[x] in q.values() for _, _, q in m["tt_mux"][1])); p[e] = p["AB".replace(e, "")]
def way(m): i = pick((i for i, x in enumerate(m["top"][2]) if x[0] == "gpio_oeb[%d]" % PIN["uo[0]"]), "the pad"); m["top"][2][i] = (m["top"][2][i][0], "gpio_loopback_one[%d]" % PIN["uo[0]"])
def turn(m): p = pick((p for k, _, p in m["top"][1] if k == "tt_ctrl"), "the controller"); p["pad_uio_oex"][0], p["pad_uio_out"][0] = p["pad_uio_out"][0], p["pad_uio_oex"][0]
def neighbour(m):
    t = tile(m); own = pick((p for k, _, p in m["top"][1] if p.get("GPWR") == t["VPWR"]), "the switch"); own["ctrl"] = pick((p for k, _, p in m["top"][1] if "GPWR" in p and p is not own), "another switch")["ctrl"]
def short(a, b):
    """a wire more at the top, from one net to another; the first gives its name away, so that a look at the name of the net alone would see nothing"""
    return lambda m: m["top"][2].append((a(m), b(m)))
def pad(s): return lambda m: "gpio_in[%d]" % PIN[s]
def spare(m): return pick(("gpio_in[%d]" % k for k in range(44) if k not in PIN.values()), "a pad that the pinout does not have")
def race(m): f = [p for _, _, p in m["tt_ctrl"][1] if "Q_N" in p]; a, b = pick(((a, b) for a in f for b in f if a["Q_N"] == b["CLK"]), "the counter"); b["D"] = a["Q_N"]
def needs(m):
    own = m["tt_ctrl"][1]; f = [p for _, _, p in own if "Q_N" in p]; p = pick((p for p in f if p["CLK"] not in [q["Q_N"] for q in f]), "the first stage"); k = pick((k for k, _, _ in own if "__and2_" in k), "an AND")
    own.append((k, "gate", {"A": p["CLK"], "B": "ctrl_ena", "X": "gated"})); p["CLK"] = "gated"
FAULTS = [("a flip-flop of the counter has the clock of the wrong polarity", ripple, count), ("the multiplexer's number has one bit on the wrong tie", strap, count),
          ("the two halves of the chip are exchanged at the controller", halves, count),
          ("a flip-flop of the counter takes the state of another", race, count), ("the counter counts only while ctrl_ena is 1", needs, count),
          ("the wires to ui_in[0] and ui_in[1] are exchanged", cross, inputs), ("the pad of ui[0] and a pad that is not used are one wire", short(spare, pad("ui[0]")), inputs), ("the pad of ui[0] and a tie are one wire", short(lambda m: "gpio_loopback_one[0]", pad("ui[0]")), inputs), ("a 4-way choice takes another place for ours", choice, outputs),
          ("two drivers are on at one wire", lambda m: drivers(m, True), outputs), ("no driver is on at one wire", lambda m: drivers(m, False), outputs), ("the pad of uo[0] is set to be an input", way, pads), ("uio_oe[0] and uio_out[0] are exchanged at the pad", turn, pads),
          ("another tile gets the pad of our clock too", leak, others), ("another tile's switched supply is joined to the supply", short(lambda m: pick((p["GPWR"][0] for k, _, p in m["top"][1] if "GPWR" in p and p["GPWR"] != tile(m)["VPWR"]), "a switch"), lambda m: "vccd1"), others),
          ("the switch of our supply listens to another tile's wire", neighbour, supply), ("the supply and the ground are one net", short(lambda m: "vccd1", lambda m: "vssd1"), supply)]
def main():
    global ADDRESS
    if sys.argv[1:] or not os.environ.get("PDK"): raise Blind("usage: PDK=... pads.py")
    pdk = pathlib.Path(os.environ["PDK"]) / cells.LIB; text = {n: fetch(n) for n in FILES}; used = collections.Counter(re.findall(r"^\s*(sky130_\w+)\s", text["tt_mux.v"] + text["tt_ctrl.v"], re.M))
    sp, li = (cells.held((pdk / f).read_bytes(), sha, f) for f, sha in (("spice/sky130_fd_sc_hd.spice", cells.SPICE), ("lib/sky130_fd_sc_hd__tt_025C_1v80.lib", cells.LIBERTY)))
    spice, lib = cells.spice(sp, used), cells.liberty(li, used); pin, role = pinout(text["INFO.md"]); PIN.update(pin); ROLE.update(role)
    INDEX.update({x["macro"]: int(x["address"]) for x in json.loads(text["index.json"])["projects"]}); ADDRESS = INDEX[TILE]
    mods = {"top": parse(text["top.v"]), **{k: digest(parse(text[k + ".v"]), lib) for k in ("tt_mux", "tt_ctrl")}}; good = True
    def ask(title, f, *a, refuse=False):
        nonlocal good
        try: said, ok = f(*a), not refuse
        except Fault as e: said, ok = str(e), refuse
        good &= ok; print("%s %-88s %s" % ("ok " if ok else "BAD", title, said))
    chip = Chip(mods, lib)
    for title, q in (("COUNT: EACH TILE IS ON AT ITS OWN ADDRESS ONLY", count), ("IN: EACH INPUT OF THE TILE IS ITS PAD", inputs), ("OUT: EACH OUTPUT PAD IS THE TILE'S OUTPUT", outputs),
                     ("PADS: THEY ARE SET AS THE DOCUMENT SAYS", pads), ("OTHERS: EVERY OTHER TILE IS STILL", others), ("SUPPLY: OUR TILE HAS IT", supply)): ask(title, q, chip)
    ask("KINDS: THE TRANSISTORS COMPUTE THE FUNCTIONS", kinds, lib, spice, used)
    for title, change, q in FAULTS:
        m = copy.deepcopy(mods); change(m); ask("fault: " + title, q, Chip(m, lib), refuse=True)
    todo = [(k, i) for k in sorted(used) if lib.get(k, [0])[0] for i, x in enumerate(spice[k][1]) if x[0] != "r"]
    for title, new in (("of the other type", lambda x: ({"n": "p", "p": "n"}[x[0]], *x[1:])), ("that always conducts", lambda x: ("r", *x[1:]))):
        miss = [(k, x) for k, i in todo for sw in [spice[k][1]] for x in [sw[i]] if not kind(k, (spice[k][0], sw[:i] + [new(x)] + sw[i + 1:]), lib[k])]; good &= bool(todo) and not miss
        print("%s %-88s %d of %d refused %s" % ("BAD" if miss else "ok ", "fault: one transistor " + title, len(todo) - len(miss), len(todo), miss[:4] or ""))
    print("AS IT SHOULD BE" if good else "NOT AS IT SHOULD BE"); return 0 if good else 1
if __name__ == "__main__":
    try: rc = main()
    except Exception as e: print("COULD NOT LOOK: %s: %s" % (type(e).__name__, e)); rc = 2
    sys.exit(rc)
