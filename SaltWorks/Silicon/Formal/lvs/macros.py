#!/usr/bin/env python3
"""The multiplexer and the controller as they are drawn in the shuttle's chip are the netlists that pads.py takes for them.

pads.py goes from the chip's pads to our tile by three netlists of Tiny Tapeout's: the frame, its multiplexer (28 times in it) and its controller. It believes that
the chip is drawn as they say. This looks at two of the three, by the method of lvs.py: each is cut out of the file that went to the foundry, with all the cells in it, magic reads
its shapes back into transistors and wires, and netgen compares them with the netlist, KLayout the cells, their polygons and their labels with the library's. frame.py does the third.
CONTROLS, for each of the two: a via taken out, two wires joined, two pins exchanged, and one gate of the netlist changed: each must be refused, and for its own reason.

usage: macros.py      magic, netgen and python3 with klayout, as for lvs.py; PDK as there. FILES: a folder that has the chip's file and the two netlists; without it they
are fetched. All are held to their hashes. OUT: keep the reports there.
exit 0: as it should be · 1: something came out otherwise · 2: it could not look
WHAT IT IS NOT: a look at the switches of the supplies and of the analog pins, which are cells of their own (switches.py asks that), nor at the drawing rules or the made part."""
import collections, os, pathlib, re, sys, tempfile, urllib.request
from concurrent.futures import ThreadPoolExecutor
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import lvs, pads, shuttle
import klayout.db as db
from lvs import Blind, HD
CHIP = "caravel_2609b730.oas"
# for each: the via that is taken out, the strip that joins two wires, the two pins, and the gate of the netlist that is changed
PLANTS = {"tt_mux": ((658850, 26760, 659050, 26960), (634890, 25740, 635620, 25940), ("um_ena[0]", "um_ena[1]"), ("one AND is an XOR", HD + r"and2_2 ", lambda s: s.replace("and2_2", "xor2_2"))),
          "tt_ctrl": ((111910, 25400, 112110, 25600), (70940, 45120, 71670, 45320), ("ctrl_ena", "ctrl_sel_inc"), ("the two inputs of a selector are exchanged", HD + r"mux2_2 [^;]*;", lambda s: s.replace(".A0(", ".A9(").replace(".A1(", ".A0(").replace(".A9(", ".A1(")))}
def plain(name): return re.sub(r"^(R\d+_)?(J\d+_)?", "", name)      # the shuttle's build puts something before each name
def chip(w, only=(), rest=None):
    """the shuttle's chip, as it went to the foundry; of the layers ONLY if they are named, and all others as one layer REST if that is"""
    url, sha = shuttle.FILES[CHIP]; d = os.environ.get("FILES")
    if d: path = pathlib.Path(d) / CHIP; lvs.held(path.read_bytes(), sha, CHIP)
    else: path = w / CHIP; path.write_bytes(lvs.held(urllib.request.urlopen(url + CHIP, timeout=120).read(), sha, CHIP))
    ly = db.Layout(); o = db.LoadLayoutOptions()
    if only:
        m = db.LayerMap()
        if rest: m.map("*/* : %d/%d" % rest, len(only))        # what is mapped later wins
        for i, l in enumerate(only): m.map(db.LayerInfo(*l), i, db.LayerInfo(*l))
        o.layer_map = m; o.create_other_layers = False
    ly.read(str(path), o); return ly
def cut(ly, name):
    """one macro with all that it holds, in a layout of its own"""
    src = [c for c in ly.each_cell() if plain(c.name) == name]
    if len(src) != 1 or ly.dbu != 0.001: raise Blind("%d cells %s in the chip" % (len(src), name))
    own = db.Layout(); own.dbu = ly.dbu; top = own.create_cell(name); top.copy_tree(src[0])
    for c in own.each_cell():
        kind = re.sub(r"^.*(?=sky130_)", "", c.name)
        if kind != c.name and own.cell(kind) is not None: raise Blind("two kinds of cell %s in %s" % (kind, name))
        c.name = kind
    return own
