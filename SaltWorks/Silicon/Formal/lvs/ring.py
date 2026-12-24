#!/usr/bin/env python3
"""The wires from the frame of the shuttle's chip to the cells of its pads, as they are drawn, are the netlist of the pad ring.

pads.py speaks of the chip's pads and means the ports of the frame, gpio_in[k] and so on; frame.py looks at the wires inside the frame. This is the way that is left: from the 887 ports
to the pads' own cells, in the file that went to the foundry, against the ring's public netlist (Efabless, Caravel openframe).
HOW: as in frame.py. The wires are the ring's own metal 1 to 5 with the vias between, the frame's own drawing at the chip's top, and the slices that carry the supplies from one pad to the
next, none of which has a contact from metal 1 down; the ends are the pins of the 116 macros: 44 pads, the reset pad and its buffer, 18 supply pads, 4 corners, 45 cells that give a constant, the power-on reset, the number of the project, and the
frame itself. Each macro has its one place in the netlist, no wire has two names, each net is whole and reaches each of its pins; and five pictures touch no wire.
PADS: in that netlist each of the 44 pads serves one number k with all the pins that a user's chip has: IN is gpio_in[k], OUT is gpio_out[k], and so for the others, 26 in all, and PAD is gpio[k].
CONTROLS: four faults in the drawing and three in the netlist; each must be refused in the words that belong to it.

usage: ring.py      python3 with klayout. FILES: a folder that has the chip's file and the two netlists; without it they are fetched. All are held to their hashes. A quarter of a minute here.
exit 0: as it should be · 1: something came out otherwise · 2: it could not look
WHAT IT IS NOT: a look into the pads' cells, which are the foundry's and Efabless's, or into the other macros; that pins of one name are one net inside a macro is believed, but not of the frame. Which leg of the package
a pad is bonded to is not in the file. Nor does it ask the drawing rules or the made part."""
import collections, multiprocessing, os, pathlib, re, sys, tempfile, urllib.request
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import frame, lvs, macros, pads
import klayout.db as db
from lvs import Blind
METAL = (68, 69, 70, 71, 72); VIA = METAL[:-1]; FRAME = "openframe_project_wrapper"; RING = "chip_io_openframe"; TOP = "caravel_openframe"
URL = "https://raw.githubusercontent.com/efabless/caravel/27cbe49c90ba5362ad52c9968dd98e035c30c74f/verilog/gl/"
FILES = {RING + ".v": "5e23a082984e9c7585dee6ba291c687653f43359a93b9e63aa99f4b2fdf3a83e", TOP + ".v": "c3d7da48e31f67cf0afc0f47d86ded59aa8c4edf2381d14cb982edc517826ae3"}
DOWN = (METAL[0] - 1, 44)      # the contacts from metal 1 down: the wires here have none, so nothing can join two of them below metal 1
SLICE = re.compile(r"chip_io_gpio_connects_|sky130_ef_io__(com_bus|connect|disconnect)_\w*slice_")
PAD = "sky130_ef_io__gpiov2_pad"; APART = ("the frame",); INNER = ("ring.xres_vss_loop", "ring.xresloop")       # two wires of the ring that have a label and are no port
def fetch(name):
    d = os.environ.get("FILES"); return lvs.held((pathlib.Path(d) / name).read_bytes() if d else urllib.request.urlopen(URL + name, timeout=60).read(), FILES[name], name).decode()
