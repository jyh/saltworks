#!/usr/bin/env python3
"""No wire of the submitted tile gathers more charge while it is made than the gates at its end may bear, by the foundry's public antenna rules.

A chip is made layer by layer. While the plasma cuts a layer, the metal that lies bare gathers charge, and what is joined to the gate of a transistor by then can break it. So the foundry
limits, for each layer, the area that is etched over the area of the gates that it is joined to by this layer and the ones below. A diffusion that is joined too leads charge away and raises
the limit. rules.py does not ask this. The flow that made the tile did, of the router's own list of wires and an outline of each cell; here KLayout reads nothing but the shapes of the file
that the shuttle took.
The numbers are the foundry's: table Ig of the public documentation of the process, fetched and held to its hash. For a wire the etched area is its rim times the thickness of the layer,
for a contact or via its cut. The limit is ratio + K x (area of the diffusion in um2) + bonus, the last two only where a diffusion is joined. The table lets a net off that is tied to the
substrate; here no net is let off.
CONTROLS, at the numbers of the table itself: it gives the greatest length of a wire and the greatest number of contacts for a gate of 1 um2, with no diode and with one of 1 um2. For each
rule such a net is drawn: at the table's number it must pass, and a little beyond it must break the rule of its own name and no other. A diode that is joined one layer too late must not
help. And the tile without the diffusions of the diode cells that the flow put in must break the rules (their metal stays, because some wires run through it).

usage: antennas.py     python3 with klayout: it is in the flow's own container, see .github/workflows/links.yml. OAS, TABLE: the layout and the table; without them they are fetched. Both are held
to their hashes. A minute on a hosted runner.
exit 0: as it should be · 1: something came out otherwise · 2: it could not look
WHAT IT IS NOT: the chip round the tile. The wires at the tile's pins go on there, and what they gather is not counted here; of it pins.py counts metal 4 alone. Nor does it say that a wire within the rules did no harm."""
import csv, hashlib, io, os, pathlib, re, sys, urllib.request
try: import klayout.db as db
except ImportError as e: print("COULD NOT LOOK: %s: %s" % (type(e).__name__, e)); sys.exit(2)
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent)); import lvs
from lvs import Blind
TABLE_URL = "https://raw.githubusercontent.com/google/skywater-pdk/7198cf647113f56041e02abf3eb623692820c5e1/docs/rules/antenna/table-Ig-antenna-rules-s8p12.csv"
TABLE = "fb84ff4f7c8e6d848b693508a412587b5fcc7f4c1724424c9b7fa2ea9e1a2c7d"
DIFF, TAP, NWELL, POLY = (65, 20), (65, 44), (64, 20), (66, 20)
# the layers as they are made: the name in the table's first column, the layer of the file, the words of its row of examples, and for the examples the least width of a wire, or the side of a cut, in 0.001 um
MADE = [("poly", POLY, "length of Poly", 150), ("licon", (66, 44), "number of Licons", 170), ("li", (67, 20), "length of LI", 170), ("mcon", (67, 44), "number of Mcon", 170),
        ("met1", (68, 20), "length of Met1", 140), ("via", (68, 44), "number of Via", 150), ("met2", (69, 20), "length of Met2", 140), ("via2", (69, 44), "number of Via2", 200),
        ("met3", (70, 20), "length of Met3", 300), ("via3", (70, 44), "number of Via3", 200), ("met4", (71, 20), "length of Met4", 300)]
CUTS = {"licon", "mcon", "via", "via2", "via3"}
LISTED = -1.0         # KLayout is asked with the limit 0, less this times a diffusion: so it lists every net, and the foundry's limit is worked out here. A factor of 0 would leave out each net with a diffusion
ABSENT = {"via4": (71, 44), "met5": (72, 20)}          # the tile has no shape there, and that is asked
DIODE = lvs.HD + "diode_2"
def table(text):
    """{name: (thickness or None for a cut, ratio, K, bonus)} and {words of a row of examples: (with no diode, with one of 1 um2 or None)}"""
    rules, most = {}, {}; num = lambda s: None if s in ("n/a", "") else float(s)
    for r in csv.reader(io.StringIO(text)):
        m = re.fullmatch(r"\.?(\w+)\.1", r[0])
        if m and r[2] in ("Vertical", "Horizontal"):
            if (r[2] == "Vertical") != bool(r[3]): raise Blind("the table's row %s has no thickness, or one too many" % r[0])
            rules[m[1]] = (num(r[3]), float(r[4]), num(r[5]) or 0.0, num(r[6]) or 0.0)
        m = re.match(r"Max ((?:length|number) of \w+)", r[0])
        if m: most[m[1]] = (int(r[2]), None if r[4] == "n/a" else int(r[4]))
    if set(rules) != {n for n, *_ in MADE} | set(ABSENT) or not {w for _, _, w, _ in MADE} <= set(most): raise Blind("the table has other rows: %s; %s" % (sorted(rules), sorted(most)))
    return rules, most
