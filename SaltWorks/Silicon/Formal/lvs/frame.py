#!/usr/bin/env python3
"""The wires between the macros of the shuttle's chip, as they are drawn, are the netlist that pads.py takes for them.

pads.py goes from the chip's pads to our tile by three netlists. macros.py looks at the multiplexer and at the controller; this looks at the third, the frame: 578 macros (28
multiplexers, the controller, 242 tiles, the switches of their supplies and of the analog pins, two logos) and the wires between them, in the file that went to the foundry.
HOW: the frame's own metal 2 to 5 and the vias between are made into nets. Where a piece of a macro's metal touches one, the labels on that piece say which pins it is; the piece is an
end there and not a way on, for some tiles join pins of theirs inside. Each macro of the drawing is found in the netlist by its kind and by the nets that reach its pins.
MACROS: each of them has one place in the netlist, and none is left over. SHORTS: no net of the frame has two names. OPENS: each net of the netlist, also one that goes from port to port
only, is one piece in the frame, or pieces that meet in pins of one name of one macro or under one name of a port, and reaches each of its pins. ENDS: a wire that ends on a piece of a
macro without a pin's label ends at a macro to which the netlist takes that very net; there are 50. VIAS: no macro has a via at a wire of the frame where it has no metal of its own. The
frame draws no metal 1, and no two macros touch.
CONTROLS: six faults in the drawing and three in the netlist; each must be refused in the words that belong to it.

usage: frame.py      python3 with klayout. FILES: a folder that has the chip's file and top.v; without it they are fetched. Both are held to their hashes. Forty seconds here, a minute and a half on a hosted runner.
exit 0: as it should be · 1: something came out otherwise · 2: it could not look
WHAT IT IS NOT: a look into the switches of the supplies and the analog pins (switches.py asks that); that pins of one name are one net inside a tile or a switch, and ports of one name outside the frame, is believed. At the
50 pins without a label, in three tiles of other projects, two pins of one tile that are exchanged would pass: the check there is only that the net ends at that tile. The fill of the chip is not
asked (shuttle.py asks it over our tile), nor the way from the frame's ports to the pads' own cells (ring.py asks that), the drawing rules or the made part."""
import collections, multiprocessing, os, pathlib, re, sys, tempfile
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import macros, pads
from lvs import Blind
import klayout.db as db
METAL = (69, 70, 71, 72); VIA = METAL[:-1]      # via k joins metal k and metal k + 1; 20 are the shapes, 44 the vias, 5 the labels
def touches(p, s): return p.bbox().touches(s.bbox()) and ((p.is_box() and s.polygon.is_box()) or not db.Region(p).interacting(db.Region(s.polygon)).is_empty())
class Join:
    def __init__(self): self.up = {}
    def root(self, a):
        while self.up.get(a, a) != a: a = self.up[a]
        return a
    def join(self, a, b):
        a, b = self.root(a), self.root(b)
        if a != b: self.up[a] = b
