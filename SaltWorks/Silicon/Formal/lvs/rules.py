#!/usr/bin/env python3
"""The submitted layout keeps the drawing rules of the public KLayout deck for its process: how wide a wire is, how far it stands from the next, how much metal lies round a via.

lvs.py proves that the shapes are the netlist's; it says nothing of a wire that is too thin to be made. Here KLayout asks the rules of the file that the shuttle took. The rules are the
deck that Tiny Tapeout's own check of every tile runs (sky130A_mr.drc, release 2026.03.30), with the switches and the one thread that it uses. The shuttle took this release two months
after our tile was submitted; it asks more than the one before.
A run of a deck that marks no place proves little by itself: with none of its switches on it ends just as well, and on an empty layout too. So the rules that were asked are counted, and
the shapes that the deck read are held, layer by layer, against the shapes of the file: for the contacts and vias the very number, for the others no fewer, since KLayout cuts a shape with
many corners into several. The layers of the file that the deck never reads are named in the output. So is how many of the deck's own layers the file has no shape on: a rule of such a layer
has nothing to measure here and says nothing of the tile. And a wire at a slant passes the deck, which looks at the corners of a shape and not at its
direction: the direction of every edge is looked at here.
CONTROLS: a window of the tile, 30 um wide, as it is, and once more with ten faults at ten places: a wire too thin, two wires too close, a via with too little metal round it, a via too long,
a contact on no wire, a piece of metal too small, a filler cell gone, a strip of poly too thin, a shape off the grid and a wire at a slant. Nine must each be marked at
its place by the rule of its own name and by no other; the tenth, the wire at a slant, no rule may mark, and the look at the edges must find it. Nothing may be marked elsewhere. A copy of the window with one cell turned by 30 degrees must be refused.

usage: rules.py      klayout and python3 with klayout: both are in the flow's own container, see .github/workflows/links.yml. OAS, DECK: the layout and the deck; without them they are
fetched. Both are held to their hashes. Two minutes. OUT: keep the reports there.
exit 0: as it should be · 1: something came out otherwise · 2: it could not look
WHAT IT IS NOT: all rules of the process, nor all that Tiny Tapeout's check asks: that runs magic's rules too. Among others the deck has none on how far poly reaches past a transistor, a diffusion past a gate, or an n-well or an implant round a diffusion; on
how far a well or poly stands from a diffusion, or how much diffusion or poly lies round a contact; on antennas (antennas.py asks for those), on latch-up, on how even the metal is. Five of its names stay unasked, as they do at the
shuttle: metal that is tied to nothing. The foundry's own deck is not public. Nor is it the chip round the tile."""
import collections, os, pathlib, re, sys, tempfile, urllib.request
from concurrent.futures import ThreadPoolExecutor
try: import klayout.db as db, klayout.rdb as rdb
except ImportError as e: print("COULD NOT LOOK: %s: %s" % (type(e).__name__, e)); sys.exit(2)
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent)); import lvs
from lvs import TOP, Blind, put, take
DECK_URL = "https://raw.githubusercontent.com/TinyTapeout/tt-support-tools/99c4347235617ea2d093e1cb466e703728c198ad/precheck/tech-files/sky130A_mr.drc"
DECK = "86e259de63a31934e59f6eebfdb201ad039ab63ae80ad88282d63db5621d1969"
ASKED = {"feol": 101, "beol": 92, "offgrid": 75}       # the parts of the deck, and how many rules each asks with the shuttle's switches. The shuttle sets no `seal`, and the deck takes that for yes
UNASKED = {"m%d.x" % n for n in range(1, 6)}
CUTS = {(m, 44) for m in range(66, 71)}                # the contacts and the vias; KLayout cuts a shape with many corners into several, and never one of these
POLY, MCON, M1, VIA, M2 = (66, 20), (67, 44), (68, 20), (68, 44), (69, 20)
WINDOW = db.Box(60000, 60000, 90000, 90000)
def free(cell, layers, box, room):
    """the place is empty: no shape of these layers within ROOM of the box"""
    for l in layers:
        if not (lvs.shapes(cell, l) & db.Region(db.Box(*box).enlarged(room, room))).is_empty(): raise Blind("the place %s is not free on %s" % (box, l))
def new(layer, box, room, also=()):
    def f(y): free(y.top_cell(), (layer, *also), box, room); put(y.top_cell(), layer, box)
    return f
