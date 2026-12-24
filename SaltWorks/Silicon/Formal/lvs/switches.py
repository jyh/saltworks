#!/usr/bin/env python3
"""The switches of the supplies and of the analog pins in the shuttle's chip are the circuits of their public schematics, and with these transistors they switch.

pads.py takes a switch for what its name says: with `ctrl` high the tile has its supply, with `ctrl` low it has none. frame.py brings the wires to its pins and looks no further. This looks
inside: each of the seven kinds that stand in the frame is cut out of the file that went to the foundry, its shapes are read back into transistors, capacitors and wires, and the
circuit is compared with the schematic that Tiny Tapeout's repository of the multiplexer has for it, sizes and names of the pins with it. Then the transistors of the layout, taken as switches: with
`ctrl` high and with `ctrl` low, every state in which no net is pulled two ways must join what the switch has to join, and nothing else.
The shapes are read by KLayout with the rules in `circuit` below. Where PDK is set, magic and netgen are asked the same with the process's own rules, as in macros.py;
in these a width or a length may differ by 1 %.
CONTROLS, in the switch of our tile and in the analog one: each must be refused, and for its own reason.

usage: switches.py      python3 with klayout; with PDK (see lvs.py) also magic and netgen. FILES: a folder that has the chip's file and the seven schematics; without it they are fetched. All are held
to their hashes. OUT: keep the reports there.
exit 0: as it should be · 1: something came out otherwise · 2: it could not look
WHAT IT IS NOT: a word on resistance, current, leakage or time: a transistor is on or off here, and a net that only a transistor's own threshold holds up counts as held. Nor does it look
at a switch that somebody has inside a tile. KLayout takes the two plates of a capacitor as alike, and of its size the area alone; and it does not look
at the implants, which make a transistor what it is: with those of the two types exchanged it still says yes. That
one is asked of magic and netgen."""
import collections, itertools, os, pathlib, re, sys, tempfile, urllib.request
from concurrent.futures import ThreadPoolExecutor
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import lvs, macros
import klayout.db as db
from lvs import Blind
URL = "https://raw.githubusercontent.com/TinyTapeout/tt-multiplexer/8fbe6cd3ebc3808a4cb3d589d1a2728c46a7054c/%s/sky130/%s/xschem/%s.sch"
KINDS = {"tt_pg_1v8_hp_2": "5fb29af2462181cdf3f5b5ff865622e87c010299ed2b2c723f574201fee7cd31", "tt_pg_1v8_hp_4": "a191d9457af27350175ca9ab7c6ed0d380231e08f26db404e958ea8fa603aad5",
         "tt_pg_1v8_ll_1": "f34317fa97f6f3e9c5e6a6f27000d5a706b6b33260e0f7d97d3d7c4e77968b18", "tt_pg_1v8_ll_2": "24e5de67e42275298816d473fcb44cd9f6934997eddb1d056b2388d5b219f275",
         "tt_pg_1v8_ll_4": "995330172ef22c2a1baccfcccde8694b63ec6c475a75e2e43bb313d60ed7c0a1", "tt_pg_3v3_2": "b59f4d793219eb55f275bfc9f7fa227ab8bfd2d442813617924e55e46b685341",
         "tt_asw_3v3": "b9a9c86bde696d4076bb45a791fca15d8cf075a9666fe724e7c3d667ae5b1156"}
SUPPLY = {"VPWR": 1, "VDPWR": 1, "VAPWR": 1, "VGND": 0}; ENDS = ({"VPWR", "GPWR"}, {"VAPWR", "GAPWR"}, {"bus", "mod"})       # what a switch joins when it is on
MOS = ("nfet_01v8", "nfet_g5v0d10v5", "pfet_01v8", "pfet_01v8_hvt", "pfet_g5v0d10v5"); CAP = "cap_mim_m3_1"
LAYERS = {"nwell": (64, 20), "diff": (65, 20), "tap": (65, 44), "poly": (66, 20), "hvtp": (78, 44), "thick": (75, 20), "licon": (66, 44), "li": (67, 20), "mcon": (67, 44), "m1": (68, 20), "via": (68, 44),
          "m2": (69, 20), "via2": (69, 44), "m3": (70, 20), "via3": (70, 44), "m4": (71, 20), "plate": (89, 44)}