class Drawing:
    METAL, VIA = METAL, VIA
    def __init__(self, ly):
        self.ly = ly; frames = [c for c in ly.each_cell() if c.name.endswith("openframe_project_wrapper")]
        if len(frames) != 1: raise Blind("%d frames" % len(frames))
        self.w = frames[0]; self.insts = list(self.w.each_inst())
        if any(i.is_regular_array() for i in self.insts): raise Blind("an array of macros")
        self.kind = [macros.plain(i.cell.name) for i in self.insts]
        if db.Region([i.bbox() for i in self.insts]).merged().count() != len(self.insts): raise Blind("two macros touch, and what they join there is not asked")
        if any(self.w.shapes(ly.layer(METAL[0] - 1, d)).size() for d in (20, 44)): raise Blind("the frame draws metal 1, and that is not asked")
    def look(self):
        """the ends: (macro, labels, nets), the nets of each label of the frame, all nets"""
        global NOW
        n = 0; self.metal, self.via = {}, {}
        for d, ks, out in ((20, self.METAL, self.metal), (44, self.VIA, self.via)):
            for k in ks:
                out[k] = db.Shapes()
                for p in db.Region(self.w.shapes(self.ly.layer(k, d))).merged().each(): out[k].insert(db.PolygonWithProperties(p, {0: n})); n += 1
        NOW = self; N = len(self.insts); jobs = [(v, None) for v in self.VIA] + [(None, range(a, N, 24)) for a in range(24)]
        if multiprocessing.current_process().daemon: out = [work(j) for j in jobs]       # a fault, in a process of its own already
        else:
            with multiprocessing.get_context("fork").Pool(min(6, os.cpu_count() or 1)) as pool: out = pool.map(work, jobs, chunksize=1)
        self.nets = j = Join()
        for o in out[:len(self.VIA)]:
            for a, b in o: j.join(a, b)
        self.ends = [(q, names, {j.root(a) for a in at}) for o in out[len(self.VIA):] for q, names, at in o]; self.raw = {a for o in out[len(self.VIA):] for _, _, at in o for a in at}; self.port = collections.defaultdict(set)
        for k in self.METAL:
            for s in self.w.shapes(self.ly.layer(k, 5)).each():
                if s.is_text(): x = db.Point(s.text.x, s.text.y); self.port[s.text_string] |= {j.root(m.property(0)) for m in self.metal[k].each_touching(db.Box(x, x)) if m.polygon.inside(x)} or {None}
        self.all = {j.root(m.property(0)) for k in self.METAL for m in self.metal[k].each()}; return self.ends, dict(self.port), self.all, self.kind
    def on(self, v): return [(s.property(0), m.property(0)) for s in self.via[v].each() for k in (v, v + 1) for m in self.metal[k].each_touching(s.bbox()) if touches(s.polygon, m)]
    def macro(self, q):
        """the pieces of this macro's metal that the frame touches: for each the labels on it and the pieces of the frame at it"""
        i = self.insts[q]; t = i.trans; box = i.bbox(); out = []
        for k in self.METAL:
            mine = [self.metal[k]] + [self.via[v] for v in (k - 1, k) if v in self.VIA]; fr = db.Region([s.polygon for h in mine for s in h.each_touching(box)])
            if fr.is_empty(): continue
            got = db.Region(db.RecursiveShapeIterator(self.ly, i.cell, self.ly.layer(k, 20), fr.bbox().transformed(t.inverted()).enlarged(10, 10), True)).merged().transformed(t).interacting(fr)
            for v in (k - 1, k):        # a via of the macro at a wire where the macro has no metal of its own: it would join what neither side shows
                own = db.Region(db.RecursiveShapeIterator(self.ly, i.cell, self.ly.layer(v, 44), fr.bbox().transformed(t.inverted()), True)).transformed(t).interacting(fr).not_interacting(got)
                for p in own.each(): out.append((q, None, {s.property(0) for h in mine for s in h.each_touching(p.bbox()) if touches(p, s)}))
            if got.is_empty(): continue
            texts = [(s.shape().text_string, t * (s.trans() * db.Point(s.shape().text.x, s.shape().text.y))) for s in i.cell.begin_shapes_rec(self.ly.layer(k, 5)) if s.shape().is_text()]
            for p in got.each(): b = p.bbox(); out.append((q, frozenset(n for n, x in texts if b.contains(x) and p.inside(x)), {s.property(0) for h in mine for s in h.each_touching(b) if touches(p, s)}))
        return out
