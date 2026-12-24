#!/usr/bin/env python3
"""The submitted layout against the signed-off netlist: the shapes of the file that the shuttle took, read back into transistors and wires, are the netlist's.

run_w5.sh proves that the netlist is the chip's Verilog; this is the step from there to the layout (LVS). The flow that made the chip has such a check
too, but by its default it reads the router's own list of wires and an outline of each cell, not the layout file. Here magic reads nothing but the shapes of
that file, with no library beside it, and netgen compares: each kind of cell, transistor by transistor with its size, against the library's SPICE, then the
chip, cell by cell and net by net, against the netlist.
netgen counts no cell without a transistor (the fillers and the taps) and takes parallel ones as one (the decoupling cells), so KLayout looks at three things
more: the cells of each kind are as many as in the netlist, every polygon and every label of each kind is the one of the foundry's library, and what the chip draws beside its cells
is wires, vias, pins and the outline, on no layer that magic would pass over.
CONTROLS: a via taken out, two wires joined, a contact taken out of a NAND, a transistor made longer, two pins of the chip exchanged, two labels of a NAND exchanged, a shape on another layer,
and one gate of the netlist changed: each must be refused, and for its own reason.

usage: lvs.py      magic, netgen and python3 with klayout: all are in the flow's own container, see .github/workflows/links.yml. PDK: the folder sky130A of
open_pdks 8afc8346. OAS, NETLIST: the two files; without them they are fetched. All files are held to their hashes. Two minutes. OUT: keep the reports there.
exit 0: as it should be · 1: something came out otherwise · 2: it could not look
WHAT IT IS NOT: a check of the drawing rules, of the clocks or of the fabricated part; shuttle.py looks for the tile in the shuttle's chip. It trusts magic's and netgen's rules for
this process, and that a cell's SPICE does what its liberty file says: cells.py looks at that."""
import collections, hashlib, json, multiprocessing, multiprocessing.connection, os, pathlib, re, subprocess, sys, tempfile, urllib.request
from concurrent.futures import ThreadPoolExecutor
try: import klayout.db as db
except ImportError as e: print("COULD NOT LOOK: %s: %s" % (type(e).__name__, e)); sys.exit(2)
HERE = pathlib.Path(__file__).resolve().parent; TOP = "tt_um_saltworks_ndf_c32"; HD = "sky130_fd_sc_hd__"
URL = "https://raw.githubusercontent.com/TinyTapeout/tinytapeout-sky-26c/30c4fad4948e83e235ef47cce73258b3e00bd328/projects/%s/%s" % (TOP, TOP)
OAS = "ce5ff0c556c089d548a813cb353a44cd2e40232a4f2ceee5935edb7880988282"; NETLIST = "38a4686f264fe8143f2a1e6939bd2058c14c28abd5d77a05f9f85fd3aede209c"
TECH = "libs.tech/magic/sky130A.tech"; SETUP = "libs.tech/netgen/sky130A_setup.tcl"
SPICE = "libs.ref/sky130_fd_sc_hd/spice/sky130_fd_sc_hd.spice"; CELLS = "libs.ref/sky130_fd_sc_hd/gds/sky130_fd_sc_hd.gds"
PINS = {TECH: "4b817b65d398558946e7d574c5c72b4a0570ea202d85cd9e18e72b681ef13405", SETUP: "7a33f3f54fab57a9d9b0887ac7b7b64ce6c454110e8b7f01f3cfb90a1282dc94",
        SPICE: "304da9725492089107bb20840a4020558b028487d300f8df79bbbad5332aaa99", CELLS: "f485b547f5561aa19166af1e0569e202118f5e3021276a474c506a408c0c7f7b"}
DRAWN = {(m, 20) for m in range(67, 72)} | {(m, 44) for m in range(67, 71)} | {(m, d) for m in (70, 71) for d in (5, 16)} | {(235, 4)}      # wires, vias, the pins with their labels, the outline
NO_DEVICE = re.compile(HD + r"(fill_\d+|tapvpwrvgnd_1)$")       # what netgen's set-up of this process leaves out
class Blind(Exception): pass
def each(f, jobs, n):
    """f of each job, each in a process of its own, N side by side. multiprocessing's Pool waits for ever if one of them is killed; here that ends the look"""
    ctx = multiprocessing.get_context("fork"); jobs = list(jobs); todo = list(range(len(jobs))); run = {}; out = {}
    def child(i, end):
        try: said = (True, f(jobs[i]))
        except Exception as e: said = (False, e)
        end.send(said)
    try:
        while todo or run:
            while todo and len(run) < n:
                i = todo.pop(0); a, b = ctx.Pipe(False); p = ctx.Process(target=child, args=(i, b), daemon=True); p.start(); b.close(); run[a] = (i, p)
            for a in multiprocessing.connection.wait(list(run)):
                i, p = run[a]
                try: ok, out[i] = a.recv()
                except EOFError: p.join(); raise Blind("the process for %s ended without an answer, exit code %s" % (jobs[i], p.exitcode))
                del run[a]; a.close(); p.join()
                if not ok: raise out[i]
    finally:
        for _, p in run.values(): p.kill()
    return [out[i] for i in range(len(jobs))]