class Ring(frame.Drawing):
    METAL, VIA = METAL, VIA
    def __init__(self, ly):
        def one(n):
            c = [c for c in ly.each_cell() if macros.plain(c.name) == n]
            if len(c) != 1: raise Blind("%d cells %s in the chip" % (len(c), n))
            return c[0]
        top, ring = one(TOP), one(RING); at = {macros.plain(i.cell.name): i for i in top.each_inst()}
        if set(at) != {RING, FRAME} or any(i.is_regular_array() or i.is_complex() for i in at.values()): raise Blind("the chip's top holds %s" % sorted(at))
        self.ly = ly; self.w = w = ly.create_cell("the ring"); self.insts = []; self.kind = []; self.slices = [];  here = at[RING].trans; pictures = []
        def bare(c, deep):
            if not db.Region(c.begin_shapes_rec(ly.layer(*DOWN)) if deep else c.shapes(ly.layer(*DOWN))).is_empty(): raise Blind("%s has a contact from metal 1 down, and that is not asked" % c.name)
        if db.Region(one(PAD).begin_shapes_rec(ly.layer(*DOWN))).is_empty(): raise Blind("the contacts from metal 1 down were not read")
        def put(c, t, own=None):
            """the metal and the vias of this cell are wires; OWN: without the cells in it, and its labels with this before the name, for the ring and the chip's top use one name for two nets"""
            bare(c, own is None)
            for l in [(k, 20) for k in METAL] + [(k, 44) for k in VIA]:
                l = ly.layer(*l)
                for s in c.begin_shapes_rec(l) if own is None else (): w.shapes(l).insert(s.shape(), db.ICplxTrans(t) * s.trans())
                for s in c.shapes(l).each() if own is not None else (): w.shapes(l).insert(s, t)
            for k in METAL if own is not None else ():
                for s in c.shapes(ly.layer(k, 5)).each():
                    if s.is_text(): w.shapes(ly.layer(k, 5)).insert(db.Text(own + s.text_string, t * s.text.trans))
        for k in METAL:         # the power-on reset has its labels on the layer of the pins
            for c in {c.cell_index(): c for c in ly.each_cell() if macros.plain(c.name) == "simple_por"}.values():
                for s in [s for s in c.shapes(ly.layer(k, 16)).each() if s.is_text()]: c.shapes(ly.layer(k, 5)).insert(s)
        put(top, db.Trans(), ""); put(ring, here, "ring."); named = {}
        for i in ring.each_inst():
            n = macros.plain(i.cell.name)
            if i.is_complex(): raise Blind("%s is turned by an angle or scaled" % n)
            if n not in named: named[n] = any(s.shape().is_text() for k in METAL for s in i.cell.begin_shapes_rec(ly.layer(k, 5)))
            for a in range(max(1, i.na)):
                for b in range(max(1, i.nb)):
                    t = here * db.Trans(i.a * a + i.b * b) * i.trans
                    if SLICE.match(n): put(i.cell, t); self.slices.append(i.cell.bbox().transformed(t))
                    elif named[n]: self.insts.append(w.insert(db.CellInstArray(i.cell.cell_index(), t))); self.kind.append(n)
                    else: pictures.append((n, db.CellInstArray(i.cell.cell_index(), t)))
        f = at[FRAME].cell; bare(f, False); inside = db.Region([i.bbox().transformed(at[FRAME].trans) for i in f.each_inst()]); f.clear_insts(); self.insts.append(w.insert(db.CellInstArray(f.cell_index(), at[FRAME].trans))); self.kind.append(FRAME)       # of the frame its own wires: those that reach its edge
        self.pictures = sorted(n for n, _ in pictures); self.real = len(self.insts); self.insts += [w.insert(i) for _, i in pictures]; self.kind += [n for n, _ in pictures]
        near = db.Region([i.bbox() for i, k in zip(self.insts, self.kind) if k != FRAME]); wires = [db.Region(w.shapes(ly.layer(k, 20))) for k in METAL]
        if inside.is_empty() or not all(x.interacting(inside).is_empty() for x in [near] + wires): raise Blind("the ring reaches a macro inside the frame")
        self.apart()
    def apart(self):
        """no metal of a macro touches the metal of another: what they would join there is in no wire"""
        for n, i in enumerate(self.insts):
            for m in range(n):
                j = self.insts[m]
                if not i.bbox().touches(j.bbox()): continue
                x = (i.bbox() & j.bbox()).enlarged(10, 10)
                for k in METAL:
                    a, b = (db.Region(db.RecursiveShapeIterator(self.ly, o.cell, self.ly.layer(k, 20), x.transformed(o.trans.inverted()), True)).transformed(o.trans) for o in (i, j))
                    if not a.interacting(b).is_empty(): raise Blind("%s touches %s" % (self.kind[n], self.kind[m]))
    def look(self):
        ends, port, nets, kind = super().look(); hit = sorted({kind[q] for q, _, _ in ends if q >= self.real})
        if hit: raise pads.Fault("a wire touches the picture %s" % hit[0])
        return ends, port, nets, kind[:self.real]
def netlist(ring, top):
    """the macros of the ring and the frame, with their pins; what is one net; and the labels that the wires should have"""
    clean = lambda t: re.sub(r"/\*.*?\*/", "", t, flags=re.S); ring, top = clean(ring), clean(top); _, inner, same, _ = pads.parse(ring); _, two, joined, _ = pads.parse(top); two = {K: p for K, _, p in two}
    if set(two) != {RING, FRAME}: raise Blind("the chip's netlist holds %s" % sorted(two))
    same = [("ring." + a, "ring." + b) for a, b in same] + joined; labels = list(INNER) + frame.netlist(top)[2]
    for p, dim in [(m[2], m[1]) for m in re.finditer(r"^\s*(?:input|output|inout) (?:\[(\d+):0\] )?(\w+);", ring, re.M)]:
        ns = two[RING][p]; own = ["ring.%s[%d]" % (p, i) for i in range(int(dim) + 1)] if dim else ["ring." + p]
        if len(ns) != len(own): raise Blind("the port %s has %d bits and %d nets" % (p, len(own), len(ns)))
        same += zip(own, ns); labels += own
    return [(K, n, {p: ["ring." + x for x in v] for p, v in q.items()}) for K, n, q in inner] + [(FRAME, "the frame", dict(two[FRAME]))], same, labels
