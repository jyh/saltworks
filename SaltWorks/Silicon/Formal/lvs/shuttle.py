#!/usr/bin/env python3
"""The tile in the shuttle's chip against the submitted tile: what was sent to be made is what lvs.py looks at, but for some decoupling cells.

lvs.py reads the layout file of the tile as it lies in the shuttle's repository. The foundry got another file: the whole chip, some 240 tiles between
multiplexers. This looks at that file and asks four things.
TILE: our tile is in it once, and its shapes are the submitted ones on every layer, once Tiny Tapeout's own change is made to the submitted file too: their
build takes some of the decoupling cells decap_3 (capacitors between the supplies, no logic) and puts a cell there that has no gate, for the foundry's
rule on how dense the polysilicon may be. That cell is held to its hash; it must be decap_3 with nothing added and with no transistor left.
WIRES: what the rest of the chip draws inside the tile's outline is metal 4, metal 5, the vias between them, and fill. Each piece of metal 4 lies on one net of
the tile and has a name; each of the 43 signal pins has one piece; each strip of metal 5 reaches one supply; no fill touches a wire.
PORT: these 43 pieces end at the 43 ports of one place at one multiplexer, in order.
ADDRESS: that place, the wires that tie the multiplexer's number and the half of the chip that it stands in give the address that a host has to select, and it
is the one of the shuttle's index. How the four parts make an address is read from tt_mux.v, tt_top.v and tt_ctrl.v of the multiplexer's repository.
CONTROLS: eight faults, each planted in the chip's file as it was read, and each must be refused, by its own question.

usage: shuttle.py      python3 with klayout, as in the flow's container, see .github/workflows/links.yml; 3 GB of memory; one minute here, two and a half on the hosted runner. The four files are
fetched and held to their hashes; FILES: a folder that has them.
exit 0: as it should be · 1: something came out otherwise · 2: it could not look
WHAT IT IS NOT: a check of the multiplexer, the pads or the drawing rules, nor of the fabricated part. The labels of the multiplexer's pins are believed."""
import collections, hashlib, io, json, multiprocessing, os, pathlib, re, sys, tempfile, urllib.request, zipfile
import klayout.db as db
NAME = "tt_um_saltworks_ndf_c32"; REPO = "TinyTapeout/tinytapeout-sky-26c"; RAW = "https://raw.githubusercontent.com/%s/" % REPO; REL = "https://github.com/%s/releases/download/tapeout-ci2609/" % REPO
FILES = {"caravel_2609b730.oas": (REL, "6a186eb77f1cd66c503b7a8adc3de0f1c26edfdf86ac7b564baff9798279a195"),
         "shuttle_index.zip": (REL, "feaee01a414215c86629386b592eb08d90e45973fc3df4ba8b36c43c28750eb5"),
         NAME + ".oas": (RAW + "30c4fad4948e83e235ef47cce73258b3e00bd328/projects/%s/" % NAME, "ce5ff0c556c089d548a813cb353a44cd2e40232a4f2ceee5935edb7880988282"),
         "sky130_tt_sc_hd__newfill_3.gds": (RAW + "f897359b7172c6cb00f714e0d289d4070f86a282/sky130_density_fix/", "959188f814b201a73a4336537d10b80bc7a37b361c482ac5a65b5c29544118f8")}
DECAP = "sky130_fd_sc_hd__decap_3"; NEWFILL = "sky130_tt_sc_hd__newfill_3"
DIFF, POLY, LICON, NPC, NOTE = (65, 20), (66, 20), (66, 44), (95, 20), (83, 44); M4, V4, M5 = (71, 20), (71, 44), (72, 20)
FILL = {(23, 28): DIFF, (28, 28): POLY, (56, 28): (67, 20), (36, 28): (68, 20), (41, 28): (69, 20), (34, 28): (70, 20), (51, 28): M4, (59, 28): M5}     # each fill, and the wires of its layer
OUTLINE = {(235, 4), (81, 14)}      # the chip's and the core's outlines: no mask
PINS = ["clk", "rst_n"] + ["%s[%d]" % (n, i) for n in ("ui_in", "uio_in") for i in range(8)], ["%s[%d]" % (n, i) for n in ("uo_out", "uio_out", "uio_oe") for i in range(8)]
class Blind(Exception): pass
def one(xs, what):
    xs = list(xs)
    if len(xs) != 1: raise Blind("%d times %s, not once" % (len(xs), what))
    return xs[0]
def shapes(cell, layer, t=db.Trans()):
    i = cell.layout().find_layer(*layer); return db.Region() if i is None else db.Region(cell.begin_shapes_rec(i)).transformed(t)