def held(data, sha, what):
    if hashlib.sha256(data).hexdigest() != sha: raise Blind("%s is not sha256 %s" % (what, sha))
    return data
def read(path):
    ly = db.Layout(); ly.read(str(path))
    if [c.name for c in ly.top_cells()] != [TOP] or ly.dbu != 0.001: raise Blind("%s: another top cell or unit" % path)
    return ly
def write(ly, path):
    o = db.SaveLayoutOptions(); o.format = "GDS2"; ly.write(str(path), o)
def shapes(cell, layer):
    i = cell.layout().find_layer(*layer); return db.Region() if i is None else db.Region(cell.begin_shapes_rec(i))
def take(cell, layer, box):
    """takes out the one shape of this layer that is this box"""
    s = cell.shapes(cell.layout().layer(*layer)); hit = [x for x in s.each() if x.bbox() == db.Box(*box) and not x.is_text()]
    if len(hit) != 1: raise Blind("%s has %d shapes %s on %s" % (cell.name, len(hit), box, layer))
    s.erase(hit[0])
def put(cell, layer, box): cell.shapes(cell.layout().layer(*layer)).insert(db.Box(*box))
def swap(cell, layer, a, b):
    """two labels of the chip's pins change places"""
    s = cell.shapes(cell.layout().layer(*layer)); hit = {n: [x for x in s.each() if x.is_text() and x.text_string == n] for n in (a, b)}
    if [len(v) for v in hit.values()] != [1, 1]: raise Blind("%s has not one label %s and one %s" % (cell.name, a, b))
    hit[a][0].text_string, hit[b][0].text_string = b, a
def labels(cell, layer):
    i = cell.layout().find_layer(*layer)
    return set() if i is None else {(s.shape().text_string, str(s.trans() * db.Point(s.shape().text.x, s.shape().text.y))) for s in cell.begin_shapes_rec(i) if s.shape().is_text()}
def cells(ly, lib, want):
    """what KLayout sees: how many cells of each kind, whether each kind has the library's polygons and labels, and where the chip itself draws; "" if all is as the netlist and the library say"""
    top = ly.top_cell(); have = collections.Counter(); out = []
    for i in top.each_inst(): have[i.cell.name] += i.na * i.nb if i.is_regular_array() else 1
    out += ["%s: %d in the layout, %d in the netlist" % (k, have[k], want[k]) for k in sorted(have | want) if have[k] != want[k]]
    layers = {(i.layer, i.datatype) for y in (ly, lib) for i in y.layer_infos()}
    for k in have:
        if lib.cell(k) is None: out.append("%s is not in the library" % k); continue
        bad = [l for l in sorted(layers) if not (shapes(ly.cell(k), l) ^ shapes(lib.cell(k), l)).is_empty()]
        if bad: out.append("%s: other polygons than the library's on %s" % (k, bad))
        bad = [l for l in sorted(layers) if labels(ly.cell(k), l) != labels(lib.cell(k), l)]
        if bad: out.append("%s: other labels than the library's on %s" % (k, bad))
    odd = [l for l in sorted(layers - DRAWN) if ly.find_layer(*l) is not None and top.shapes(ly.find_layer(*l)).size()]
    if odd: out.append("the chip draws beside its cells on %s" % odd)
    return "; ".join(out)
def sh(log, cwd, *c, **env):
    r = subprocess.run([str(x) for x in c], cwd=cwd, env={**os.environ, **{k: str(v) for k, v in env.items()}}, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=1200)
    log.write_text(r.stdout)
    if r.returncode: raise Blind("%s ended with %d: %s" % (c[0], r.returncode, r.stdout[-300:]))
    return r.stdout