def ask(ly, rules):
    """for each layer, as it is made: every net that has a gate and something of this layer, as (part of the limit, gate um2, etched um2, diffusion um2, place); and the area of all gates"""
    top = ly.top_cell(); net = db.LayoutToNetlist(db.RecursiveShapeIterator(ly, top, [])); L = lambda l, n: net.make_layer(ly.layer(*l), n)
    diff, tap, well, poly = L(DIFF, "diff"), L(TAP, "tap"), L(NWELL, "nwell"), L(POLY, "poly"); gate = poly & diff; body = (tap - poly) - well; lead = ((diff + tap) - poly - body).merged()
    for r, n in ((gate, "gate"), (body, "body"), (lead, "lead")): net.register(r, n)
    for r in (poly, gate): net.connect(r)
    net.connect(poly, gate); out = {}; below = poly
    for name, layer, _, _ in MADE:
        thick, ratio, k, bonus = rules[name]
        if name == "licon": cut = L(layer, "licon"); new = cut & poly; net.register(new, "licon_poly"); net.connect(new); net.connect(poly, new)      # no wire joins a diffusion yet
        elif name != "poly":
            new = L(layer, name); net.connect(new)
            if name == "li":
                for r in (cut, lead, body): net.connect(r)
                for a, b in ((below, cut), (cut, lead), (cut, body), (cut, new)): net.connect(a, b)
            else: net.connect(below, new)
        else: new = poly
        net.extract_netlist(); said = db.Texts(); led = name not in ("poly", "licon")
        net.antenna_check(gate, 1.0, 0.0, new, 0.0 if thick else 1.0, thick or 0.0, 0.0, [[lead, LISTED]] if led else [], said); rows = []
        for t in said.each():
            v = dict(re.findall(r"(\w+): \(?([-+.\de]+)", t.string)); got = v.get("ametal_eff" if thick else "ametal")
            if got is None or "agate" not in v or led != ("adiodes" in v): raise Blind("KLayout speaks otherwise here: %s" % t.string)
            g, e, d = float(v["agate"]), float(got), float(v.get("adiodes", 0)); rows.append((e / g / (ratio + (k * d + bonus if d > 0 else 0)), g, e, d, t.trans.disp))
        out[name] = rows; below = new
    return out, gate.area() * ly.dbu ** 2