def labels(cell, layer, t=db.Trans()):
    i = cell.layout().find_layer(*layer)
    return [] if i is None else sorted((s.shape().text_string, *(lambda p: (p.x, p.y))(t * (s.trans() * db.Point(s.shape().text.x, s.shape().text.y)))) for s in cell.begin_shapes_rec(i) if s.shape().is_text())
def layers(*lys): return sorted({(i.layer, i.datatype) for y in lys for i in y.layer_infos()})
def differ(a, b): return [l for l in layers(a.layout(), b.layout()) if not (shapes(a, l) ^ shapes(b, l)).is_empty() or labels(a, l) != labels(b, l)]
def places(cell):
    """each place of the cell with the kind that stands there; the shuttle's build puts something before a kind's name"""
    for i in cell.each_inst():
        for a in range(max(1, i.na)):
            for b in range(max(1, i.nb)):
                t = db.Trans(i.a * a + i.b * b) * i.trans; yield str(t), t, re.sub(r"^.*(?=sky130_)", "", i.cell.name)
class Chip:
    def __init__(self, d):
        self.ly = db.Layout(); self.ly.read(str(d / "caravel_2609b730.oas")); self.top = self.ly.top_cell(); self.old = db.Layout(); self.old.read(str(d / (NAME + ".oas")))
        self.fill = db.Layout(); self.fill.read(str(d / (NEWFILL + ".gds"))); self.sent = self.old.cell(NAME)
        if {self.ly.dbu, self.old.dbu, self.fill.dbu} != {0.001}: raise Blind("another unit")
        with zipfile.ZipFile(d / "shuttle_index.zip") as z: self.index = json.loads(z.read("shuttle_index.json"))["projects"]
        self.wrap = one((c for c in self.ly.each_cell() if c.name.endswith("openframe_project_wrapper")), "the frame of the tiles")
        self.mux = one((c for c in self.ly.each_cell() if c.name.endswith("_tt_mux")), "the multiplexer's cell")
        self.inst = one((i for i in self.wrap.each_inst() if i.cell.name.endswith(NAME)), "our tile in the frame"); self.tile = self.inst.cell
def tile(c):
    if len([1 for p in c.tile.each_parent_inst()]) != 1 or c.inst.is_regular_array(): return "the tile is there more than once", ""
    gate = shapes(c.fill.cell(NEWFILL), POLY) & shapes(c.fill.cell(NEWFILL), DIFF); decap = c.old.cell(DECAP); new = c.fill.cell(NEWFILL)
    gone = [l for l in layers(c.old, c.fill) if not (shapes(decap, l) - shapes(new, l)).is_empty() or labels(decap, l) != labels(new, l)]; more = [l for l in layers(c.old, c.fill) if not (shapes(new, l) - shapes(decap, l)).is_empty()]
    if more or not gate.is_empty() or not set(gone) <= {POLY, LICON, NPC, NOTE}: return "newfill_3 is not decap_3 without its gates: less on %s, more on %s" % (gone, more), ""
    was = {s: k for s, _, k in places(c.sent)}; swapped = [(s, t) for s, t, k in places(c.tile) if k == NEWFILL]
    wrong = sorted({was.get(s, "nothing") for s, _ in swapped} - {DECAP})
    if wrong: return "newfill_3 stands where the submitted tile has %s" % ", ".join(wrong), ""
    at = {s for s, _ in swapped}; mine = c.old.dup(); top = mine.cell(NAME); put = mine.create_cell(NEWFILL); put.copy_tree(new)
    for i in list(top.each_inst()):
        if i.is_regular_array(): raise Blind("the submitted tile has an array of cells")
        if i.cell.name == DECAP and str(i.trans) in at: i.cell = put
    bad = differ(c.tile, top)
    return ("other shapes or labels on the layers %s" % bad if bad else ""), "%d cells; %d of the %d decap_3 are newfill_3 in the chip; every other shape on %d layers is the submitted one" % (len(was), len(at), sum(k == DECAP for k in was.values()), len(layers(c.old)))
def frame(c):
    """where the tile stands in the chip, and what the chip draws there without it"""
    t = db.Trans(); x = c.tile
    while x.cell_index() != c.top.cell_index(): p = one(x.each_parent_inst(), "the cell " + x.name); t = p.child_inst().trans * t; x = c.ly.cell(p.parent_cell_index())
    box = c.tile.bbox().transformed(t)
    def outside(l):
        i = c.ly.find_layer(*l)
        if i is None: return db.Region()
        r = db.RecursiveShapeIterator(c.ly, c.top, i, box, True); r.unselect_cells([c.tile.cell_index()]); return db.Region(r)
    return t, outside
