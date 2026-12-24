#!/usr/bin/env python3
"""Which leg of the package each pad of the shuttle's chip is tied to: Tiny Tapeout's list, held against the ring maker's own bonding diagram.

ring.py ends at the 44 pads and speaks of them by the names that the chip's file has at its top, gpio[k]. The wires from there to the 64 legs are in no file of the chip. Two public
documents speak of them, by two hands: the table in the document of Tiny Tapeout's multiplexer, at the commit that the shuttle names, which pads.py reads too, and a drawing of August
2021 by Efabless, who made the ring: the die in its package, with a red line for each wire.
PADS: the glass over the chip has 63 openings, and in each lies one of the 63 names at the chip's top.
DIAGRAM: the drawing has 64 legs and 63 red lines; each line goes from one opening to one leg, and no two share one. The place of the die in the drawing gives the opening. Of the
eight ways to lay the drawing on the chip, turned or seen in a mirror, one fits, and that is the way it is drawn. The drawing's plan of the package gives the numbers of the legs, and its words "pin 1" stand at the first.
LEGS: the name in the opening is the one that the table has for that leg, for all 63; leg 19 has no wire and no name in either.
CONTROLS: eight faults, two in the table, four in the drawing and two in the chip; each must be refused by its own question, in the words that belong to it.

usage: legs.py      python3 with klayout. FILES: a folder that has the chip's file, INFO.md and the drawing; without it they are fetched. All are held to their hashes. Some seconds.
exit 0: as it should be · 1: something came out otherwise · 2: it could not look
WHAT IT IS NOT: a look at a package. The drawing is of the first chips with this ring; which one the packager of this shuttle was given is not public, as far as we found.
Nor can it tell vddio, vssio, vdda1 and vssa1 each from its second pad (_2 in the drawing): the list has one name for both."""
import collections, copy, itertools, math, os, pathlib, re, sys, tempfile, urllib.request, zlib
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import lvs, macros, pads
import klayout.db as db
from lvs import Blind
from pads import Fault
TOP = "caravel_openframe"; NAMES, GLASS = (72, 5), (76, 20); SIDES = ("left", "bottom", "right", "top")
BOND = "caravel_qfn_bond.pdf"; URL = "https://raw.githubusercontent.com/chipfoundry/caravel_board/b26e1ed5296f7f41d1a0337cd437ca5e2950ceae/docs/" + BOND; SHA = "cd03caf1fc20aea3cb7c6f801623e9dde7f4d7c95809b4413d829eb88109a513"
# --- the three sources
def openings(ly):
    """the openings in the glass, each with the names that lie in it, in micrometres; and the number of all names"""
    top = [c for c in ly.each_cell() if macros.plain(c.name) == TOP]
    if len(top) != 1: raise Blind("%d cells %s in the chip" % (len(top), TOP))
    names = [(s.text_string, db.Point(s.text.x, s.text.y)) for s in top[0].shapes(ly.layer(*NAMES)).each() if s.is_text()]; u = ly.dbu
    return [(tuple(x * u for x in (b.left, b.bottom, b.right, b.top)), [n for n, p in names if b.contains(p)]) for q in db.Region(top[0].begin_shapes_rec(ly.layer(*GLASS))).merged().each() for b in [q.bbox()]], len(names)
def table(text):
    """leg -> name, from the table for this kind of chip in the document; a bare number k is gpio[k]"""
    part = text[text.index("### SKY130 Open Frame chips"):]; part = part[:part.index("\n###", 5)]; rows = re.findall(r"^\| *(\d+) *\| *(\S+) *\|", part, re.M); out = {int(a): "gpio[%s]" % b if b.isdigit() else b for a, b in rows}
    if len(rows) != 64 or sorted(out) != list(range(1, 65)): raise Blind("the table has %d rows" % len(rows))
    return out
