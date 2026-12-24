#!/usr/bin/env python3
"""The cells of the chip, from their transistors to their functions.

run_w5.sh takes each cell of the netlist for what the liberty file says that it computes, and each flip-flop for dfxtp_model.v; lvs.py finds in the layout, for
each kind of cell, the transistors of the library's SPICE. This is the step between the two: do those transistors compute that function? Each kind that the
netlist has is taken as a net of switches, and every input is tried.
HOW: a transistor conducts if its gate is on, does not if it is off, and may if its gate is not known. A node is 1 if a way of p transistors that conduct leads
to a 1 and no way that may conduct leads to a 0; 0 the other way round, by n transistors; else it is not known. So a node with no driver, a node with two, and a
level that comes only through the wrong kind of transistor are all "not known", and an output must be known. All starts as not known, and no node lives on
its charge: a flip-flop must hold its value by transistors that conduct.
The flip-flop has states: from no knowledge, every change of CLK or of D is followed to every state that can be reached. Its nets that hang on CLK alone are
taken to switch before the rest answers: the cell itself relies on it.

usage: cells.py      PDK: the folder sky130A of open_pdks 8afc8346. NETLIST: the netlist's file; without it it is fetched. All three files are held to
their hashes. Seconds. exit 0: as it should be · 1: something came out otherwise · 2: it could not look
WHAT IT IS NOT: a word on time, on the sizes of the transistors, on voltage or on leakage; the wells, the diode and the decoupling cells compute nothing. The two supplies and the
inputs are taken as driven hard: a short between two of them changes no output here, and is not looked for."""
import collections, hashlib, itertools, os, pathlib, re, sys, urllib.request
HD = "sky130_fd_sc_hd__"; PWR, GND = "VPWR", "VGND"; X = None
LIB = "libs.ref/sky130_fd_sc_hd/"; TOP = "tt_um_saltworks_ndf_c32"
URL = "https://raw.githubusercontent.com/TinyTapeout/tinytapeout-sky-26c/30c4fad4948e83e235ef47cce73258b3e00bd328/projects/%s/%s.v" % (TOP, TOP)
SPICE = "304da9725492089107bb20840a4020558b028487d300f8df79bbbad5332aaa99"; LIBERTY = "8e78e14442062dba34d414fca6490b2f6b96038d4510d1438ca44fee31487135"
NETLIST = "38a4686f264fe8143f2a1e6939bd2058c14c28abd5d77a05f9f85fd3aede209c"        # the three that lvs.py and run_w5.sh take
class Blind(Exception): pass
def spice(text, used):
    """kind -> (its pins, its switches (type, gate, one end, other end)); a resistor is a switch that is on for both levels"""
    out = {}
    for m in re.finditer(r"^\.subckt (\S+) ([^\n]*)\n(.*?)^\.ends", text, re.M | re.S):
        if m[1] not in used: continue
        sw = []
        for l in m[3].split("\n"):
            t = l.split()
            if not t or t[0][0] == "*": continue
            i = next((i for i, x in enumerate(t) if x.startswith("sky130_fd_pr__")), None); kind = t[i][14:] if i else l
            if kind in ("nfet_01v8", "special_nfet_01v8", "pfet_01v8_hvt") and i == 5: sw.append(("p" if kind[0] == "p" else "n", t[2], t[1], t[3]))
            elif kind == "res_generic_po" and i == 3: sw.append(("r", PWR, t[1], t[2]))
            elif kind != "diode_pw2nd_05v5": raise Blind("%s: what is %s?" % (m[1], l))
        out[m[1]] = (m[2].split(), sw)
    return out
def liberty(text, used):
    """kind -> ({output: its function as Python}, its inputs, has it a flip-flop)"""
    out = {}
    for c in re.split(r"^\s*cell \(", text, flags=re.M)[1:]:
        name = c[:c.index(")")].strip('" ')
        if name not in used: continue
        fun, ins = {}, []
        for p in re.split(r"^\s*pin \(", c, flags=re.M)[1:]:
            pin = p[:p.index(")")].strip('" '); d = re.search(r'\bdirection\s*:\s*"?(\w+)', p); f = re.search(r'^\s*function\s*:\s*"([^"]*)"', p, re.M)
            if d and d[1] == "input": ins.append(pin)
            elif f: fun[pin] = f[1]
            elif d: raise Blind("%s: the output %s has no function" % (name, pin))
        ff = re.search(r"^\s*ff \(([^)]*)\)\s*\{(.*?)\}", c, re.M | re.S)
        out[name] = (fun, ins, ff and (ff[1].replace('"', "").replace(" ", ""), dict(re.findall(r'(\w+)\s*:\s*"([^"]*)"', ff[2]))))
    return out