def wires(c):
    t, outside = frame(c); there = [l for l in layers(c.ly) if not outside(l).is_empty()]; odd = [l for l in there if l not in {M4, V4, M5} | OUTLINE | set(FILL)]
    if odd: return "the chip draws on %s inside the tile" % odd, ""
    own = shapes(c.tile, M4, t).merged(); names = collections.defaultdict(set); signals = [n for p in PINS for n in p] + ["ena"]
    for n, x, y in labels(c.tile, (71, 5), t):
        for p in own & db.Region(db.Box(x - 5, y - 5, x + 5, y + 5)): names[(x, y)] = n
    def on(region):
        """the names of the tile's nets under these shapes; a piece of metal 4 without a label is ?"""
        hit = own.interacting(region); out = set()
        for p in hit.each(): out |= {n for (x, y), n in names.items() if p.bbox().contains(db.Point(x, y)) and p.inside(db.Point(x, y))} or {"?"}
        return out
    seen = collections.Counter(); bad = []
    for p in outside(M4).merged().each():
        n = on(db.Region(p)); seen[" and ".join(sorted(n)) or "nothing"] += 1
    bad += ["a piece of metal 4 on %s" % n for n in sorted(seen) if n not in signals + ["VPWR", "VGND"]] + ["%s has %d pieces" % (n, seen[n]) for n in signals if seen[n] != 1]
    via = outside(V4); strips = collections.Counter()
    for p in outside(M5).merged().each(): strips[" and ".join(sorted(on(via & db.Region(p)))) or "nothing"] += 1
    bad += ["a strip of metal 5 reaches %s" % n for n in sorted(strips) if n not in ("VPWR", "VGND", "nothing")] + ["no strip of metal 5 for %s" % n for n in ("VPWR", "VGND") if not strips[n]]
    count = 0
    for f, w in FILL.items():
        r = outside(f); count += r.count(); hit = r.interacting(shapes(c.tile, w, t) + outside(w)).count()
        if hit: bad.append("fill on a wire of layer %d/%d" % w)
    return "; ".join(bad[:4]), "%d signal pins with one wire each; metal 4 on VPWR %d, on VGND %d; strips of metal 5 on VPWR %d, on VGND %d; %d pieces of fill touch nothing" % (len(signals), seen["VPWR"], seen["VGND"], strips["VPWR"], strips["VGND"], count)
def port(c):
    """the multiplexer and its place that our 43 pins are wired to"""
    box = c.inst.bbox(); m4 = c.ly.layer(*M4); mine = labels(c.tile, (71, 5), c.inst.trans)
    metal = db.Region(db.RecursiveShapeIterator(c.ly, c.wrap, m4, box.enlarged(20000, 60000), True)).merged(); got = {}; muxes = [i for i in c.wrap.each_inst() if i.cell_index == c.mux.cell_index() and i.bbox().enlarged(3000, 3000).touches(box)]
    theirs = [(n, x, y, k) for k, i in enumerate(muxes) for l in ((71, 5), (71, 16)) for n, x, y in labels(c.mux, l, i.trans)]
    for p in metal.interacting(db.Region([db.Box(x - 5, y - 5, x + 5, y + 5) for n, x, y in mine if n not in ("VPWR", "VGND")])).each():
        inside = lambda x, y: p.bbox().contains(db.Point(x, y)) and p.inside(db.Point(x, y))
        a = {n for n, x, y in mine if inside(x, y)}; b = {(n, k) for n, x, y, k in theirs if inside(x, y)}
        if len(a) != 1 or len(b) != 1: return "one wire on %s and %s" % (sorted(a), sorted(b)), None
        got[a.pop()] = b.pop()
    e = got.get("ena"); m = re.fullmatch(r"um_ena\[(\d+)\]", e[0]) if e else None
    if not m: return "the pin ena is not wired to a port um_ena", None
    s, k = int(m.group(1)), e[1]; want = {"ena": e, **{n: ("um_iw[%d]" % (18 * s + j), k) for j, n in enumerate(PINS[0])}, **{n: ("um_ow[%d]" % (24 * s + j), k) for j, n in enumerate(PINS[1])}}
    bad = sorted(n for n in want.keys() | got.keys() if want.get(n) != got.get(n))
    return ("; ".join("%s is wired to %s" % (n, got.get(n, ("nothing",))[0]) for n in bad[:3])), (s, muxes[k])