def mul(a, b): return (a[0] * b[0] + a[1] * b[2], a[0] * b[1] + a[1] * b[3], a[2] * b[0] + a[3] * b[2], a[2] * b[1] + a[3] * b[3], a[4] * b[0] + a[5] * b[2] + b[4], a[4] * b[1] + a[5] * b[3] + b[5])
WIDE = {**{str(d): 556 for d in range(10)}, "p": 556, "i": 222, "n": 556, " ": 278}      # Helvetica, for the numbers and for "pin 1"
def drawing(data):
    """the red lines, the boxes and the texts, each with its middle, of the page as a reader sees it, x to the right and y upwards"""
    if len(re.findall(rb"/Type\s*/Page\b(?!s)", data)) != 1 or not re.search(rb"/Rotate 90\b", data): raise Blind("the drawing is not one page, turned by 90 degrees")
    see = lambda m, x, y: (m[1] * x + m[3] * y + m[5], -(m[0] * x + m[2] * y + m[4])); at = data.index(b"stream", data.index(b"/Length")) + 6; ops = zlib.decompressobj().decompress(data[at:].lstrip(b"\r\n")).decode("latin-1")
    ctm, stack, args, lines, boxes, texts, path, red, tm, lead = (1, 0, 0, 1, 0, 0), [], [], [], [], [], [], False, None, 0
    def show(s):
        nonlocal tm
        w = sum(WIDE.get(c, 556) for c in s) / 1000 * size; texts.append((s, see(mul(tm, ctm), w / 2, 0.36 * size))); tm = mul((1, 0, 0, 1, w, 0), tm)
    def down(x, y):
        nonlocal tm, line
        line = tm = mul((1, 0, 0, 1, x, y), line)
    size, line = 0, None
    for t in re.findall(r"\[(?:\((?:\\.|[^\\)])*\)|[^\]])*\]|\((?:\\.|[^\\)])*\)|/[^\s/\[\](]+|[^\s/\[\](]+", ops):
        if t[0] in "([/" or re.fullmatch(r"[-+]?[\d.]+", t): args.append(t); continue
        v = [float(a) for a in args if a[0] not in "([/"]
        if t == "q": stack.append((ctm, red))
        elif t == "Q": ctm, red = stack.pop()
        elif t == "cm": ctm = mul(v, ctm)
        elif t == "RG": red = v == [1, 0, 0]
        elif t == "m": path = [v]
        elif t == "l": path.append(v)
        elif t == "re": boxes.append([see(ctm, v[0] + a * v[2], v[1] + b * v[3]) for a, b in ((0, 0), (1, 1))])
        elif t == "S":
            if red and path: lines.append([see(ctm, *p) for p in path])
            path = []
        elif t == "BT": line = tm = (1, 0, 0, 1, 0, 0)
        elif t == "Tf": size = v[0]
        elif t == "TL": lead = v[0]
        elif t == "Tm": line = tm = tuple(v)
        elif t == "Td": down(*v)
        elif t in ("Tj", "'"):
            if t == "'": down(0, -lead)
            show(args[-1][1:-1])
        elif t == "TJ":
            for s, k in re.findall(r"\(((?:\\.|[^\\)])*)\)|([-\d.]+)", args[-1]):
                if k: tm = mul((1, 0, 0, 1, -float(k) / 1000 * size, 0), tm)
                else: show(s)
        elif t not in ("w", "M", "J", "j", "gs", "Do", "rg", "ET", "f"): raise Blind("the drawing has the operator %s" % t)
        args = []
    return lines, boxes, texts
# --- the questions
def mid(b): return tuple((b[0][k] + b[1][k]) / 2 for k in (0, 1))
def around(c):
    """64 places at the four sides of a square, each as (side, how many from the first), against the clock from the upper left corner"""
    lo, hi = ([f(p[k] for p in c) for k in (0, 1)] for f in (min, max)); at = collections.defaultdict(list)
    for i, (x, y) in enumerate(c): d = (x - lo[0], y - lo[1], hi[0] - x, hi[1] - y); s = d.index(min(d)); at[s].append(((-y, x, y, -x)[s], i))
    if sorted(map(len, at.values())) != [16] * 4: raise Blind("the drawing's legs are not 16 at each side")
    return {i: (SIDES[s], n) for s, v in at.items() for n, (_, i) in enumerate(sorted(v))}
def holes(op, names):
    bad = [n for _, n in op if len(n) != 1]
    if bad or len(op) != 63 or names != 63: raise Fault("%d openings and %d names; not one name in an opening: %s" % (len(op), names, bad[:3]))
    return "63 openings in the glass, one name of the chip's top in each"