def main(w):
    pdk, lib = lvs.library(); ly = chip(w); good = True; jobs = []
    def tell(ok, title, what):
        nonlocal good; good &= ok; print("%s %-78s %s" % ("ok " if ok else "BAD", title, what), flush=True)
    for name, (via, strip, pins, (title, gate, change)) in PLANTS.items():
        text = pads.fetch(name + ".v"); mine = cut(ly, name); at = re.search(gate, text)
        if not at: raise Blind("%s has no %s" % (name, gate))
        (w / (name + ".v")).write_text(text); (w / (name + ".other.v")).write_text(text[:at.start()] + change(at.group()) + text[at.end():])
        want = collections.Counter(re.findall(r"^\s*(sky130_\w+)\s", text, re.M)); kinds = {k for k in want if not lvs.NO_DEVICE.match(k)} | {name}; said = lvs.cells(mine, lib, want)
        tell(not said, name + ": the cells of each kind, their polygons and labels", said or "%d cells of %d kinds, as in the netlist and the library" % (sum(want.values()), len(want)))
        faults = {"good": (None, None, None),
                  "open": ("a via between two layers of metal is taken out", lambda y: lvs.take(y.cell(name), (69, 44), via), lambda n, bad, sizes, final, name=name: n[0] == n[1] + 1 and bad == [name]),
                  "short": ("two wires side by side are joined", lambda y: lvs.put(y.cell(name), (69, 20), strip), lambda n, bad, sizes, final, name=name: n[0] == n[1] - 1 and bad == [name]),
                  "pins": ("the labels of the pins %s and %s have changed places" % pins, lambda y: lvs.swap(y.cell(name), (71, 5), *pins), lambda n, bad, sizes, final: n[0] == n[1] and not bad and not sizes and "failed pin matching" in final)}
        for f, (_, plant, _) in faults.items():
            d = w / (name + "." + f); d.mkdir(); y = mine.dup()
            if plant: plant(y)
            lvs.write(y, d / "layout.gds")
        g = w / (name + ".gate"); g.mkdir()
        jobs += [(name, f, t, w / (name + "." + f), w / (name + "." + f) / "layout.spice", w / (name + ".v"), kinds, own) for f, (t, _, own) in faults.items()]
        jobs.append((name, "gate", title + ", in the netlist", g, w / (name + ".good") / "layout.spice", w / (name + ".other.v"), kinds, lambda n, bad, sizes, final, name=name: bad == [name]))
    with ThreadPoolExecutor(os.cpu_count() or 4) as e:
        odd = dict(zip([j[3] for j in jobs if j[1] != "gate"], e.map(lambda j: lvs.extract(j[3], pdk, j[0]), [j for j in jobs if j[1] != "gate"])))
        out = list(e.map(lambda j: lvs.compare(j[3], j[4], j[5], pdk, j[6], j[0]), jobs))
    for (name, f, title, d, _, _, kinds, own), (ok, nets, count, bad, sizes, final) in zip(jobs, out):
        rest = "%s; nets: %d and %d" % (final, *nets) + ("; not the same: %s" % ", ".join(bad[:3]) if bad else "") + ("; a size differs" if sizes else "")
        if f == "good": tell(ok, "%s IN THE SHUTTLE'S CHIP IS ITS NETLIST" % name.upper(), rest + "; cells, parallel ones as one: %d and %d; magic marked %d places" % (*count, odd[d]))
        else: tell(not ok and own(nets, bad, sizes, final), "%s, fault: %s" % (name, title), rest)
    print("AS IT SHOULD BE" if good else "NOT AS IT SHOULD BE"); return 0 if good else 1
if __name__ == "__main__":
    rc = 2
    try:
        sys.stdout.reconfigure(errors="backslashreplace")
        if sys.argv[1:]: raise Blind("usage: macros.py")
        if os.environ.get("OUT"): W = pathlib.Path(os.environ["OUT"]).resolve(); W.mkdir(parents=True); rc = main(W)
        else:
            with tempfile.TemporaryDirectory() as d: rc = main(pathlib.Path(d).resolve())
    except Exception as e: print("COULD NOT LOOK: %s: %s" % (type(e).__name__, e)); rc = 2
    sys.exit(rc)