def work(j): return NOW.on(j[0]) if j[1] is None else [x for q in j[1] for x in NOW.macro(q)]
def compare(drawing, netlist, apart=()):
    """what differs, and what was compared; a macro named in APART is not taken to join the pieces that meet in pins of one name of it"""
    ends, port, nets, kind = drawing; bare = [(q, at) for q, n, at in ends if n is None]; ends = [e for e in ends if e[1] is not None]; cells, same, named = netlist; J = Join(); bad = []; of = {}; pins = collections.defaultdict(dict); kinds = {}
    for a, b in same: J.join(a, b)
    for K, name, ps in cells:
        kinds[name] = K
        for p, ns in ps.items():
            for b, n in enumerate(ns): pins[name][p if len(ns) == 1 and p != "ua" else "%s[%d]" % (p, b)] = J.root(n)       # ua, the analog pins, is a bus also where it is one bit
    def call(a, w, why):
        if of.setdefault(a, w) != w: bad.append("one wire is both %s and %s, at %s" % (*sorted((of[a], w)), why))
    if set(port) != set(named): bad.append("ports without a label or labels without a port: %s" % sorted(set(port) ^ set(named))[:3])
    for l, v in sorted(port.items()):
        if None in v: bad.append("the label %s lies on no metal" % l)
        for a in v - {None}: call(a, J.root(l), "the port " + l)
    at_ = collections.defaultdict(list); by = collections.defaultdict(lambda: ([], [])); name = {}; done = set()
    for q, n, at in ends: at_[q].append((n, at))
    for q, K in enumerate(kind): by[K][0].append(q)
    for n, K in kinds.items(): by[K][1].append(n)
    for K, (a, b) in sorted(by.items()):
        if len(a) != len(b): bad.append("%s: %d in the drawing, %d in the netlist" % (K, len(a), len(b)))
    def take(q, m):
        name[q] = m; done.add(m)
        for n, at in at_[q]:
            N = {pins[m][l] for l in n if l in pins[m]}
            if len(N) == 1:
                for a in sorted(at): call(a, next(iter(N)), "%s of %s" % (", ".join(sorted(n)), kind[q]))
    for a, b in by.values():
        if len(a) == 1 == len(b): take(a[0], b[0])
    more = True
    while more:
        more = False
        for K, (a, b) in by.items():
            cand = {}
            for q in a:
                know = [(n, {of[x] for x in at if x in of}) for n, at in at_[q]]
                if q not in name: cand[q] = [m for m in b if m not in done and all(not o or {pins[m].get(l) for l in n} >= o for n, o in know)] if any(o for _, o in know) else []
            for q, c in cand.items():
                if len(c) == 1 and sum(c[0] in d for d in cand.values()) == 1: take(q, c[0]); more = True
                elif c and q not in name and all(pins[m] == pins[c[0]] for m in c) and done.isdisjoint(c):      # macros with the very same nets: one is as good as the other
                    like = [o for o, d in cand.items() if d == c]
                    if len(like) == len(c) and not any(set(c) & set(d) for o, d in cand.items() if o not in like):
                        for o, m in zip(like, c): take(o, m)
                        more = True
        if not more:        # nothing fits any more: where one macro of a kind is left on both sides they are taken for each other, so that what differs has a name
            for K, (a, b) in by.items():
                a, b = [q for q in a if q not in name], [m for m in b if m not in done]
                if len(a) == 1 == len(b): take(a[0], b[0]); more = True
    lost = [kind[q] for q in range(len(kind)) if q not in name]
    if lost: bad.append("%d macros have no place in the netlist: %s" % (len(lost), ", ".join(sorted(set(lost))[:3])))
    touched = collections.defaultdict(set); dumb = collections.defaultdict(set); quiet = 0
    for q, n, at in ends:
        if q not in name: continue
        m = name[q]; mine = [l for l in n if l in pins[m]]; W = {pins[m][l] for l in mine} or set(pins[m].values()); quiet += not mine
        for a in at:
            if of.get(a) not in W: bad.append("a wire of %s ends at %s of %s" % (of.get(a, "no name"), ", ".join(sorted(mine)) or "a piece without a label", kind[q]))
            if not mine: dumb[m].add(of.get(a))
        for l in mine: touched[m, l] |= {a for a in at if of.get(a) == pins[m][l]}
    pn = collections.defaultdict(list); parts = Join(); whole = said = 0; ports = collections.defaultdict(list)
    for m, ps in pins.items():
        for l, w in ps.items(): pn[w].append((m, l))
    for l, v in port.items(): ports[J.root(l)].append(v - {None})
    for w in sorted(set(pn) | set(ports)):
        s = pn.get(w, []); F = set().union(*ports.get(w, [])); reach = [e for x in s if touched.get(x) for e in ([touched[x]] if x[0] not in apart else [{a} for a in touched[x]])]; pieces = {a for e in reach for a in e} | F
        if len(s) + bool(F) > 1:
            for m, l in s:
                if not touched.get((m, l)):
                    if w in dumb[m]: said += 1
                    else: bad.append("no wire reaches the pin %s of %s" % (l, kinds[m]))
        for e in reach + ports.get(w, []):
            for a in e: parts.join(a, next(iter(e)))
        c = len({parts.root(a) for a in pieces}); whole += c == 1
        if c > 1: bad.append("the net %s is in %d parts" % (w, c))
    for q, at in bare: bad.append("a via of %s meets a wire of %s where the macro has no metal of its own" % (kind[q], ", ".join(sorted(of.get(a, "no name") for a in at))))
    dark = [a for a in nets if a not in of]
    if dark: bad.append("%d wires of the frame have no name" % len(dark))
    return bad, "%d macros, %d ports, %d nets with metal, each whole; %d ends, %d of them without a pin's label, for %d pins" % (len(name), len(port), whole, len(ends), quiet, said), of