def extract(d, pdk, top=TOP):
    """the layout d/layout.gds as a netlist of transistors, d/layout.spice, and how many places magic marked as odd"""
    (d / "ext").mkdir()
    out = sh(d / "magic.log", d, "magic", "-dnull", "-noconsole", "-rcfile", HERE / "magicrc", HERE / "extract.tcl", TOP=top, TECH=pdk / TECH, GDS=d / "layout.gds", WORK=d / "ext", SPICE=d / "layout.spice")
    # magic says this of the chip's outline, which is no wire
    rest = out.replace("CIF file read error: Warning:  Cell %s boundary was redefined." % top, "", 1)
    if "exttospice finished." not in out or re.search(r"(?i)error|couldn't|unknown", rest): raise Blind("magic: see %s" % (d / "magic.log"))
    return sum(line.startswith("feedback add") for line in (d / "ext/feedback.txt").read_text().splitlines())
def compare(d, spice, netlist, pdk, kinds, top=TOP):
    (d / "lvs.tcl").write_text("set a [readnet spice %s]\nset b [readnet verilog /dev/null]\nreadnet spice %s $b\nreadnet verilog %s $b\nlvs \"$a %s\" \"$b %s\" %s %s -json\n"
                               % (spice, pdk / SPICE, netlist, top, top, pdk / SETUP, d / "lvs.rpt"))
    # with this word the set-up leaves out the fillers and the taps, which have no transistor
    sh(d / "netgen.log", d, "netgen", "-batch", "source", d / "lvs.tcl", MAGIC_EXT_USE_GDS=1)
    return judge(d, kinds, top)
def judge(d, kinds, top=TOP):
    """what netgen found: is it a match in every part, how many nets and cells the two sides have, which kinds of cell do not match, whether a size differs, and its last word"""
    text = (d / "lvs.rpt").read_text(); _, found, last = text.rpartition("Final result:"); final = " ".join(last.split()).rstrip(" .") if found else ""
    parts = text.split("Subcircuit summary:")[1:]; seen = {}
    for p in parts:
        cut = re.search(r"Circuit 1: (\S+)", p).group(1); name = [cut] if cut in kinds else [k for k in kinds if k.startswith(cut)]     # its columns cut a long name
        if len(name) != 1 or name[0] in seen: raise Blind("netgen compares a cell %s: which is it?" % cut)
        seen[name[0]] = re.search(r"^Netlists match (uniquely|with \d+ symmetr\w+)\.$", p, re.M) is not None
    chip = [j for j in json.loads((d / "lvs.json").read_text()) if j.get("name") == [top, top]]
    if not final or len(chip) != 1: raise Blind("netgen gave no verdict: %s" % (d / "netgen.log"))
    bad = sorted(k for k in seen if not seen[k]); sizes = "property errors" in text.lower(); nets = chip[0]["nets"]
    ok = final == "Circuits match uniquely" and not bad and not sizes and set(seen) == kinds and nets[0] == nets[1]
    return ok, nets, [sum(n for _, n in s) for s in chip[0]["devices"]], bad, sizes, final
def library():
    """the folder of the process, its four files held to their hashes, and the layouts of the library's cells"""
    pdk = pathlib.Path(os.environ["PDK"]).resolve() if os.environ.get("PDK") else None
    if not pdk: raise Blind("PDK is not set")
    for f, sha in PINS.items(): held((pdk / f).read_bytes(), sha, f)
    lib = db.Layout(); lib.read(str(pdk / CELLS)); return pdk, lib