def value(fun, env):
    e = fun.replace("!", " not ").replace("&", " and ").replace("|", " or ")
    if not re.fullmatch(r"[\w\s()]*", e): raise Blind("a function that is not read: " + fun)
    return int(bool(eval(e, {"__builtins__": {}}, env)))
def settle(sw, given, start):
    """the nodes when nothing changes any more: from `start`, first every node that may change is taken as not known, then what is known is worked out"""
    nodes = {n for s in sw for n in s[1:]} | set(given); on = {"n": 1, "p": 0}
    def drive(v):
        def reach(seeds, may, only):
            got, todo = set(seeds), list(seeds)
            while todo:
                a = todo.pop()
                for t, g, b, c in sw:
                    if a not in (b, c) or (only and t not in (only, "r")): continue
                    if t != "r" and v[g] != on[t] and not (may and v[g] is X): continue
                    o = c if a == b else b
                    if o not in got and o not in given: got.add(o); todo.append(o)
            return got
        one, zero = [n for n in given if given[n] == 1], [n for n in given if given[n] == 0]; dark = [n for n in given if given[n] is X]
        s1, s0 = reach(one, False, "p"), reach(zero, False, "n"); m1, m0 = reach(one + dark, True, None), reach(zero + dark, True, None)
        return {n: given[n] if n in given else 1 if n in s1 and n not in m0 else 0 if n in s0 and n not in m1 else X for n in nodes}
    v = {n: given[n] if n in given else start.get(n) for n in nodes}
    while True:                                             # what may change is not known
        w = drive(v); w = {n: v[n] if v[n] == w[n] or n in given else X for n in nodes}
        if w == v: break
        v = w
    while True:                                             # and then the rest is worked out
        w = drive(v); w = {n: w[n] if v[n] is X else v[n] for n in nodes}
        if w == v: return v
        v = w
def gate(pins, sw, fun, ins):
    """a cell without a state: "" if every output is the function at every input, else the first place where it is not"""
    for vec in itertools.product((0, 1), repeat=len(ins)):
        env = dict(zip(ins, vec)); v = settle(sw, {PWR: 1, GND: 0, **env}, {})
        for o, f in fun.items():
            if v.get(o) != value(f, env): return "%s is %s at %s, and the function says %d" % (o, v.get(o), env, value(f, env))
    return ""
def flop(pins, sw):
    """dfxtp: Q takes D when CLK rises, and nothing else changes it; ("" or the first fault, the number of states)"""
    base = {PWR: 1, GND: 0}
    def step(v, clk, d):
        given = {**base, "CLK": clk, "D": d}
        if v.get("CLK") != clk:                             # the nets that hang on CLK alone go first
            alone = settle(sw, {**base, "CLK": clk, "D": X}, {}); v = {**v, **{n: x for n, x in alone.items() if x is not X and settle(sw, {**base, "CLK": 1 - clk, "D": X}, {})[n] == 1 - x}}
        return settle(sw, given, v)
    seen, todo = set(), []
    for d in (0, 1):
        v = settle(sw, {**base, "CLK": 0, "D": d}, {}); todo.append((v, X))
    while todo:
        v, q = todo.pop(); key = (tuple(sorted(v.items(), key=str)), q)
        if key in seen: continue
        seen.add(key)
        if q is not X and v["Q"] != q: return "Q is %s and should be %d, with CLK %d and D %d" % (v["Q"], q, v["CLK"], v["D"]), len(seen)
        for clk, d in ((1 - v["CLK"], v["D"]), (v["CLK"], 1 - v["D"])): todo.append((step(v, clk, d), v["D"] if clk > v["CLK"] else q))
    return "" if any(q is not X for _, q in seen) else "Q is never known", len(seen)
def look(name, cell, lib):
    fun, ins, ff = lib; pins, sw = cell
    if set(pins) - {PWR, GND, "VPB", "VNB"} != set(ins) | set(fun): return "pins: %s here, %s there" % (sorted(pins), sorted([*ins, *fun]))
    if ff:
        if ins and (sorted(ins), fun, ff[1].get("clocked_on"), ff[1].get("next_state")) != (["CLK", "D"], {"Q": ff[0].split(",")[0]}, "CLK", "D"): return "a flip-flop of another kind: %s %s" % (fun, ff)
        return flop(pins, sw)[0]
    return gate(pins, sw, fun, ins)