def bite(layer, box):
    """the box is cut out of the wires that the chip draws on this layer"""
    def f(y):
        s = y.top_cell().shapes(y.layer(*layer)); b = db.Region(db.Box(*box)); hit = [x for x in s.each() if not x.is_text() and not (db.Region(x.polygon) & b).is_empty()]
        r = db.Region([x.polygon for x in hit]).merged()
        if not (b - r).is_empty(): raise Blind("there is no wire at %s on %s" % (box, layer))
        for x in hit: s.erase(x)
        s.insert(r - b)
    return f
def contact(y):
    new(M1, (87565, 63050, 87965, 63450), 200, [(67, 20), MCON])(y); put(y.top_cell(), MCON, (87680, 63165, 87850, 63335))
def longer(y):
    take(y.top_cell(), VIA, (60535, 62485, 60685, 62635)); put(y.top_cell(), VIA, (60535, 62485, 60695, 62635))
def gone(y):
    hit = [i for i in y.top_cell().each_inst() if i.bbox() == db.Box(64210, 81360, 65510, 84560)]
    if [i.cell.name for i in hit] != [lvs.HD + "fill_2"]: raise Blind("the filler cell is not at its place")
    hit[0].delete()
def slant(y):
    free(y.top_cell(), [M1], (68770, 68880, 69470, 69580), 200); y.top_cell().shapes(y.layer(*M1)).insert(db.Polygon([db.Point(68770 + a, 68880 + b) for a, b in ((300, 0), (700, 300), (400, 700), (0, 400))]))
# the fault, its place, how it is made, and the names of the rules that must mark it
FAULTS = [("a wire of metal 1 is 0.005 um too thin over 0.3 um", (79000, 79660, 79300, 79800), bite(M1, (79000, 79795, 79300, 79800)), {"MR_met1.WID.1"}),
          ("a piece of metal 2 stands 0.005 um too close to a wire", (73225, 78545, 73760, 78945), new(M2, (73225, 78545, 73625, 78945), 130), {"m2.2"}),
          ("a via has 0.005 um too little metal 1 at one side", (81030, 75180, 81350, 75440), bite(M1, (81030, 75180, 81350, 75185)), {"MR_via1.ENC.1"}),
          ("a via is 0.01 um too long, and so too close to the next", (60535, 62485, 60855, 62635), longer, {"via.1a_b", "via.2"}),
          ("a contact stands where no wire of the lowest layer is", (87565, 63050, 87965, 63450), contact, {"MR_mcon.CON.10"}),
          ("a piece of metal 1 is too small", (63710, 66560, 63910, 66760), new(M1, (63710, 66560, 63910, 66760), 200), {"MR_met1.AR.1"}),
          ("a filler cell is gone, and the well has a gap", (64210, 81360, 65510, 84560), gone, {"MR_nwell.SP.1"}),
          ("a strip of poly is 0.005 um too thin", (66815, 64155, 66960, 64755), new(POLY, (66815, 64155, 66960, 64755), 210, [(65, 20), (65, 44), (66, 44)]), {"MR_poly.WID.2"}),
          ("a piece of metal 1 stands 0.001 um off the grid", (78431, 71940, 78831, 72340), new(M1, (78431, 71940, 78831, 72340), 200), {"m1_OFFGRID"}),
          ("a piece of metal 1 stands at a slant", (68770, 68880, 69470, 69580), slant, set())]
def window(ly):
    """the tile without the cells and shapes that do not touch the window; what touches it stays whole"""
    y = ly.dup(); top = y.top_cell()
    for i in [i for i in top.each_inst() if not i.bbox().touches(WINDOW)]: i.delete()
    for l in y.layer_indexes():
        s = top.shapes(l)
        for x in [x for x in s.each() if not x.bbox().touches(WINDOW)]: s.erase(x)
    y.delete_cells([c.cell_index() for c in y.top_cells() if c.cell_index() != top.cell_index()]); return y
def turned(ly):
    """the same with one cell turned by 30 degrees"""
    y = ly.dup(); next(y.top_cell().each_inst()).transform(db.ICplxTrans(1, 30, False, 0, 0)); return y