RULE = {"PAD": ("gpio[%d]",), "PAD_A_ESD_0_H": (r"\analog_io[%d]",), "PAD_A_NOESD_H": (r"\analog_noesd_io[%d]",), "DM": (r"\gpio_dm0[%d]", r"\gpio_dm1[%d]", r"\gpio_dm2[%d]"), "ENABLE_VDDIO": (r"\gpio_loopback_one[%d]",),
        **{p: (r"\gpio_" + (n or p.lower()) + "[%d]",) for p, n in {"IN": 0, "OUT": 0, "OE_N": "oeb", "IN_H": 0, "INP_DIS": 0, "IB_MODE_SEL": 0, "VTRIP_SEL": 0, "SLOW": "slow_sel", "HLD_OVR": "holdover", "ANALOG_EN": 0, "ANALOG_SEL": 0, "ANALOG_POL": 0}.items()},
        "ENABLE_H": ("porb_h",), "ENABLE_VDDA_H": ("porb_h",), "TIE_HI_ESD": (r"ring.\loop1_gpio[%d]",), "HLD_H_N": (r"ring.\loop1_gpio[%d]",), **{p: (r"ring.\loop0_gpio[%d]",) for p in ("TIE_LO_ESD", "ENABLE_INP_H", "ENABLE_VSWITCH_H")}}
SUPPLY = {"VDDIO", "VDDIO_Q", "VDDA", "VCCD", "VCCHIB", "VSWITCH", "VSSIO", "VSSIO_Q", "VSSD", "VSSA", "AMUXBUS_A", "AMUXBUS_B"}
def numbers(cells, same):
    """each pad has a number of its own, and each of its pins the net that the rule gives for it"""
    J = frame.Join(); bad = []; seen = []
    for a, b in same: J.join(a, b)
    for K, n, p in cells:
        if K != PAD: continue
        m = re.fullmatch(r"gpio\[(\d+)\]", J.root(p["PAD"][0])); k = int(m[1]) if m else -1; seen.append(k)
        if set(p) != set(RULE) | SUPPLY: bad.append("the pad %d has the pins %s" % (k, sorted(set(p) ^ set(RULE) ^ SUPPLY)))
        for l, want in RULE.items():
            got = [J.root(x) for x in p.get(l, ())]; want = [J.root(w % k if "%" in w else w) for w in want]
            if got != want: bad.append("%s of the pad %d is %s and not %s" % (l, k, ", ".join(got), ", ".join(want)))
    if sorted(seen) != list(range(44)): bad.append("the pads have the numbers %s" % sorted(seen))
    return bad, "%d pads, each with a number of its own, 0 to %d; %d pins of each" % (len(seen), max(seen), sum(map(len, RULE.values())))
# --- the faults
def erase(c, k, box):
    """all that is drawn on this layer in the box is gone"""
    for l in [(k, 20)] + [(v, 44) for v in (k - 1, k) if v in VIA]:
        h = c.w.shapes(c.ly.layer(*l)); old = [s.polygon for s in h.each_touching(box)]; r = db.Region(old); gone = list(h.each_touching(box))
        for s in gone: h.erase(s)
        h.insert(r - db.Region(box))
def gap(c, of):
    s = max((s for k in (69, 70) for s in c.metal[k].each() if frame.net(c, of, s) == r"\gpio_out[0]"), key=lambda s: s.polygon.area()); b = s.bbox(); m = b.center(); wide = b.width() > b.height()
    k = next(k for k in (69, 70) for t in c.metal[k].each() if t == s); erase(c, k, db.Box(m.x - 50, b.bottom, m.x + 50, b.top) if wide else db.Box(b.left, m.y - 50, b.right, m.y + 50))
def buses(c, of):
    """the two slices of 20 um that are next to the middle, one at the chip's lower edge and one at its upper"""
    h = c.w.bbox(); up = [b for b in c.slices if b.width() == 20000 and b.height() > 190000]
    for side in (h.bottom, h.top):
        b = min((b for b in up if abs(b.center().y - side) < 200000), key=lambda b: abs(b.center().x - h.center().x)).center()
        for k in METAL: erase(c, k, db.Box(b.x - 1000, b.y - 110000, b.x + 1000, b.y + 110000))