def netlist(text):
    """the macros with their pins, the assigns, and the names of the ports"""
    _, cells, same, _ = pads.parse(text); ports = []
    for m in re.finditer(r"^\s*(?:input|output|inout) (?:\[(\d+):0\] )?(\w+);", text, re.M): ports += ["%s[%d]" % (m[2], i) for i in range(int(m[1]) + 1)] if m[1] else [m[2]]
    return cells, same, ports
# --- the faults
def net(c, of, s): return of.get(c.nets.root(s.property(0)), "")
def signal(c, of, s): n = net(c, of, s); return n and "pwr" not in n and "gnd" not in n
def pieces(c, k): return sorted(c.metal[k].each(), key=lambda s: str(s.bbox()))
def bridge(c, of):
    for k in (70, 71):
        for s in pieces(c, k):
            for t in c.metal[k].each_touching(s.bbox().enlarged(400, 400)):
                if not signal(c, of, s) or not signal(c, of, t) or net(c, of, s) == net(c, of, t): continue
                a, b = s.bbox(), t.bbox(); x, y = (max(a.left, b.left), min(a.right, b.right)), (max(a.bottom, b.bottom), min(a.top, b.top))
                strip = db.Box(x[0], y[1] - 50, x[0] + 200, y[0] + 50) if x[1] - x[0] >= 200 and y[1] < y[0] else db.Box(x[1] - 50, y[0], x[0] + 50, y[0] + 200) if y[1] - y[0] >= 200 and x[1] < x[0] else None
                if strip and all(not db.Region(strip).interacting(db.Region(p.polygon)).is_empty() for p in (s, t)): c.w.shapes(c.ly.layer(k, 20)).insert(strip); return
    raise Blind("no place for a bridge")
def cut(c, of):
    for s in pieces(c, 71):
        v = [(k, x) for k in (70, 71) for x in c.via[k].each_touching(s.bbox())]
        if signal(c, of, s) and len(v) == 1 and v[0][0] == 70 and s.property(0) in c.raw:
            h = c.w.shapes(c.ly.layer(70, 44)); b = v[0][1].bbox(); old = [x for x in h.each_touching(b) if x.bbox() == b]
            for x in old: h.erase(x)
            if old: return
    raise Blind("no via to take out")
def way(c, of):
    """a wire from one port of the frame to others, with no macro on it"""
    h = c.w.shapes(c.ly.layer(70, 44)); b = min((s.bbox() for s in c.via[70].each() if any(net(c, of, m) == "gpio_loopback_one[0]" for m in c.metal[71].each_touching(s.bbox()))), key=str); old = [x for x in h.each_touching(b) if x.bbox() == b]
    for x in old: h.erase(x)
    if not old: raise Blind("no via to take out")
def under(c, of):
    """a via in the controller, from its own metal 4 up to a wire of the frame above"""
    i = c.insts[c.kind.index("tt_ctrl")]; own = lambda k: db.Region(i.cell.begin_shapes_rec(c.ly.layer(k, 20))).merged()
    f = db.Region([s.polygon for s in c.metal[72].each_touching(i.bbox())]).transformed(i.trans.inverted()); at = [p.bbox() for p in ((f - own(72).sized(50)) & own(71)).merged().each() if p.is_box() and min(p.bbox().width(), p.bbox().height()) >= 200]
    if not at: raise Blind("no place for a via")
    x = min(at, key=str).center(); i.cell.shapes(c.ly.layer(71, 44)).insert(db.Box(x.x - 100, x.y - 100, x.x + 100, x.y + 100))
def supply(c, of):
    a, b = (db.Region([s.polygon for s in c.metal[k].each() if net(c, of, s) == n]) for k, n in ((71, "vdpwr"), (72, "vgnd"))); p = max((a & b).merged().each(), key=lambda p: (min(p.bbox().width(), p.bbox().height()), str(p))).bbox().center()
    c.w.shapes(c.ly.layer(71, 44)).insert(db.Box(p.x - 100, p.y - 100, p.x + 100, p.y + 100))
def moved(c, of):
    i = c.insts[c.kind.index(pads.TILE)]; x = {s.text_string: s.text.x for s in i.cell.shapes(c.ly.layer(71, 5)).each() if s.is_text()}; i.trans = i.trans * db.Trans(x["ui_in[1]"] - x["ui_in[0]"], 0)