def main(w):
    pdk, lib = library(); good = True
    for name, sha, end in (("OAS", OAS, ".oas"), ("NETLIST", NETLIST, ".v")):
        own = os.environ.get(name); (w / ("chip" + end)).write_bytes(held(pathlib.Path(own).read_bytes() if own else urllib.request.urlopen(URL + end, timeout=60).read(), sha, URL + end))
    text = (w / "chip.v").read_text(); gate = HD + "and2_1 \\cell0.c32  ("
    if text.count(gate) != 1: raise Blind("the netlist has not one " + gate)
    (w / "other.v").write_text(text.replace(gate, gate.replace("and2_1", "or2_1")))
    want = {f: collections.Counter(re.findall(r"^\s*(sky130_\w+)\s", (w / f).read_text(), re.M)) for f in ("chip.v", "other.v")}
    kinds = {k for k in want["chip.v"] if not NO_DEVICE.match(k)} | {TOP}
    def tell(ok, title, what):
        nonlocal good; good &= ok; print("%s %-78s %s" % ("ok " if ok else "BAD", title, what), flush=True)
    # the fault, how it is made, and what netgen must say of it: a function of the nets of the two sides, the kinds that do not match, whether a size differs, and its last word
    FAULTS = {"open": ("a via between two layers of metal is taken out", lambda y: take(y.top_cell(), (68, 44), (404955, 102775, 405105, 102925)), lambda n, bad, sizes, final: n[0] == n[1] + 1 and bad == [TOP]),
              "short": ("two wires side by side are joined", lambda y: put(y.top_cell(), (69, 20), (582640, 125000, 583000, 125200)), lambda n, bad, sizes, final: n[0] == n[1] - 1 and bad == [TOP]),
              "contact": ("one input of the NANDs nand2_2 has lost its contact", lambda y: take(y.cell(HD + "nand2_2"), (66, 44), (595, 1075, 765, 1245)), lambda n, bad, sizes, final: HD + "nand2_2" in bad),
              "length": ("one transistor of the inverters inv_2 is 0.02 um longer", lambda y: put(y.cell(HD + "inv_2"), (66, 20), (555, 235, 575, 885)), lambda n, bad, sizes, final: sizes and n[0] == n[1]),
              "pins": ("the labels of the pins ui_in[0] and ui_in[1] have changed places", lambda y: swap(y.top_cell(), (71, 5), "ui_in[0]", "ui_in[1]"), lambda n, bad, sizes, final: n[0] == n[1] and not bad and not sizes and "failed pin matching" in final)}
    for name in ["chip", *FAULTS]:
        ly = read(w / "chip.oas"); (w / name).mkdir()
        if name in FAULTS: FAULTS[name][1](ly)
        write(ly, w / name / "layout.gds"); said = cells(ly, lib, want["chip.v"])
        if name == "chip": tell(not said, "the cells of each kind, and their polygons", said or "%d cells of %d kinds, as in the netlist; every polygon and label is the library's" % (sum(want["chip.v"].values()), len(want["chip.v"])))
        elif name in ("contact", "length"): tell(said.count(";") == 0 and "other polygons" in said, "fault, by KLayout: " + FAULTS[name][0], said)
        if name == "chip":
            tell(cells(ly, lib, want["other.v"]) != "", "fault, by KLayout: one AND of the netlist is an OR", cells(ly, lib, want["other.v"]))
            y = ly.dup(); swap(y.cell(HD + "nand2_2"), (67, 5), "A", "B"); said = cells(y, lib, want["chip.v"]); tell(said.count(";") == 0 and "other labels" in said, "fault, by KLayout: the labels A and B of the NANDs nand2_2 have changed places", said)
            y = ly.dup(); put(y.top_cell(), (89, 44), (400000, 100000, 402000, 102000)); said = cells(y, lib, want["chip.v"]); tell(said.count(";") == 0 and "beside its cells" in said, "fault, by KLayout: the chip draws on a layer that is no wire", said)
    with ThreadPoolExecutor(os.cpu_count() or 4) as e: odd = list(e.map(lambda n: extract(w / n, pdk), ["chip", *FAULTS]))[0]
    ok, nets, count, bad, sizes, final = compare(w / "chip", w / "chip/layout.spice", w / "chip.v", pdk, kinds)
    tell(ok, "THE SUBMITTED LAYOUT IS THE NETLIST", "%s; %d kinds of cell and the chip; nets: %d and %d; cells, parallel ones as one: %d and %d; magic marked %d places%s" % (final, len(kinds) - 1, *nets, *count, odd, "; not the same: %s" % bad if bad else ""))
    (w / "gate").mkdir(); jobs = [(n, FAULTS[n][0], w / n / "layout.spice", w / "chip.v", FAULTS[n][2]) for n in FAULTS]
    jobs.append(("gate", "one AND of the netlist is an OR", w / "chip/layout.spice", w / "other.v", lambda n, bad, sizes, final: bad == [TOP]))
    for name, title, spice, netlist, own in jobs:
        ok, nets, count, bad, sizes, final = compare(w / name, spice, netlist, pdk, kinds)
        tell(not ok and own(nets, bad, sizes, final), "fault: " + title, "%s; nets: %d and %d; not the same: %s%s" % (final, *nets, ", ".join(bad[:3]) or "none", "; a size differs" if sizes else ""))
    print("AS IT SHOULD BE" if good else "NOT AS IT SHOULD BE"); return 0 if good else 1
if __name__ == "__main__":
    rc = 2
    try:
        sys.stdout.reconfigure(errors="backslashreplace")
        if sys.argv[1:]: raise Blind("usage: lvs.py")
        if os.environ.get("OUT"): W = pathlib.Path(os.environ["OUT"]).resolve(); W.mkdir(parents=True); rc = main(W)
        else:
            with tempfile.TemporaryDirectory() as d: rc = main(pathlib.Path(d).resolve())
    except Exception as e: print("COULD NOT LOOK: %s: %s" % (type(e).__name__, e)); rc = 2
    sys.exit(rc)