MUTE = {(93, 44), (94, 20), (95, 20), (125, 20), (70, 16), (71, 16), (235, 4)}      # implants, the nitride cut, the light doping of thick transistors, pins, the outline: they make no device and no wire of their own
REST = (999, 0)      # every other layer of the file, as one: a switch that draws there is not looked at, but refused

# the schematic: xschem's text
AT = {"nfet3": (("D", 20, -30), ("G", -20, 0), ("S", 20, 30)), "pfet3": (("S", 20, -30), ("G", -20, 0), ("D", 20, 30)), CAP: (("A", 0, -30), ("B", 0, 30)), "ammeter": (("A", 0, -30), ("B", 0, 30)),
      "lab_wire": (("lab", 0, 0),), "ipin": (("lab", 0, 0),), "iopin": (("lab", 0, 0),), "title": ()}
TURN = (lambda x, y: (x, y)), (lambda x, y: (-y, x)), (lambda x, y: (-x, -y)), (lambda x, y: (y, -x))
def schematic(text):
    """pins, and of each part: name, model, the net at each terminal, W, L, how many side by side. xschem wrote a name beside each wire: they must agree with the wires as drawn"""
    wires = [(*map(int, m.groups()[:4]), m[5]) for m in re.finditer(r"^N (\S+) (\S+) (\S+) (\S+) \{\s*lab=([^\s}]+)\s*\}\n", text, re.M)]; parts = []; up = {}
    for m in re.finditer(r"^C \{([^}]*)\} (\S+) (\S+) ([0-3]) ([01]) \{([^{}]*)\}\n", text, re.M):
        kind = re.sub(r"^.*/|\.sym$|_(01v8|g5v0d10v5).*$", "", m[1]); prop = {k: v.strip('"') for k, v in re.findall(r'(\w+)=("[^"]*"|\S+)', m[6])}; x0, y0, r, f = map(int, m.groups()[1:5]); pins = {}
        for n, x, y in AT[kind]: dx, dy = TURN[r](-x if f else x, y); pins[n] = (x0 + dx, y0 + dy)
        parts.append((kind, prop, pins))
    if (len(wires), len(parts)) != tuple(len(re.findall("^%s " % c, text, re.M)) for c in "NC"): raise Blind("the schematic has a line that this does not know")
    def root(a):
        while up.setdefault(a, a) != a: a = up[a]
        return a
    def on(p, w): return min(w[0], w[2]) <= p[0] <= max(w[0], w[2]) and min(w[1], w[3]) <= p[1] <= max(w[1], w[3]) and (w[2] - w[0]) * (p[1] - w[1]) == (w[3] - w[1]) * (p[0] - w[0])
    points = {q for w in wires for q in (w[:2], w[2:4])} | {p for _, _, pins in parts for p in pins.values()}
    for i, w in enumerate(wires):
        for p in points:
            if on(p, w): up[root(p)] = root(i)
    for _, prop, pins in parts:
        if "lab" in pins: up[root(pins["lab"])] = root(("name", prop["lab"]))
    name = collections.defaultdict(set)
    for i, w in enumerate(wires): name[root(i)].add(w[4])
    if any(len(v) != 1 for v in name.values()) or len(set().union(*name.values())) != len(name): raise Blind("the names beside the wires are not the wires'")
    for _, prop, pins in parts:
        if any(root(p) not in name for p in pins.values()) or "lab" in pins and name[root(pins["lab"])] != {prop["lab"]}: raise Blind("a pin on no wire, or a label that is not the wire's: %s" % prop["name"])
    for kind, prop, pins in parts:      # the meter of the current is a wire, as its own mark says
        if kind == "ammeter":
            if prop["lvs_ignore"] != "short": raise Blind("a meter that is no wire")
            a, b = root(pins["A"]), root(pins["B"]); name[b] |= name[a]; up[a] = b
    ports = {p["lab"] for k, p, _ in parts if k in ("ipin", "iopin")}; dev = []
    def net(p): n = name[root(p)]; return min(n & ports or n)
    for kind, prop, pins in parts:
        if "model" not in prop: continue
        at = {n: net(p) for n, p in pins.items()}; m = int(prop.get("MF", 1)) * int(prop.get("mult", 1))
        if prop["model"] not in MOS + (CAP,) or ("body" in prop) != (prop["model"] != CAP) or kind[:4] != prop["model"][:4] or prop.get("body", "VGND") not in SUPPLY: raise Blind("a part that this does not know: %s" % prop)
        if "body" in prop: at["B"] = prop["body"]
        dev.append((prop["name"], prop["model"], at, float(prop["W"]), float(prop["L"]), m))
    return sorted(ports), dev