def legs(draw):
    """leg -> the end of its line at the die"""
    lines, boxes, texts = draw; kinds = collections.defaultdict(list)
    for b in boxes: kinds[tuple(sorted(round(abs(b[1][k] - b[0][k])) for k in (0, 1)))].append(b)
    kinds = sorted((k, v) for k, v in kinds.items() if len(v) == 64)
    if len(kinds) != 2 or any(len(l) != 2 for l in lines): raise Blind("the drawing has not one plan and one package with 64 legs, and straight lines")
    real = [mid(b) for b in kinds[-1][1]]; plan = [(int(s), p) for s, p in texts if s.isdigit()]
    if sorted(n for n, _ in plan) != list(range(1, 65)): raise Fault("the plan's numbers are not 1 to 64")
    at = {w: plan[i][0] for i, w in around([p for _, p in plan]).items()}; leg = {i: at[w] for i, w in around(real).items()}; one = [p for s, p in texts if s == "pin 1"]
    first = leg[min(range(64), key=lambda i: math.dist(one[0], real[i]))] if len(one) == 1 else None
    if first != 1: raise Fault('"pin 1" stands at the leg %s' % first)
    out = {}
    for l in lines:
        hit = [(leg[i], l[1 - e]) for e in (0, 1) for i, b in enumerate(kinds[-1][1]) if all(min(b[0][k], b[1][k]) <= l[e][k] <= max(b[0][k], b[1][k]) for k in (0, 1))]
        if len(hit) != 1 or hit[0][0] in out: raise Fault("a line does not end at one leg that no other has: %s" % [h[0] for h in hit])
        out[hit[0][0]] = hit[0][1]
    if len(out) != 63: raise Fault("%d lines" % len(out))
    return out
WAYS = {"as it is drawn": (0, 1, 1), "turned by 90 degrees": (1, -1, 1), "turned by 180": (0, -1, -1), "turned by 270": (1, 1, -1), "in a mirror": (0, -1, 1), "in a mirror, upside down": (0, 1, -1), "in a mirror, turned by 90": (1, 1, 1), "in a mirror, turned by 270": (1, -1, -1)}
def lay(op, ends):
    """leg -> name of the opening, for the one way that fits: every end is less than half as far from its opening as from any other, and no two share one"""
    hole = [((b[0] + b[2]) / 2, (b[1] + b[3]) / 2) for b, _ in op]; fits, rest = {}, []
    for way, (turn, *sign) in WAYS.items():
        p = {n: tuple(sign[k] * e[k ^ turn] for k in (0, 1)) for n, e in ends.items()}; fit = []
        for k in (0, 1): a, b, c, d = (f(q[k] for q in v) for v in (p.values(), hole) for f in (min, max)); fit.append(((d - c) / (b - a), c - a * (d - c) / (b - a)))
        near = {n: sorted((math.dist([q[k] * fit[k][0] + fit[k][1] for k in (0, 1)], h), i) for i, h in enumerate(hole))[:2] for n, q in p.items()}; good = sum(v[0][0] < v[1][0] / 2 for v in near.values()); own = len({v[0][1] for v in near.values()})
        if good == own == len(p): fits[way] = (near, fit)
        else: rest.append(min(good, own))
    if list(fits) != ["as it is drawn"]: raise Fault("the drawing fits the chip: %s" % (", ".join(fits) or "in no way"))
    near, fit = fits["as it is drawn"]
    return {n: "/".join(op[v[0][1]][1]) for n, v in near.items()}, "63 lines, each from an opening to a leg of its own; an end is at most %.0f um from its opening's middle, and no other opening is nearer than %.0f; one scale for x and one for y, %.1f %% apart; laid in any of the 7 other ways at most %d of 63 ends fit" % (
        max(v[0][0] for v in near.values()), min(v[1][0] for v in near.values()), 100 * abs(fit[0][0] / fit[1][0] - 1), max(rest))
def agree(tab, op, draw):
    got, _ = lay(op, legs(draw)); bad = ["leg %d: %s by the drawing, %s by the table" % (n, got.get(n, "NC"), tab[n]) for n in tab if re.sub(r"_2$", "", got.get(n, "NC")) != tab[n]]
    if bad: raise Fault("%d legs differ; %s" % (len(bad), "; ".join(bad[:2])))
    return "64 of 64, leg %s without a wire in both" % ", ".join(str(n) for n in tab if n not in got)
# --- the faults
def swap(d, a, b): d[a], d[b] = d[b], d[a]
def lines(t, o, d): (a, b), (c, e) = d[0][:2]; d[0][:2] = [[a, e], [c, b]] if math.dist(a, c) < math.dist(b, e) else [[c, b], [a, e]]
def mirror(t, o, d):
    for v in (d[0], d[1]): v[:] = [[(-x, y) for x, y in p] for p in v]
    d[2][:] = [(s, (-x, y)) for s, (x, y) in d[2]]