def slants(ly):
    """how many edges of shapes are neither level nor upright nor halfway between; a cell may be turned by right angles only, and not scaled"""
    n = 0
    for c in ly.each_cell():
        if any(i.is_complex() for i in c.each_inst()): raise Blind("%s holds a cell at a slant or to another scale" % c.name)
        for l in ly.layer_indexes():
            r = db.Region(); r.insert(c.shapes(l)); n += r.edges().with_angle(db.Edges.OrthoDiagonalEdges, True).count()
    return n
def ask(d, text, layout, part):
    """one part of the deck: the names of its rules, the places it marks with their rule, in units of 0.001 um, and how many shapes it read on each layer"""
    d.mkdir(parents=True, exist_ok=True); rep = d / (part + ".lyrdb")
    out = lvs.sh(d / (part + ".log"), d, "klayout", "-b", "-r", d.parent / "deck.drc", "-rd", "input=%s" % layout, "-rd", "top_cell=" + TOP, "-rd", "report=%s" % rep, "-rd", "thr=1", "-rd", part + "=true")
    if not rep.exists(): raise Blind("KLayout wrote no report: %s" % (d / (part + ".log")))
    r = rdb.ReportDatabase("r"); r.load(str(rep)); names = []; marks = []
    for c in r.each_category():
        names.append(c.name())
        for i in r.each_item_per_category(c.rdb_id()):
            box = db.DBox()
            for v in i.each_value():
                for kind in ("polygon", "edge_pair", "edge", "box", "path"):
                    if getattr(v, "is_%s" % kind)(): box += getattr(v, kind)() if kind == "box" else getattr(v, kind)().bbox()
            marks.append((c.name(), box.to_itype(0.001)))
        if c.num_items() != sum(n == c.name() for n, _ in marks) and names.count(c.name()) == 1: raise Blind("%s: the report counts other items than it lists" % c.name())
    wild = dict(re.findall(r'^(\w+_wildcard) = "(\d+/\d+)"', text, re.M)); lines = text.split("\n"); read = {}
    for n, count in re.findall(r'"(?:input|polygons)" in: \S+?:(\d+)\s+Polygons \(raw\): (\d+) \(flat\)', out):
        m = re.match(r"\s*\w+ = (?:input|polygons)\((?:(\w+_wildcard)|(\d+), (\d+))\)", lines[int(n) - 1])
        if m: read.setdefault(tuple(map(int, wild[m[1]].split("/"))) if m[1] else (int(m[2]), int(m[3])), int(count))
    return names, marks, read
def other(read, ly):
    """where the deck read other shapes than the file has; "" if nowhere"""
    top = ly.top_cell(); out = []
    if not CUTS | {M1, M2, POLY} <= set(read): return "the deck's log does not name its layers"
    for l, n in sorted(read.items()):
        i = ly.find_layer(*l); mine = 0 if i is None else sum(not s.shape().is_text() for s in top.begin_shapes_rec(i))
        if (n != mine) if l in CUTS or not mine else n < mine: out.append("%d/%d: %d of %d" % (*l, n, mine))
    return ", ".join(out)
def never(read, ly):
    """the layers of the file, with their count of shapes, that no part of the deck reads"""
    out = []
    for i in ly.layer_indexes():
        k = ly.get_info(i); n = sum(not s.shape().is_text() for s in ly.top_cell().begin_shapes_rec(i))
        if n and (k.layer, k.datatype) not in read: out.append("%d/%d: %d" % (k.layer, k.datatype, n))
    return ", ".join(sorted(out, key=lambda s: tuple(map(int, s.split(":")[0].split("/")))))