def classes(nl):
    c = {}
    for n in MOS + (CAP,): c[n] = db.DeviceClassCapacitor() if n == CAP else db.DeviceClassMOS4Transistor(); c[n].name = n; nl.add(c[n])
    return c
def alone(nl, name):
    """transistors and capacitors side by side as one; a copy, for the original goes with its maker"""
    nl.make_top_level_pins(); nl.combine_devices(); nl.purge_nets(); one(nl).name = name; return nl.dup()
def one(nl): c, = nl.each_circuit(); return c
def drawn(text, name):
    ports, dev = schematic(text); nl = db.Netlist(); cl = classes(nl); c = db.Circuit(); c.name = name; nl.add(c); nets = {n: c.create_net(n) for n in sorted({n for d in dev for n in d[2].values()} | set(ports))}
    for p in ports: c.connect_pin(c.create_pin(p), nets[p])
    for n, model, at, W, L, m in dev:
        for i in range(m):
            d = c.create_device(cl[model], "%s.%d" % (n, i))
            for t, x in at.items(): d.connect_terminal(t, nets[x])
            for k, v in (("A", W * L), ("C", W * L)) if model == CAP else (("W", W), ("L", L)): d.set_parameter(k, v)
    return alone(nl, name), ports
def spice(text, name):
    """the same for netgen"""
    ports, dev = schematic(text); return ".subckt %s %s\n%s.ends\n" % (name, " ".join(ports), "".join("X%s %s sky130_fd_pr__%s w=%g l=%g m=%d\n" % (n, " ".join(at[t].strip("#") for t in ("AB" if model == CAP else "DGSB")), model, W, L, m) for n, model, at, W, L, m in dev))

# the layout
def circuit(cell):
    """the rules: what of the shapes is a transistor, a capacitor, a wire"""
    ly = cell.layout(); odd = [str(i) for i in ly.layer_infos() if (i.layer, i.datatype) not in set(LAYERS.values()) | MUTE | {(70, 5), (71, 5)} and not db.Region(cell.begin_shapes_rec(ly.layer(i))).is_empty()]
    if odd: raise Blind("%s draws on a layer that this does not know: %s" % (cell.name, odd))
    l = db.LayoutToNetlist(db.RecursiveShapeIterator(ly, cell, [])); r = {n: l.make_polygon_layer(ly.layer(*x), n) for n, x in LAYERS.items()}
    def new(n, x): r[n] = x; l.register(x, n)
    gate, sd = r["diff"] & r["poly"], r["diff"] - r["poly"]; ng, pg = gate - r["nwell"], gate & r["nwell"]
    for n, x in (("nsd", sd - r["nwell"]), ("psd", sd & r["nwell"]), ("ntap", r["tap"] & r["nwell"]), ("ptap", r["tap"] - r["nwell"]), ("up", r["via3"] & r["plate"]), ("down", r["via3"] - r["plate"]),
                 ("nfet_01v8", ng - r["thick"]), ("nfet_g5v0d10v5", ng & r["thick"]), ("pfet_01v8", pg - r["thick"] - r["hvtp"]), ("pfet_01v8_hvt", (pg & r["hvtp"]) - r["thick"]), ("pfet_g5v0d10v5", pg & r["thick"])): new(n, x)
    bulk = l.make_layer("bulk")
    for n in MOS: l.extract_devices(db.DeviceExtractorMOS4Transistor(n), {"SD": r["nsd" if n[0] == "n" else "psd"], "G": r[n], "P": r["poly"], "W": bulk if n[0] == "n" else r["nwell"]})
    l.extract_devices(db.DeviceExtractorCapacitor(CAP, 1.0), {"P1": r["m3"], "P2": r["plate"]})
    for a, b in (("ntap", "nwell"), ("licon", "nsd"), ("licon", "psd"), ("licon", "ntap"), ("licon", "ptap"), ("licon", "poly"), ("licon", "li"), ("li", "mcon"), ("mcon", "m1"), ("m1", "via"), ("via", "m2"),
                 ("m2", "via2"), ("via2", "m3"), ("m3", "down"), ("down", "m4"), ("plate", "up"), ("up", "m4")): l.connect(r[a]); l.connect(r[b]); l.connect(r[a], r[b])
    for m, x in (("m3", (70, 5)), ("m4", (71, 5))): l.connect(r[m], l.make_text_layer(ly.layer(*x), m + " names"))
    l.connect_global(bulk, "bulk"); l.connect_global(r["ptap"], "bulk"); l.extract_netlist(); return alone(l.netlist(), macros.plain(cell.name))
