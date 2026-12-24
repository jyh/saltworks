#!/usr/bin/env python3
"""Where the submitted tile's pins go on in the shuttle's chip, no wire of metal 4 gathers more charge while it is made than the gates at its end may bear, by the foundry's public antenna rules.

antennas.py asks the tile alone, up to its pins. In the chip each of its 43 signal pins goes on, in one piece of metal 4, to one port of one multiplexer: shuttle.py shows that, and port() of it is
asked again here. The two parts of that piece, in our tile and outside it, are etched together, and whatever gate or diffusion lies at either end counts. So this takes from the chip's file our tile, that
multiplexer and the chip's own metal in the box of the two, follows the 43 wires to all the transistors and diffusions that they reach, and puts each to ask() of antennas.py. Of its answer only metal 4 is
taken: that is the layer that the tile and the chip share.
FOUND: on metal 4 no net is above its limit, and the nearest is held to its name and number.
LEFT OUT, and it can only make the answer harsher: the cells conb of the tile, which tie eleven of the pins to a supply through a strip of poly. Without them those pins get no help from the supply's diffusions.
CONTROLS: three faults, planted in the chip's file as it was read. A loop of metal 4 is hung on the wire of the nearest net: that net must be above, and by the number that the loop's rim gives by hand. Without
the diffusions of the diode cells at the wires' far ends a net must be above. And with a pin's wire taken out port() must refuse.

usage: pins.py     python3 with klayout, as in the flow's container, see .github/workflows/links.yml; some 5 GB of memory for the four processes together. The files are those of shuttle.py and the table that of antennas.py, fetched and held
to their hashes; FILES: a folder that has the first, TABLE: the second.
exit 0: as it should be · 1: something came out otherwise · 2: it could not look
WHAT IT IS NOT: a check of the multiplexer. This asks our tile and the wires at its pins, on metal 4 alone. The multiplexer behind the pins is not part of the claim: we have read it separately, and that
reading is not published yet."""
import collections, os, pathlib, re, sys, tempfile, urllib.request
try: import klayout.db as db
except ImportError as e: print("COULD NOT LOOK: %s: %s" % (type(e).__name__, e)); sys.exit(2)
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent)); import antennas, lvs, shuttle
from lvs import Blind
NEAREST = ("uo_out[1]", 0.37)       # the pin, and part of its limit: held too, because a diffusion that is taken too large would only make it smaller
UNTIED = "uio_oe[1]"                 # the one net above when the diode cells have no diffusion: a pin whose tie to a supply is left out here
LOOP = (1000, 130000, 300)          # width, length and line of the loop, in 0.001 um
ORDER = [n for n, *_ in antennas.MADE]; LAYER = {n: l for n, l, *_ in antennas.MADE} | {"diff": antennas.DIFF, "tap": antennas.TAP, "nwell": antennas.NWELL}
TIE = lvs.HD + "conb_1"; DIODE = lvs.HD + "diode_2"
kind = lambda i: re.sub(r"^.*(?=sky130_)", "", i.cell.name)
def ask(c):
    """for each of the 43 pins: (part of the limit, gate um2, etched um2, diffusion um2) of its metal 4, or None where it reaches no gate; and the gates that it reaches in the tile and outside it"""
    bad, where = shuttle.port(c)
    if bad: raise Blind("PORT: " + bad)
    mux = where[1]; box = c.inst.bbox() + mux.bbox(); ties = {i.cell.cell_index() for i in c.tile.each_inst() if kind(i) == TIE}; flat = {}
    if not ties: raise Blind("no cell %s in the tile" % TIE)
    for n, l in LAYER.items():
        k = c.ly.find_layer(*l); r = flat[n] = db.Region()
        for i in (c.inst, mux): s = i.cell.begin_shapes_rec(k); s.unselect_cells(list(ties)); r += db.Region(s).transformed(i.trans)
        r += db.Region([s.polygon for s in c.wrap.shapes(k).each_touching(box) if not s.is_text()])
    part = db.Layout(); part.dbu = c.ly.dbu; top = part.create_cell("part")
    for n, r in flat.items(): top.shapes(part.layer(*LAYER[n])).insert(r)
    net = db.LayoutToNetlist(db.RecursiveShapeIterator(part, top, [])); wire = {n: net.make_layer(part.layer(*LAYER[n]), n) for n in ORDER}
    for n in ORDER: net.connect(wire[n])
    for a, b in zip(ORDER, ORDER[1:]): net.connect(wire[a], wire[b])
    net.extract_netlist(); own = {}
    for n, x, y in shuttle.labels(c.tile, (71, 5), c.inst.trans):
        if n in ("VPWR", "VGND"): continue
        own[n] = net.probe_net(wire["met4"], db.Point(x, y))
        if own[n] is None: raise Blind("no wire at the pin " + n)
    if len(own) != 43 or len({x.cluster_id for x in own.values()}) != 43: raise Blind("%d pins on %d nets, not 43 on 43" % (len(own), len({x.cluster_id for x in own.values()})))
    drawn = {p: {n: net.shapes_of_net(x, wire[n], True).merged() for n in ORDER} for p, x in own.items()}; ends = db.Region()
    for s in drawn.values(): ends += s["poly"] + s["licon"]
    poly = flat["poly"].merged(); near = {n: flat[n].merged().interacting(ends) for n in ("diff", "tap")}; bare = {n: near[n] - poly for n in near}          # split by every gate, not by those of the 43 nets alone
    near["nwell"] = flat["nwell"] & db.Region(ends.bbox().enlarged(1000, 1000)); tile = db.Region(c.inst.bbox()); out = {}
    for p, s in drawn.items():
        s = s | {n: (near[n] & s["poly"]) + bare[n].interacting(s["licon"]) for n in bare}; s["nwell"] = near["nwell"].interacting(s["diff"] + s["tap"])
        one = db.Layout(); one.dbu = part.dbu; o = one.create_cell(p); gate = (s["poly"] & s["diff"]).merged(); um = part.dbu ** 2
        for n in LAYER: o.shapes(one.layer(*LAYER[n])).insert(s[n])
        rows, area = antennas.ask(one, RULES)
        if abs(sum(r[1] for r in rows["poly"]) - area) > 1e-9: raise Blind("a gate at the pin %s is in no net that was asked" % p)
        out[p] = max((r[:4] for r in rows["met4"]), default=None), (gate & tile).area() * um, (gate - tile).area() * um
    return out