def pins(cells, same): p = next(p for K, _, p in cells if K == pads.TILE); p["ui_in"][0], p["ui_in"][1] = p["ui_in"][1], p["ui_in"][0]
def swap(cells, same): i, j = [i for i, (K, _, _) in enumerate(cells) if K.startswith("tt_um_")][:2]; (a, n, p), (b, m, r) = cells[i], cells[j]; cells[i], cells[j] = (b, n, p), (a, m, r)
def assign(cells, same): same.pop(0)
TWO = r"one wire is both \S+ and \S+, at "; NEXT = r"^one wire is both (\S+)\.um_I\.iw\[2\] and \1\.um_I\.iw\[3\], at um_iw\[25[45]\] of tt_mux"      # the wires of ui_in[0] and ui_in[1]
FAULTS = [(bridge, "a strip joins two wires side by side", "^" + TWO), (cut, "a via of a wire is taken out", r"^(the net \S+ is in 2 parts|no wire reaches the pin \S+ of \S+)$"), (supply, "a via joins the ground to the supply", r"^one wire is both vdpwr and vgnd, at "),
          (moved, "our tile is moved by one pin", NEXT), (way, "a via is taken out between two ports, where no macro is", r"^the net gpio_loopback_one\[0\] is in 2 parts$"),
          (under, "a via in the controller meets a wire above it", r"^a via of tt_ctrl meets a wire of \S+ where the macro has no metal of its own$")]
OTHER = [(pins, "two pins of our tile are exchanged, in the netlist", NEXT), (swap, "two tiles have changed places, in the netlist", r"^one wire is both (\S+)\.block\[\d+\](\S+) and \1\.block\[\d+\]\2, at um_\w+\[\d+\] of tt_mux"),
         (assign, "an assign is taken out of the netlist", r"^one wire is both gpio_\S+\[0\] and gpio_\S+\[0\], at the port ")]
def fault(k):
    """in a process of its own, with the chip as it was read"""
    try: FAULTS[k][0](DRAWING, OF); return compare(DRAWING.look(), NET)[0]
    except Exception as e: return "%s: %s" % (type(e).__name__, e)
def main(w):
    global DRAWING, NET, OF
    text = pads.fetch("top.v"); NET = netlist(text); c = DRAWING = Drawing(macros.chip(w, [(l, d) for l in METAL for d in (20, 5)] + [(l, 44) for l in VIA] + [(METAL[0] - 1, 20), (METAL[0] - 1, 44)])); good = True
    def tell(ok, title, what):
        nonlocal good; good &= ok; print("%s %-66s %s" % ("ok " if ok else "BAD", title, what), flush=True)
    def shown(bad): return "%d: %s" % (len(bad), "; ".join(bad[:2]))
    first = c.look(); bad, what, OF = compare(first, NET); bad += [] if what.endswith(", 50 of them without a pin's label, for 50 pins") else ["the wires that end at a piece without a label are not the 50 that are known: " + what]; tell(not bad, "THE WIRES BETWEEN THE MACROS OF THE CHIP ARE THE NETLIST", shown(bad) if bad else what)
    for change, title, want in OTHER:
        cells, same, ports = netlist(text); change(cells, same); said, _, _ = compare(first, (cells, same, ports)); tell(any(re.search(want, b) for b in said), "fault: " + title, shown(said))
    with multiprocessing.get_context("fork").Pool(min(len(FAULTS), os.cpu_count() or 1), maxtasksperchild=1) as pool: out = pool.map(fault, range(len(FAULTS)), chunksize=1)
    for (_, title, want), said in zip(FAULTS, out):
        if isinstance(said, str): raise Blind("the fault was not planted or not looked at: %s: %s" % (title, said))
        tell(any(re.search(want, b) for b in said), "fault: " + title, shown(said))
    print("AS IT SHOULD BE" if good else "NOT AS IT SHOULD BE"); return 0 if good else 1
if __name__ == "__main__":
    rc = 2
    try:
        sys.stdout.reconfigure(errors="backslashreplace")
        if sys.argv[1:]: raise Blind("usage: frame.py")
        with tempfile.TemporaryDirectory() as d: rc = main(pathlib.Path(d))
    except Exception as e: print("COULD NOT LOOK: %s: %s" % (type(e).__name__, e)); rc = 2
    sys.exit(rc)