class Say(db.GenericNetlistCompareLogger):
    def __init__(self): super().__init__(); self.said = []
    def net_mismatch(self, a, b, m): self.said.append("net %s and %s" % tuple(x.expanded_name() if x else "none" for x in (a, b)))
    def device_mismatch(self, a, b, m): self.said.append("%s and %s" % tuple(x.device_class().name if x else "none" for x in (a, b)))
    def match_devices_with_different_parameters(self, a, b): self.said.append("a size differs: %s" % a.device_class().name)
    def match_devices_with_different_device_classes(self, a, b): self.said.append("%s is %s" % (a.device_class().name, b.device_class().name))
    def pin_mismatch(self, a, b, m): self.said.append("pin %s and %s" % tuple(x.name() if x else "none" for x in (a, b)))
def same(a, b, ports):
    """[] if the two circuits are one, else what KLayout says of the difference"""
    ca, cb = one(a), one(b); names = sorted(n for x in ca.each_net() for n in x.name.split(",") if n)
    if names != ports: return ["pins %s and %s" % (names, ports)]
    say = Say(); cmp = db.NetlistComparer(say); cmp.max_depth = 50; cmp.max_branch_complexity = 1000
    for p in ports:
        x, y = ca.net_by_name(p), cb.net_by_name(p)
        if x is None or y is None: return ["the pin %s is no net of its own" % p]
        cmp.same_nets(ca, cb, x, y, True)
    ok = cmp.compare(a, b); return [] if ok and not say.said else sorted(say.said, key=lambda x: x.startswith("net ")) or ["not the same"]

# what it does
def states(nl, ctrl):
    """transistors as switches: of every way to give the nets 0 and 1 in which no net is joined to two different values or supplies, which nets are joined"""
    c = one(nl); dev = []; out = []
    for d in c.each_device():
        if d.device_class().name != CAP: dev.append((d.device_class().name[0] == "p", *(d.net_for_terminal(t).expanded_name() for t in "GSD")))
    dev = set(dev); nets = {n for d in dev for n in d[1:]}; free = sorted({d[1] for d in dev} - set(SUPPLY) - {"ctrl"})
    for v in itertools.product((0, 1), repeat=len(free)):
        val = dict(zip(free, v), ctrl=ctrl, **SUPPLY); up = {n: n for n in nets}
        def root(a):
            while up[a] != a: a = up[a]
            return a
        for p, g, s, d in dev:
            if val[g] != p: up[root(s)] = root(d)
        group = collections.defaultdict(set)
        for n in nets: group[root(n)].add(n)
        if all(len({val[n] for n in g if n in val}) < 2 and len(g & set(SUPPLY)) < 2 for g in group.values()): out.append(list(group.values()))
    return out
def works(nl):
    """[] if it is a switch, else what is wrong"""
    names = {n.expanded_name() for n in one(nl).each_net()}; ends = [e for e in ENDS if e <= names]; bad = []
    if len(ends) != 1: return ["it has not the pins of a switch: %s" % sorted(names)]
    for ctrl in (1, 0):
        s = states(nl, ctrl); joined = [next((g for g in groups if n in g), {n}) & (ends[0] | set(SUPPLY)) for groups in s for n in ends[0]]; rest = min(ends[0] - set(SUPPLY))
        want = [ends[0]] if ctrl else [{"bus"}, {"mod"}] if rest == "bus" else [{x, "VGND"} if x == rest else {x} for x in ends[0]]
        if not s: bad.append("ctrl %d: every state pulls a net two ways" % ctrl)
        elif any(j not in want for j in joined): bad.append("ctrl %d joins %s" % (ctrl, " | ".join(sorted({"+".join(sorted(j)) for j in joined}))))
    return bad

# the faults: (kind, how, title, what the comparison must say, what the look at the states must say, None if it still switches)
def erase(layer, box):
    def do(c):
        s = c.shapes(c.layout().layer(*layer)); hit = [x for x in s.each_touching(db.Box(*box)) if not x.is_text()]; old = db.Region([x.polygon for x in hit]); new = old - db.Region(db.Box(*box))
        if (old ^ new).is_empty(): raise Blind("nothing on %s in %s" % (layer, box))
        for x in hit: s.erase(x)
        s.insert(new)
    return do