def loop(c):
    p = shuttle.pin(c, NEAREST[0]); k = c.ly.layer(*LAYER["met4"]); w, h, s = LOOP; box = c.inst.bbox()
    metal = (shuttle.shapes(c.tile, LAYER["met4"], c.inst.trans) + db.Region([q.polygon for q in c.wrap.shapes(k).each_touching(box) if not q.is_text()])).merged()
    b = shuttle.one([q for q in metal.each() if q.inside(p)], "metal 4 at the pin " + NEAREST[0]).bbox(); r = db.Box(b.center().x - w // 2, b.bottom - h, b.center().x + w // 2, b.bottom)
    if not r.inside(box) or not (metal & db.Region(r.enlarged(s, 0))).is_empty(): raise Blind("no room for the loop")
    c.wrap.shapes(k).insert(db.Region(r) - db.Region(r.enlarged(-s, -s))); return b.width()
def undiode(c):
    gone = [i for i in c.mux.each_inst() if kind(i) == DIODE]
    if not gone: raise Blind("no diode cell in the multiplexer")
    for i in {i.cell.cell_index() for i in gone}: c.ly.cell(i).shapes(c.ly.layer(*LAYER["diff"])).clear()          # their metal stays: some wires run through it
FAULTS = [(None, ""), (loop, "a loop of metal 4 hangs on the wire to %s" % NEAREST[0]), (undiode, "the diode cells at the far ends of the wires have no diffusion"), (shuttle.cut, "the wire to the pin uo_out[3] is taken out")]
def run(k):
    """in a process of its own, with the chip as it was read"""
    try: said = FAULTS[k][0](CHIP) if FAULTS[k][0] else None
    except Exception as e: return "not planted: %s: %s" % (type(e).__name__, e)
    try: return ask(CHIP), said
    except Blind as e: return str(e)
def main(d):
    global CHIP, RULES
    good = True
    def tell(ok, title, what):
        nonlocal good; good &= ok; print("%s %-78s %s" % ("ok " if ok else "BAD", title, what), flush=True)
    for f, (url, sha) in shuttle.FILES.items():
        if not (d / f).exists(): (d / f).write_bytes(urllib.request.urlopen(url + f, timeout=120).read())
        lvs.held((d / f).read_bytes(), sha, f)
    own = os.environ.get("TABLE"); RULES, _ = antennas.table(lvs.held(pathlib.Path(own).read_bytes() if own else urllib.request.urlopen(antennas.TABLE_URL, timeout=60).read(), antennas.TABLE, "the table").decode())
    CHIP = shuttle.Chip(d); real, more, bare, cut = lvs.each(run, list(range(len(FAULTS))), min(4, os.cpu_count() or 1))
    for r in (real, more, bare):
        if isinstance(r, str): raise Blind(r)
    (real, _), (more, wide), (bare, _) = real, more, bare; above = lambda got: {p: r[0] for p, (r, *_) in got.items() if r and r[0] > 1}; say = lambda a: ", ".join("%s at %.2f of its limit" % q for q in sorted(a.items())) or "none"
    where = collections.Counter("the tile" if a > 0 else "the multiplexer" if b > 0 else "" for _, a, b in real.values()); top = {p: r for p, (r, *_) in real.items() if r}; p, (f, g, e, dd) = max(top.items(), key=lambda q: q[1][0])
    tell(all(not (a and b) for _, a, b in real.values()), "each of the 43 pins is a net of its own from the tile to the multiplexer", ", ".join("%d to gates in %s" % (n, k) if k else "%d to no gate" % n for k, n in sorted(where.items())))
    tell(len(top) == 43 - where[""] and not above(real) and (p, round(f, 2)) == NEAREST, "metal 4, where the tile and the chip are joined: no net above the limit", "%d nets with a gate; the nearest is %s, at %.2f of its limit: %.1f um2 etched on a gate of %.3f um2, diffusion %.2f um2" % (len(top), p, f, e, g, dd))
    w, h, s = LOOP; rim = (2 * (w + h) + 2 * (w - 2 * s + h - 2 * s) - 2 * wide) / 1000; want = f * (1 + rim * RULES["met4"][0] / e); got = above(more)          # the loop's two rims, less the edge where it meets the wire
    tell(set(got) == {p} and want > 1 and abs(got[p] - want) < 1e-3 * want, "fault: " + FAULTS[1][1], "above: %s; by hand, for %.1f um more of rim, %.2f" % (say(got), rim, want))
    got = above(bare); tell(set(got) == {UNTIED}, "fault: " + FAULTS[2][1], "above: " + say(got))
    tell(cut == "PORT: one wire on ['uo_out[3]'] and []", "fault: " + FAULTS[3][1], cut if isinstance(cut, str) else "not seen")
    print("AS IT SHOULD BE" if good else "NOT AS IT SHOULD BE"); return 0 if good else 1
if __name__ == "__main__":
    rc = 2
    try:
        sys.stdout.reconfigure(errors="backslashreplace")
        if sys.argv[1:]: raise Blind("usage: pins.py")
        if os.environ.get("FILES"): rc = main(pathlib.Path(os.environ["FILES"]).resolve())
        else:
            with tempfile.TemporaryDirectory() as d: rc = main(pathlib.Path(d))
    except Exception as e: print("COULD NOT LOOK: %s: %s" % (type(e).__name__, e)); rc = 2
    sys.exit(rc)