def numbers(t, o, d): i, j = ([k for k, (s, _) in enumerate(d[2]) if s == n][0] for n in ("31", "32")); d[2][i], d[2][j] = ("32", d[2][i][1]), ("31", d[2][j][1])
def corner(t, o, d): i = [k for k, (s, _) in enumerate(d[2]) if s == "pin 1"][0]; d[2][i] = ("pin 1", next(l[e] for l in d[0] for e in (0, 1) if l[e] == max((p for q in d[0] for p in q), key=lambda p: p[0] - p[1])))
def names(t, o, d): i, j = ([k for k, (_, n) in enumerate(o) if n == ["gpio[%d]" % g]][0] for g in (14, 15)); o[i], o[j] = (o[i][0], o[j][1]), (o[j][0], o[i][1])
def shifted(t, o, d): u = {n: t[n % 64 + 1] for n in t}; t.update(u)
def outside(t, o, d): i = [k for k, (_, n) in enumerate(o) if n == ["gpio[14]"]][0]; o[i] = (o[i][0], [])
FAULTS = [("two legs of the table exchanged", lambda t, o, d: swap(t, 31, 32), r"^2 legs differ; leg 31: gpio\[0\] by the drawing, gpio\[1\] by the table"), ("the table begins one leg later", shifted, r"^\d\d legs differ; leg 1: vssa2 by the drawing, gpio\[25\] by the table"),
          ("two lines of the drawing change their legs", lines, r"^2 legs differ; "), ("the drawing seen in a mirror", mirror, r"^the drawing fits the chip: in a mirror$"), ("two numbers of the plan exchanged", numbers, r"^2 legs differ; leg 31: gpio\[1\] by the drawing, gpio\[0\] by the table"),
          ('"pin 1" at another corner', corner, r'^"pin 1" stands at the leg \d+$'), ("two names of the chip exchanged", names, r"^2 legs differ; leg 50: gpio\[15\] by the drawing, gpio\[14\] by the table"), ("a name of the chip outside its opening", outside, r"not one name in an opening: \[\[\]\]$")]
def fetch():
    d = os.environ.get("FILES"); return lvs.held((pathlib.Path(d) / BOND).read_bytes() if d else urllib.request.urlopen(URL, timeout=60).read(), SHA, BOND)
def main(w):
    text = pads.fetch("INFO.md"); tab = table(text); op, n = openings(macros.chip(w, [NAMES, GLASS])); draw = drawing(fetch()); good = True
    def ask(title, f, *a, want=None):
        nonlocal good
        try: said, ok = f(*a), want is None
        except Fault as e: said, ok = str(e), bool(want and re.search(want, str(e)))
        good &= ok; print("%s %-62s %s" % ("ok " if ok else "BAD", title, said), flush=True)
    def whole(t, o, d): holes(o, n); return agree(t, o, d)
    ask("EACH PAD HAS AN OPENING AND A NAME", holes, op, n); ask("THE DRAWING TIES EACH OF THEM TO A LEG", lambda: lay(op, legs(draw))[1]); ask("THE TABLE HAS THE SAME NAME AT EACH LEG", agree, tab, op, draw)
    for title, change, want in FAULTS: t, o, d = copy.deepcopy((tab, op, draw)); change(t, o, d); ask("fault: " + title, whole, t, o, d, want=want)
    at = {v: k for k, v in tab.items()}; pin, _ = pads.pinout(text); ours = {s: at["gpio[%d]" % p] for s, p in pin.items()}; print("our signals, each with its leg: " + ", ".join("%s %d" % x for x in sorted(ours.items())))
    print("AS IT SHOULD BE" if good else "NOT AS IT SHOULD BE"); return 0 if good else 1
if __name__ == "__main__":
    rc = 2
    try:
        sys.stdout.reconfigure(errors="backslashreplace")
        if sys.argv[1:]: raise Blind("usage: legs.py")
        with tempfile.TemporaryDirectory() as d: rc = main(pathlib.Path(d))
    except Exception as e: print("COULD NOT LOOK: %s: %s" % (type(e).__name__, e)); rc = 2
    sys.exit(rc)