HELD = ("met1", 0.90, {"met1": 4, "met3": 8}, 5.7)        # what the page says: the nearest net, its part of the limit; and without the diode cells the nets above, layer by layer, and the worst of them
def over(got): return {n: [r for r in rows if r[0] > 1] for n, rows in got.items() if any(r[0] > 1 for r in rows)}
def drawn(most):
    """the examples of the table as one layout, a net to a row: [(title, the rule that must be broken or "")]"""
    ly = db.Layout(); ly.dbu = 0.001; c = ly.create_cell("examples"); say = []; layers = {n: l for n, l, _, _ in MADE}; order = [n for n, *_ in MADE]; side = {n: s for n, _, _, s in MADE}
    put = lambda l, x, y, w, h: lvs.put(c, l, (x, y, x + w, y + h))
    def pad(y, upto, x=1200):
        """a gate of 1 um2 and a small pile of contacts and wires on its poly, up to this layer"""
        for n in order[1:order.index(upto) + 1]:
            s = side[n]; cut = n in CUTS; put(layers[n], x + (400 - s) // 2 if cut else x, y + (400 - s) // 2 if cut else y, s if cut else 400, s if cut else 400)
    def net(title, name, count, diode, want, late=False):
        y = 40000 * len(say); put(DIFF, 0, y, 1000, 1000); put(POLY, 0, y, 1000, 1000); say.append((title, want)); k = order.index(name)
        if name in CUTS:                                              # a plate below, COUNT cuts in it, and for one that must pass the layers under the plate
            s, across = side[name], 60; under = order[k - 1]; w, h = across * 2 * s + s, -(-count // across) * 2 * s + s
            if under == "poly": put(POLY, 1000, y, w + 200, h)
            else: put(POLY, 1000, y, 800, 1000); pad(y, order[k - 1]); put(layers[under], 1200, y, w, h)
            for i in range(count): put(layers[name], (1000 if under == "poly" else 1200) + s + i % across * 2 * s, y + s + i // across * 2 * s, s, s)
        elif name == "poly": put(POLY, 1000, y, count * 1000, side[name])
        else: put(POLY, 1000, y, 800, 1000); pad(y, order[k - 1]); put(layers[name], 1200, y, count * 1000, side[name]); put(layers[name], 1200, y, 400, 400)
        if diode:                                                     # joined by the lowest wire; or, too late, by the layer over this one
            put(DIFF, -3000, y, 1000, 1000); put(layers["licon"], -2585, y + 115, 170, 170)
            if not late: put(layers["li"], -2700, y, 4300, 400); put(POLY, 1000, y, 800, 1000) if name == "li" else None
            else:
                x = -2700; pad(y, order[k + 1], x)
                for n in (order[k + 1], order[k + 2]): put(layers[n], 1200 + (125 if n in CUTS else 0), y + (125 if n in CUTS else 0), *((side[n],) * 2 if n in CUTS else (400, 400)))
                put(layers[order[k + 2]], x, y, 4300, 400); pad(y, order[k + 1], x)
    for name, _, words, _ in MADE:
        for diode, n in enumerate(most[words]):
            if n is None: continue
            more = n + 1 if name in CUTS else n + 10                  # the table rounds a length down to 5 um
            for count, want in ((n, ""), (more, name)): net("%s %d%s" % (words, count, " with a diode" if diode else ""), name, count, diode, want)
    n = most["length of Met1"][0] + 10; net("length of Met1 %d with a diode that metal 2 joins" % n, "met1", n, 1, "met1", late=True)
    return ly, say
def job(a):
    kind, path, rules, most = a
    if kind == "examples": ly, say = drawn(most); return ask(ly, rules), say
    ly = lvs.read(path); top = ly.top_cell(); note = [n for n, l in ABSENT.items() if ly.find_layer(*l) is not None and not lvs.shapes(top, l).is_empty()]
    if kind == "bare":
        gone = [i for i in top.each_inst() if i.cell.name == DIODE]; note = len(gone)
        for c in {i.cell.cell_index() for i in gone}: ly.cell(c).shapes(ly.layer(*DIFF)).clear()
    return ask(ly, rules), note
def main():
    good = True
    def tell(ok, title, what):
        nonlocal good; good &= ok; print("%s %-78s %s" % ("ok " if ok else "BAD", title, what), flush=True)
    def file(name, sha, url):
        own = os.environ.get(name); return lvs.held(pathlib.Path(own).read_bytes() if own else urllib.request.urlopen(url, timeout=60).read(), sha, url)
    rules, most = table(file("TABLE", TABLE, TABLE_URL).decode())
    with lvs.tempfile.TemporaryDirectory() as d:
        p = pathlib.Path(d) / "chip.oas"; p.write_bytes(file("OAS", lvs.OAS, lvs.URL + ".oas"))
        (tile, area), extra = (r := lvs.each(job, [(k, p, rules, most) for k in ("tile", "bare", "examples")], 3))[0]; (bare, _), gone = r[1]; (nets, _), say = r[2]
    for name, *_ in MADE:
        rows = tile[name]; f, g, e, dd, at = max(rows, key=lambda r: r[0]); b = sum(r[0] > 1 for r in rows)
        tell(b == 0, "%s: no net above the foundry's limit" % name, "%d nets with a gate have it, %d above; the nearest at %.2f of its limit: %.2f um2 etched on a gate of %.3f um2, diffusion %.2f um2" % (sum(r[2] > 0 for r in rows), b, f, e, g, dd))
    near = max((max(r[0] for r in rows), n) for n, rows in tile.items()); tell((near[1], round(near[0], 2)) == HELD[:2], "the nearest net of all is the one of the page", "%s, at %.4f of its limit" % near[::-1])
    for name in ("poly", "li"):
        seen = sum(r[1] for r in tile[name]); tell(abs(seen - area) < 1e-6 * area, "%s: every gate of the file is in a net that was asked" % name, "%.1f of %.1f um2, %d nets with a diffusion" % (seen, area, sum(r[3] > 0 for r in tile[name])))
    tell(not extra, "the tile has nothing on the layers of the table's two other rules", ", ".join(extra) or ", ".join(sorted(ABSENT)))
    broke = over(bare); tell(gone > 0 and {n: len(v) for n, v in broke.items()} == HELD[2] and round(max((r[0] for v in broke.values() for r in v), default=0), 1) == HELD[3], "fault: the tile without the diffusions of its diode cells", "%d cells; %s" % (gone, ", ".join("%s: %d nets above, up to %.1f times" % (n, len(v), max(r[0] for r in v)) for n, v in broke.items()) or "nothing breaks"))
    broken = {}
    for n, v in over(nets).items():
        for r in v: broken.setdefault(round(r[4].y / 40000 - 0.01), set()).add(n)
    for i, (title, want) in enumerate(say): tell(broken.get(i, set()) == ({want} if want else set()), ("breaks its rule: " if want else "passes: ") + title, ", ".join(sorted(broken.get(i, set()))) or "no rule is broken")
    count = {n: len(v) for n, v in nets.items()}; tell(count["poly"] == len(say), "each example is one net", "%d of %d" % (count["poly"], len(say)))
    print("AS IT SHOULD BE" if good else "NOT AS IT SHOULD BE"); return 0 if good else 1
if __name__ == "__main__":
    rc = 2
    try:
        sys.stdout.reconfigure(errors="backslashreplace")
        if sys.argv[1:]: raise Blind("usage: antennas.py")
        rc = main()
    except Exception as e: print("COULD NOT LOOK: %s: %s" % (type(e).__name__, e)); rc = 2
    sys.exit(rc)