def turned(c, of):
    i = c.insts[c.kind.index(PAD)]; b = i.cell.bbox(); i.trans = i.trans * db.Trans(db.Trans.M90, b.left + b.right, 0)
def ins(cells, same): a, b = [p for K, _, p in cells if K == PAD][:2]; a["IN"], b["IN"] = b["IN"], a["IN"]
def out(cells, same): p = next(p for K, _, p in cells if K == PAD); p["OUT"], p["OE_N"] = p["OE_N"], p["OUT"]
def port(cells, same): p = cells[-1][2]["gpio_out"]; p[0], p[1] = p[1], p[0]
TWO = r"^one wire is both (\S+) and (\S+), at "; NUM = r"\[\d+\]"
FAULTS = [(frame.bridge, "a strip joins two wires side by side", TWO), (gap, "a wire has a gap", r"^the net \\gpio_out\[0\] is in 2 parts$"), (buses, "the buses of the supplies are cut at two places", r"^the net ring\.vddio_q is in 2 parts$"),
          (turned, "a pad is mirrored", r"^one wire is both \\gpio_\w+(\[\d+\]) and \\gpio_\w+\1, at \S+ of " + PAD)]
OTHER = [(ins, "IN of two pads exchanged, in the netlist", r"^2 macros have no place in the netlist: %s$" % PAD, r"^IN of the pad \d+ is \\gpio_in"), (out, "OUT and OE_N of a pad exchanged, in the netlist", r"^one wire is both \\gpio_oeb(\[\d+\]) and \\gpio_out\1, at ", r"^OUT of the pad \d+ is \\gpio_oeb"),
         (port, "two ports of the frame exchanged, in the netlist", r"^one wire is both \\gpio_out\[0\] and \\gpio_out\[1\], at gpio_out\[[01]\] of " + FRAME, None)]
def fault(k):
    """in a process of its own, with the chip as it was read"""
    try: FAULTS[k][0](DRAWING, OF); return frame.compare(DRAWING.look(), NET, APART)[0]
    except Exception as e: return "%s: %s" % (type(e).__name__, e)
def main(w):
    global DRAWING, NET, OF
    texts = [fetch(n + ".v") for n in (RING, TOP)]; NET = netlist(*texts); good = True
    c = DRAWING = Ring(macros.chip(w, [(k, d) for k in METAL for d in (20, 5, 16)] + [(k, 44) for k in VIA] + [DOWN]))
    def tell(ok, title, what):
        nonlocal good; good &= ok; print("%s %-66s %s" % ("ok " if ok else "BAD", title, what), flush=True)
    def shown(bad): return "%d: %s" % (len(bad), "; ".join(bad[:2]))
    first = c.look(); bad, what, OF = frame.compare(first, NET, APART); bad += [] if what.endswith(", 4 of them without a pin's label, for 1 pins") else ["the wires that end at a piece without a label are not the 4 that are known: " + what]; tell(not bad, "THE WIRES FROM THE FRAME TO THE PADS ARE THE NETLIST", shown(bad) if bad else what + "; %d slices are wires; %d pictures touch none" % (len(c.slices), len(c.pictures)))
    bad, what = numbers(*NET[:2]); tell(not bad, "EACH PAD SERVES ONE NUMBER WITH ALL ITS PINS", shown(bad) if bad else what)
    for change, title, want, rule in OTHER:
        cells, same, labels = netlist(*texts); change(cells, same); said, _, _ = frame.compare(first, (cells, same, labels), APART); tell(any(re.search(want, b) for b in said), "fault: " + title, shown(said))
        if rule: said, _ = numbers(cells, same); tell(any(re.search(rule, b) for b in said), "       and the pads' numbers", shown(said))
    with multiprocessing.get_context("fork").Pool(min(len(FAULTS), os.cpu_count() or 1), maxtasksperchild=1) as pool: out = pool.map(fault, range(len(FAULTS)), chunksize=1)
    for (_, title, want), said in zip(FAULTS, out):
        if isinstance(said, str): raise Blind("the fault was not planted or not looked at: %s: %s" % (title, said))
        tell(any(re.search(want, b) for b in said), "fault: " + title, shown(said))
    print("AS IT SHOULD BE" if good else "NOT AS IT SHOULD BE"); return 0 if good else 1
if __name__ == "__main__":
    rc = 2
    try:
        sys.stdout.reconfigure(errors="backslashreplace")
        if sys.argv[1:]: raise Blind("usage: ring.py")
        with tempfile.TemporaryDirectory() as d: rc = main(pathlib.Path(d))
    except Exception as e: print("COULD NOT LOOK: %s: %s" % (type(e).__name__, e)); rc = 2
    sys.exit(rc)