def main(w):
    good = True
    def tell(ok, title, what):
        nonlocal good; good &= ok; print("%s %-78s %s" % ("ok " if ok else "BAD", title, what), flush=True)
    for name, sha, url, f in (("OAS", lvs.OAS, lvs.URL + ".oas", "chip.oas"), ("DECK", DECK, DECK_URL, "deck.drc")):
        own = os.environ.get(name); (w / f).write_bytes(lvs.held(pathlib.Path(own).read_bytes() if own else urllib.request.urlopen(url, timeout=60).read(), sha, url))
    text = (w / "deck.drc").read_text(); ly = lvs.read(w / "chip.oas"); cut = window(ly); bad = cut.dup()
    for _, _, plant, _ in FAULTS: plant(bad)
    lvs.write(cut, w / "window.gds"); lvs.write(bad, w / "faults.gds")
    jobs = [(n, f, p) for n, f in (("chip", "chip.oas"), ("window", "window.gds"), ("faults", "faults.gds")) for p in sorted(ASKED)] + [("none", "window.gds", "none")]
    with ThreadPoolExecutor(os.cpu_count() or 4) as e: got = dict(zip([(n, p) for n, _, p in jobs], e.map(lambda j: ask(w / j[0], text, w / j[1], j[2]), jobs)))
    names = {n for n in re.findall(r'^[^#\n]*\.output\(\s*"([^"]+)"', text, re.M)}
    def asked(n):
        """whether each part of the deck asked all its rules; "" if so"""
        have = {p: len(set(got[n, p][0])) for p in ASKED}; left = names - {r for p in ASKED for r in got[n, p][0]}
        return "" if have == ASKED and left == UNASKED else "rules asked: %s and not %s; not asked: %s" % (have, ASKED, ", ".join(sorted(left)))
    marks = {n: [m for p in ASKED for m in got[n, p][1]] for n in ("chip", "window", "faults")}
    def places(m): return "; ".join("%s at %s" % x for x in m[:4]) + (" and %d more" % (len(m) - 4) if len(m) > 4 else "")
    for n, y, title in (("chip", ly, "THE SUBMITTED LAYOUT KEEPS THE RULES"), ("window", cut, "the window of it, as it is")):
        said = [asked(n), *("%s read other shapes than the file has: %s" % (p, other(got[n, p][2], y)) for p in ASKED if other(got[n, p][2], y)), places(marks[n])]; read = got[n, "beol"][2]
        fine = "%d rules asked, no place marked; %d shapes read on %d layers" % (sum(ASKED.values()), sum(read.values()), sum(v > 0 for v in read.values()))
        tell(not any(said), title, "; ".join(s for s in said if s) or fine)
    read = {l: n for p in ASKED for l, n in got["chip", p][2].items()}
    print("    the layers of the file that the deck never reads, with their shapes: %s" % (never(read, ly) or "none"))
    print("    the deck reads %d layers, and the file has shapes on %d of them: a rule of the others has nothing to measure" % (len(read), sum(n > 0 for n in read.values())))
    tell(slants(ly) == 0, "every edge is level, upright or halfway between", "%d edges are not" % slants(ly))
    try: said = "%d edges at a slant, and no word of the cell" % slants(turned(cut)); ok = False
    except Blind as e: said = str(e); ok = True
    tell(ok, "fault: one cell is turned by 30 degrees", said)
    near = [db.Box(*box).enlarged(1000, 1000) for _, box, _, _ in FAULTS]; seen = collections.defaultdict(set); stray = []
    if any(a.touches(b) for k, a in enumerate(near) for b in near[:k]): raise Blind("two faults are at one place")
    for rule, box in marks["faults"]:
        at = [k for k, z in enumerate(near) if box.touches(z)]
        if len(at) == 1: seen[at[0]].add(rule)
        else: stray.append((rule, box))
    for k, (title, _, _, want) in enumerate(FAULTS):
        ok = seen[k] == want; what = ", ".join(sorted(seen[k])) or "no rule marks it"
        if not want: ok &= slants(bad) == 4 and slants(cut) == 0; what += "; %d edges at a slant" % slants(bad)
        tell(ok, "fault: " + title, what)
    tell(not stray and not asked("faults"), "nothing else is marked beside the ten faults", places(stray) or asked("faults") or "nothing")
    names0, marks0, _ = got["none", "none"]
    tell(not names0 and not marks0, "fault: the deck runs with none of its switches on", "it ends as if all were well, with %d rules asked: the count refuses it" % len(names0))
    said = other(got["window", "beol"][2], ly); tell(said != "", "fault: the deck reads another layout than the tile's", said[:90] + " ..." if said else "not seen")
    print("AS IT SHOULD BE" if good else "NOT AS IT SHOULD BE"); return 0 if good else 1
if __name__ == "__main__":
    rc = 2
    try:
        sys.stdout.reconfigure(errors="backslashreplace")
        if sys.argv[1:]: raise Blind("usage: rules.py")
        if os.environ.get("OUT"): W = pathlib.Path(os.environ["OUT"]).resolve(); W.mkdir(parents=True); rc = main(W)
        else:
            with tempfile.TemporaryDirectory() as d: rc = main(pathlib.Path(d).resolve())
    except Exception as e: print("COULD NOT LOOK: %s: %s" % (type(e).__name__, e)); rc = 2
    sys.exit(rc)