def add(layer, box): return lambda c: lvs.put(c, layer, box)
def names(a, b): return lambda c: lvs.swap(c, (71, 5), a, b)
OURS, PIN = "tt_pg_1v8_hp_2", "tt_asw_3v3"
FAULTS = [(OURS, erase(LAYERS["m2"], (200, 219700, 1100, 220500)), "the wire from the inverter to the gates of the power transistor is cut", r"^net ", r"^ctrl 1 joins "),
          (OURS, add(LAYERS["m1"], (4000, 100500, 4200, 100800)), "a strip joins the supply and the switched supply", r"^the pin GPWR is no net of its own$", r"^it has not the pins of a switch: .*GPWR,VPWR"),
          (OURS, erase(LAYERS["li"], (1000, 100300, 8500, 100600)), "two of the 508 fingers of the power transistor have lost the wire between them", r"pfet_01v8", None),
          (OURS, add(LAYERS["poly"], (1100, 100725, 8450, 100745)), "one of the 508 fingers is 0.02 um longer", r"pfet_01v8", None),
          (OURS, erase(LAYERS["plate"], (1400, 17400, 8500, 17800)), "a plate of a capacitor is 0.3 um shorter", r"^a size differs: cap_mim_m3_1$", None),
          (OURS, names("VPWR", "GPWR"), "the switch is turned about: the labels VPWR and GPWR have changed places", r"cap_mim_m3_1", r"^ctrl 0: every state pulls a net two ways$"),
          (PIN, lambda c: lvs.take(c, LAYERS["via"], (4525, 21495, 4675, 21645)), "the via under the pin ctrl is taken out", r"^pins \[.*'bus', 'mod'\] and \[.*'bus', 'ctrl', 'mod'\]$", r"^ctrl [01] joins "),
          (PIN, add(LAYERS["thick"], (1900, 20100, 2550, 20900)), "one transistor of the first inverter stands under thick oxide", r"nfet_g5v0d10v5", None),
          (PIN, names("VDPWR", "VAPWR"), "the labels of the two supplies have changed places", r"^net |^pin |fet", None)]
OTHER = [(OURS, (("\nW=3683\n", "\nW=3675.75\n"),), "the power transistor has 507 fingers, in the schematic", r"^a size differs: pfet_01v8$", None),
         (OURS, (("pfet3_01v8.sym}", "nfet3_01v8.sym}"), ("model=pfet_01v8\n", "model=nfet_01v8\n")), "the power transistor is of the other kind, in the schematic", r"pfet_01v8 is nfet_01v8|nfet_01v8", r"^ctrl 1 joins GPWR \| VPWR$")]
UNSEEN = [(OURS, lambda c: c.layout().swap_layers(c.layout().layer(93, 44), c.layout().layer(94, 20)), "the implants of the two types have changed places")]      # KLayout's rules here do not ask for them

def fetch(name):
    d = os.environ.get("FILES"); f = name + ".sch"
    return lvs.held((pathlib.Path(d) / f).read_bytes() if d else urllib.request.urlopen(URL % (name.split("_")[1], name, name), timeout=60).read(), KINDS[name], f).decode()
def look(job):
    """in a process of its own, with the chip as it was read: what the comparison and the look at the states say"""
    name, k = job
    try:
        ly = CUT[name].dup(); text = TEXT[name]
        if k is not None and k < len(FAULTS): FAULTS[k][1](ly.top_cell())
        elif k is not None:
            for a, b in OTHER[k - len(FAULTS)][1]:
                if text.count(a) != 1: raise Blind("the schematic has not one %r" % a)
                text = text.replace(a, b)
        b, ports = drawn(text, name)
        a = circuit(ly.top_cell()) if k is None or k < len(FAULTS) else b
        if a is b: a = circuit(CUT[name].top_cell())
        return same(a, b, ports), works(b if k is not None and k >= len(FAULTS) else a), [len(states(a, c)) for c in (1, 0)], sum(1 for _ in one(a).each_device())
    except Exception as e: return "%s: %s" % (type(e).__name__, e)