def number(c, inst):
    """the four wires that tie a multiplexer's number, followed from its pins addr to its pins k_one and k_zero"""
    M = [(68, 20), (69, 20), (70, 20), (71, 20)]; pins = [(n, m, x, y) for m in range(4) for d in (5, 16) for n, x, y in labels(c.mux, (M[m][0], d), inst.trans) if n.startswith(("addr", "k_"))]
    box = db.Box()
    for _, _, x, y in pins: box += db.Point(x, y)
    box = box.enlarged(40000, 40000); skip = [x.cell_index() for x in c.ly.each_cell() if x.hierarchy_levels() > 0 and x.cell_index() != c.wrap.cell_index() and "via" not in x.name.lower()]
    def drawn(l):
        r = db.RecursiveShapeIterator(c.ly, c.wrap, c.ly.layer(*l), box, True); r.unselect_cells(skip); return db.Region(r)
    metal = [(drawn(l) + db.Region([s.polygon.transformed(inst.trans) for s in c.mux.shapes(c.ly.layer(l[0], 16)).each() if not s.is_text()])).merged() for l in M]
    node = [(m, p) for m in range(4) for p in metal[m].each()]; up = list(range(len(node)))
    def root(j):
        while up[j] != j: j = up[j]
        return j
    at = lambda m, p: [j for j, (k, q) in enumerate(node) if k == m and q.bbox().contains(p) and q.inside(p)]
    for m in range(3):
        for v in drawn((M[m][0], 44)).merged().each():
            hit = at(m, v.bbox().center()) + at(m + 1, v.bbox().center())
            for j in hit[1:]: up[root(j)] = root(hit[0])
    nets = collections.defaultdict(set)
    for n, m, x, y in pins:
        for j in at(m, db.Point(x, y)): nets[root(j)].add(n)
    bits = {}
    for s in nets.values():
        for n in s:
            if n.startswith("addr"): bits.setdefault(n, set()).update(s & {"k_one", "k_zero"})
    if sorted(bits) != ["addr[%d]" % i for i in range(4)] or any(len(b) != 1 for b in bits.values()): return None
    return sum(1 << i for i in range(4) if bits["addr[%d]" % i] == {"k_one"})
def address(c):
    bad, where = port(c)
    if bad: return "PORT: " + bad, ""
    place, inst = where; n = number(c, inst)
    if n is None: return "the number of the multiplexer is not tied", ""
    upper = inst.bbox().center().y > c.wrap.bbox().center().y; a = (n << 6) + (32 if upper else 0) + place; says = one((p["address"] for p in c.index if p["macro"] == NAME), "our tile in the index")
    text = "all 43 pins at place %d of the multiplexer number %d in the %s half: 64 * %d + %d + %d = %d; the shuttle's index says %d" % (place, n, "upper" if upper else "lower", n, 32 if upper else 0, place, a, says)
    return ("" if a == says else text), text
ASK = {"TILE": tile, "WIRES": wires, "ADDRESS": address}
def nudge(c): s = next(c.tile.shapes(c.ly.layer(69, 20)).each()); s.transform(db.Trans(5, 0))
def become(c, a, b): kind = lambda x: next(i for i in c.tile.each_inst() if i.cell.name.endswith(x)); i, j = kind(a), kind(b); i.cell = j.cell
def other(c): become(c, "sky130_fd_sc_hd__nand2_2", "sky130_fd_sc_hd__nor2_2")
def hole(c): become(c, "sky130_fd_sc_hd__and2_1", NEWFILL)
def pin(c, n): return one([db.Point(x, y) for m, x, y in labels(c.tile, (71, 5), c.inst.trans) if m == n], n)
def bridge(c): a, b = pin(c, "ui_in[0]"), pin(c, "ui_in[1]"); c.wrap.shapes(c.ly.layer(*M4)).insert(db.Box(a.x - 50, a.y - 50, b.x + 50, b.y + 50))
def cut(c):
    p = pin(c, "uo_out[3]"); s = one([s for s in c.wrap.shapes(c.ly.layer(*M4)).each_touching(db.Box(p.x - 200, p.y - 2000, p.x + 200, p.y + 2000)) if not s.is_text()], "a wire at uo_out[3]"); c.wrap.shapes(c.ly.layer(*M4)).erase(s)