def held(data, sha, what):
    if hashlib.sha256(data).hexdigest() != sha: raise Blind("%s is not sha256 %s" % (what, sha))
    return data.decode()
def main():
    if sys.argv[1:] or not os.environ.get("PDK"): raise Blind("usage: PDK=... cells.py")
    pdk = pathlib.Path(os.environ["PDK"]) / LIB; own = os.environ.get("NETLIST")
    sp, li = (held((pdk / f).read_bytes(), sha, f) for f, sha in (("spice/sky130_fd_sc_hd.spice", SPICE), ("lib/sky130_fd_sc_hd__tt_025C_1v80.lib", LIBERTY)))
    nl = held(pathlib.Path(own).read_bytes() if own else urllib.request.urlopen(URL, timeout=60).read(), NETLIST, "the netlist")
    used = collections.Counter(re.findall(r"^\s*(sky130_\w+)\s", nl, re.M)); cells, lib = spice(sp, used), liberty(li, used)
    if set(cells) != set(used): raise Blind("not in the SPICE: %s" % sorted(set(used) - set(cells)))
    none = sorted(k for k in used if k not in lib or not lib[k][0]); good = True
    if any(not re.match(HD + r"(fill|decap|tapvpwrvgnd|diode)_", k) for k in none): raise Blind("no function for %s" % none)
    todo = sorted(set(used) - set(none)); bad = {k: r for k in todo for r in [look(k, cells[k], lib[k])] if r}; good &= not bad
    flops = [k for k in todo if lib[k][2]]
    print("%s THE TRANSISTORS COMPUTE THE FUNCTIONS: %d kinds, %d cells of the chip, %d transistors in the kinds; %s; no function, not looked at: %d kinds" % (
        "ok " if not bad else "BAD", len(todo), sum(used[k] for k in todo), sum(s[0] != "r" for k in todo for s in cells[k][1]), "; ".join("%s: %d states" % (k[len(HD):], flop(*cells[k])[1]) for k in flops), len(none)))
    for k, r in bad.items(): print("   ", k, r)
    # controls: a transistor of the other type, one that always conducts, and all transistors of one type on one gate taken out (one alone may be a second finger)
    other, short, out = [], [], []
    for k in todo:
        pins, sw = cells[k]; one = [i for i, x in enumerate(sw) if x[0] != "r"]
        for i in one:
            for to, new in ((other, ({"n": "p", "p": "n"}[sw[i][0]], *sw[i][1:])), (short, ("r", *sw[i][1:]))): to.append((k, sw[i], look(k, (pins, sw[:i] + [new] + sw[i + 1:]), lib[k])))
        for g in sorted({sw[i][:2] for i in one}): out.append((k, g, look(k, (pins, [x for x in sw if x[:2] != g]), lib[k])))
    for title, tried in (("one transistor of the other type", other), ("one transistor that always conducts", short), ("one gate with no n, or no p, transistor", out)):
        miss = [(k, x) for k, x, r in tried if not r]; good &= bool(tried) and not miss
        print("%s fault: %s: %d of %d refused %s" % ("BAD" if miss else "ok ", title, len(tried) - len(miss), len(tried), miss[:4] or ""))
    # each kind against the function of each other kind with the same pins: refused, unless the two functions are the same
    table = lambda k: [value(f, dict(zip(sorted(lib[k][1]), x))) for _, f in sorted(lib[k][0].items()) for x in itertools.product((0, 1), repeat=len(lib[k][1]))]
    pairs = [(a, b) for a in todo for b in todo if a != b and a not in flops and b not in flops and {*lib[a][0]} == {*lib[b][0]} and {*lib[a][1]} == {*lib[b][1]}]
    wrong = [(a, b) for a, b in pairs if (look(a, cells[a], lib[b]) == "") != (table(a) == table(b))]; differ = sum(table(a) != table(b) for a, b in pairs); good &= not wrong and differ > 0
    print("%s fault: each kind against the function of another with the same pins: %d of %d refused, and the %d with the same function pass %s" % ("ok " if not wrong else "BAD", differ - sum(table(a) != table(b) for a, b in wrong), differ, len(pairs) - differ, wrong[:4] or ""))
    print("AS IT SHOULD BE" if good else "NOT AS IT SHOULD BE"); return 0 if good else 1
if __name__ == "__main__":
    try: rc = main()
    except (Blind, OSError, TypeError, KeyError, ValueError) as e: print("COULD NOT LOOK: %s: %s" % (type(e).__name__, e)); rc = 2
    sys.exit(rc)