def magic(w, pdk, name, k):
    """the same by magic and netgen; of the faults only those of the layout"""
    d = w / (name if k is None else "fault%d" % k); d.mkdir(); ly = CUT[name].dup()
    if k is not None: (FAULTS + UNSEEN)[k][1](ly.top_cell())
    lvs.write(ly, d / "layout.gds"); (d / "schematic.spice").write_text(spice(TEXT[name], name)); lvs.extract(d, pdk, name)
    (d / "lvs.tcl").write_text("lvs {%s %s} {%s %s} %s %s -json\n" % (d / "layout.spice", name, d / "schematic.spice", name, pdk / lvs.SETUP, d / "lvs.rpt"))
    lvs.sh(d / "netgen.log", d, "netgen", "-batch", "source", d / "lvs.tcl", MAGIC_EXT_USE_GDS=1); return lvs.judge(d, {name}, name)
def main(w):
    global CUT, TEXT
    TEXT = {n: fetch(n) for n in KINDS}; good = True; pdk = lvs.library()[0] if os.environ.get("PDK") else None
    chip = macros.chip(w, sorted(set(LAYERS.values()) | MUTE | {(70, 5), (71, 5)}), REST); frames = [c for c in chip.each_cell() if macros.plain(c.name) == "openframe_project_wrapper"]
    if len(frames) != 1: raise Blind("%d frames" % len(frames))
    count = collections.Counter(macros.plain(i.cell.name) for i in frames[0].each_inst()); CUT = {n: macros.cut(chip, n) for n in KINDS}
    def tell(ok, title, what):
        nonlocal good; good &= ok; print("%s %-98s %s" % ("ok " if ok else "BAD", title, what), flush=True)
    mine = {n: k for n, k in count.items() if re.match("tt_(pg|asw)_", n)}; tell(set(mine) == set(KINDS), "the kinds of switch in the frame", "%d, %d switches in all" % (len(mine), sum(mine.values())))
    jobs = [(n, None) for n in sorted(KINDS, key=lambda n: -CUT[n].top_cell().bbox().height())] + [(f[0], k) for k, f in enumerate(FAULTS + OTHER)]
    out = dict(zip(jobs, lvs.each(look, jobs, min(len(jobs), os.cpu_count() or 1))))
    for (n, k), said in out.items():
        if isinstance(said, str): raise Blind("%s: %s" % (n if k is None else (FAULTS + OTHER)[k][2], said))
        bad, wrong, count, parts = said
        if k is None: tell(not bad and not wrong, "%s, %d in the frame, IS ITS SCHEMATIC, AND SWITCHES" % (n, mine[n]), "; ".join((bad + wrong)[:3]) or "%d parts, those side by side as one; states with ctrl high: %d, low: %d" % (parts, *count))
        else:
            _, _, title, a, b = (FAULTS + OTHER)[k]
            tell(any(re.search(a, x) for x in bad) and (any(re.search(b, x) for x in wrong) if b else not wrong), "%s, fault: %s" % (n, title), next((x for x in bad if re.search(a, x)), bad[:2]) + " || " + ("; ".join(wrong) or "it still switches"))
    if not pdk: print("--  magic and netgen were not asked: PDK is not set")
    else:
        jobs = [(n, None) for n in KINDS] + [(f[0], k) for k, f in enumerate(FAULTS + UNSEEN)]
        with ThreadPoolExecutor(os.cpu_count() or 4) as e: out = list(e.map(lambda j: magic(w, pdk, *j), jobs))
        for (n, k), (ok, nets, parts, bad, sizes, final) in zip(jobs, out):
            tell(ok if k is None else not ok, "by magic and netgen: %s%s" % (n, "" if k is None else ", fault: " + (FAULTS + UNSEEN)[k][2]), "%s; nets: %d and %d; parts: %d and %d%s" % (final, *nets, *parts, "; a size differs" if sizes else ""))
    print("AS IT SHOULD BE" if good else "NOT AS IT SHOULD BE"); return 0 if good else 1
if __name__ == "__main__":
    rc = 2
    try:
        sys.stdout.reconfigure(errors="backslashreplace")
        if sys.argv[1:]: raise Blind("usage: switches.py")
        if os.environ.get("OUT"): W = pathlib.Path(os.environ["OUT"]).resolve(); W.mkdir(parents=True); rc = main(W)
        else:
            with tempfile.TemporaryDirectory() as d: rc = main(pathlib.Path(d).resolve())
    except Exception as e: print("COULD NOT LOOK: %s: %s" % (type(e).__name__, e)); rc = 2
    sys.exit(rc)