def supply(c):
    box = c.inst.bbox(); by = {n: [db.Point(x, y) for m, x, y in labels(c.tile, (71, 5), c.inst.trans) if m == n] for n in ("VPWR", "VGND")}
    strip = next(s for s in c.wrap.shapes(c.ly.layer(*M5)).each_touching(box) if any(not (db.Region(v.polygon) & db.Region(s.polygon)).is_empty() and v.bbox().left - 900 < p.x < v.bbox().right + 900 for v in c.wrap.shapes(c.ly.layer(*V4)).each_touching(s.bbox() & box) for p in by["VGND"]))
    x = by["VPWR"][5].x; y = strip.bbox().center().y; c.wrap.shapes(c.ly.layer(*V4)).insert(db.Box(x - 400, y - 400, x + 400, y + 400))
def dirt(c): s = next(s for s in c.tile.shapes(c.ly.layer(69, 20)).each()); t, _ = frame(c); b = s.bbox().transformed(t); c.top.shapes(c.ly.layer(41, 28)).insert(db.Box(b.left, b.bottom, b.left + 200, b.bottom + 200))
def tie(c):
    for l in ((70, 5), (70, 16)):
        for s in c.mux.shapes(c.ly.layer(*l)).each():
            if s.is_text() and s.text_string in ("k_one", "k_zero"): s.text_string = {"k_one": "k_zero", "k_zero": "k_one"}[s.text_string]
FAULTS = [("TILE", nudge, "one wire of the tile is moved by 5 nm"), ("TILE", other, "one NAND of the tile is a NOR"), ("TILE", hole, "the cell without a gate stands where an AND was"),
          ("WIRES", bridge, "a piece of metal joins the pins ui_in[0] and ui_in[1]"), ("WIRES", cut, "the wire to the pin uo_out[3] is taken out"), ("WIRES", supply, "a strip of the ground has a via to the supply"),
          ("WIRES", dirt, "a piece of fill lies on a wire"), ("ADDRESS", tie, "the ones and zeros that tie the multiplexer's number are exchanged")]
def run(k):
    """in a process of its own, with the chip as it was read: the questions, or one fault and all the questions"""
    try:
        if isinstance(k, str): return ASK[k](CHIP)
        FAULTS[k][1](CHIP); return {q: f(CHIP)[0] for q, f in ASK.items()}
    except (Blind, StopIteration, RuntimeError) as e: return "%s: %s: %s" % (k if isinstance(k, str) else "fault: " + FAULTS[k][2], type(e).__name__, e)
def main(d):
    global CHIP
    for f, (url, sha) in FILES.items():
        if not (d / f).exists(): (d / f).write_bytes(urllib.request.urlopen(url + f, timeout=120).read())
        if hashlib.sha256((d / f).read_bytes()).hexdigest() != sha: raise Blind("%s is not sha256 %s" % (f, sha))
    CHIP = Chip(d); good = True
    with multiprocessing.get_context("fork").Pool(min(4, os.cpu_count() or 1), maxtasksperchild=1) as pool: out = pool.map(run, [*ASK, *range(len(FAULTS))], chunksize=1)
    blind = [o for o in out if isinstance(o, str)]
    if blind: raise Blind("; ".join(blind))
    def tell(ok, title, what):
        nonlocal good; good &= ok; print("%s %-82s %s" % ("ok " if ok else "BAD", title, what), flush=True)
    for (q, title), (bad, what) in zip({"TILE": "THE TILE IN THE SHUTTLE'S CHIP IS THE SUBMITTED ONE BUT FOR DECOUPLING CELLS", "WIRES": "THE CHIP TOUCHES IT AT ITS PINS AND SUPPLIES ONLY", "ADDRESS": "IT STANDS AT THE ADDRESS THAT THE INDEX GIVES"}.items(), out): tell(not bad, title, bad or what)
    for (q, _, title), said in zip(FAULTS, out[len(ASK):]): tell(bool(said[q]) and (q == "WIRES" or not said["WIRES"]) and (q == "TILE" or not said["TILE"]), "fault: " + title, "%s: %s" % (q, said[q] or "not seen"))
    print("AS IT SHOULD BE" if good else "NOT AS IT SHOULD BE"); return 0 if good else 1
if __name__ == "__main__":
    sys.stdout.reconfigure(errors="backslashreplace"); rc = 2
    try:
        if sys.argv[1:]: raise Blind("usage: shuttle.py")
        if os.environ.get("FILES"): rc = main(pathlib.Path(os.environ["FILES"]).resolve())
        else:
            with tempfile.TemporaryDirectory() as d: rc = main(pathlib.Path(d))
    except (Blind, OSError, KeyError, ValueError, RuntimeError, StopIteration) as e: print("COULD NOT LOOK: %s: %s" % (type(e).__name__, e)); rc = 2
    sys.exit(rc)
