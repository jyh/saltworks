#!/usr/bin/env python3
"""Verilog's rules as PortPrint.lean says them, against two readers of Verilog.

`printed_design` rests on `Ex.size`, `Ex.sgn`, `Ex.ev` and `Decl.val` (widths, signs, context, assignment) and on the text of `Ex.text`. Here random nested
expressions, with all operators, mixed widths and signs, are written in that text; Icarus gives their values on random inputs, once from the text and
once from what yosys reads in it, and each value must be the one that `Decl.val` gives. The definitions are cut out of the Lean files, not copied.
CONTROLS (--mutants): 18 faults put into the rules or the text: both readers must disagree with each.
usage: rules.py SCRATCH [SEEDS | --mutants]      lean, yosys, iverilog and vvp on the path; seconds"""
import pathlib, re, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
H = pathlib.Path(__file__).resolve().parent; R = H.parents[1] / "Refine"; TOOLCHAIN = H.parents[3] / "lean-toolchain"
def cut(f, a, b):
    s = (R / f).read_text(encoding="utf-8"); assert s.count(a) == 1 and b in s[s.index(a):], (f, a, b)
    return s[s.index(a):s.index(b, s.index(a))]
P = "PortPrint.lean"
# the definitions alone, no proofs and no design; so Lean's core is enough
DEFS = "abbrev W := BitVec 32\n" + cut("HostPort.lean", "structure Regs where", "/-- `word`") + cut(P, "/-- The registers, and what comes in", "/-! ## The wires -/") \
    + cut(P, "/-! ## Verilog: the expressions", "/-! ## The printer: a wire for each node -/") + cut(P, "def Sg.name", "/-! ## The module -/") \
    + cut(P, "/-! ### Its text -/", "/-- The design as a combinational module")
T = (H / "rules.lean").read_text(encoding="utf-8")
MUT = {
    "a condition takes the first branch's sign": ("  | .cond _ a b => a.sgn && b.sgn\n", "  | .cond _ a b => a.sgn\n"),
    "a sum is signed if one side is": ("  | .add a b => a.sgn && b.sgn\n", "  | .add a b => a.sgn || b.sgn\n"),
    "a comparison at the first side's width": ("      let w := max (a.size ρ) (b.size ρ)\n", "      let w := a.size ρ\n"),
    "a comparison without a sign": ("      let s := a.sgn && b.sgn\n", "      let s := false\n"),
    "the left side's width does not count": ("(max (d.hi + 1) (d.x.size ρ))", "(d.x.size ρ)"),
    "operands are widened with zeros": ("if S then v.2.signExtend w else v.2.setWidth w", "v.2.setWidth w"),
    ">>> always with the sign": ("if S then (a.ev ρ S W).sshiftRight n else a.ev ρ S W >>> n", "(a.ev ρ S W).sshiftRight n"),
    ">>> never with the sign": ("if S then (a.ev ρ S W).sshiftRight n else a.ev ρ S W >>> n", "a.ev ρ S W >>> n"),
    "$signed lets the context through": ("  | .signed a, S, W => Val.widen ⟨_, a.ev ρ a.sgn (a.size ρ)⟩ S W\n", "  | .signed a, S, W => a.ev ρ S W\n"),
    "~ before the widening": ("  | .not a, S, W => ~~~ a.ev ρ S W\n", "  | .not a, S, W => Val.widen ⟨a.size ρ, ~~~ a.ev ρ a.sgn (a.size ρ)⟩ S W\n"),
    "a slice one bit off": ("v.2.extractLsb' lo (hi + 1 - lo)", "v.2.extractLsb' (lo + 1) (hi + 1 - lo)"),
    "a shift counts in the width": ("  | .shl a _ => a.size ρ\n", "  | .shl a b => max (a.size ρ) (b.size ρ)\n"),
    "a concatenation is signed": ("  | .ashr a _ => a.sgn\n  | _ => false", "  | .ashr a _ => a.sgn\n  | .cat a b => a.sgn && b.sgn\n  | _ => false"),
    "a replication is signed": ("  | .ashr a _ => a.sgn\n  | _ => false", "  | .ashr a _ => a.sgn\n  | .rep _ a => a.sgn\n  | _ => false"),
    "a comparison's bit is signed": ("  | .ashr a _ => a.sgn\n  | _ => false", "  | .ashr a _ => a.sgn\n  | .eq a b => a.sgn && b.sgn\n  | _ => false"),
    "no parentheses": ('if inner then "(" ++ s ++ ")" else s', "s"),
    "a condition is its last bit": ("(c.ev ρ c.sgn (c.size ρ)).toNat = 0", "(c.ev ρ c.sgn (c.size ρ)).toNat % 2 = 0"),
    "the parts of { } in the other order": ("⟨u.1 + v.1, u.2 ++ v.2⟩", "⟨v.1 + u.1, v.2 ++ u.2⟩"),
}
def run(job):
    name, edit, seed, n, m = job
    text = DEFS
    if edit: assert text.count(edit[0]) == 1, (name, text.count(edit[0])); text = text.replace(*edit)
    with tempfile.TemporaryDirectory(dir=SCRATCH) as d:
        d = pathlib.Path(d); (d / "T.lean").write_text(text + "\n" + T, encoding="utf-8"); (d / "lean-toolchain").write_text(TOOLCHAIN.read_text())
        sh = lambda *c: subprocess.run(c, cwd=d, capture_output=True, text=True)
        r = sh("lean", "--run", "T.lean", str(d), str(n), str(m), str(seed))
        if r.returncode: return name, seed, "LEAN " + (r.stdout + r.stderr)[:400], None, None
        y = sh("yosys", "-q", "-p", "read_verilog dut.v; proc; opt; techmap; opt; write_verilog -noattr y.v")
        if y.returncode: return name, seed, "YOSYS " + y.stderr[:300], None, None
        out = []
        for f in ("dut.v", "y.v"):
            c = sh("iverilog", "-g2005", "-o", f + "vp", f, "tb.v")
            o = sh("vvp", f + "vp").stdout if c.returncode == 0 else "IVERILOG " + c.stderr[:300]
            g = re.search(r"DONE (\d+) (\d+)", o); out.append((int(g[1]), int(g[2])) if g else o[:90])
        return name, seed, None, *out
if __name__ == "__main__":
    SCRATCH, arg = sys.argv[1], sys.argv[2:]; pathlib.Path(SCRATCH).mkdir(parents=True, exist_ok=True)
    if arg == ["--mutants"]:
        jobs = [("control", None, 7, 150, 24)] + [(k, v, 7, 150, 24) for k, v in MUT.items()]
    else:
        jobs = [("the rules", None, s, 300, 40) for s in range(1, int((arg or ["3"])[0]) + 1)]
    good = 0
    with ThreadPoolExecutor(3) as p:
        for name, seed, err, a, b in p.map(run, jobs):
            same = err is None and a[1:] == (0,) and b[1:] == (0,)
            # red: a wrong value, or a reader that refuses the text (its words are then in the place of the counts)
            red = err is None and all("IVERILOG" in str(x[0:8]) or (isinstance(x, tuple) and x[1] > 0) for x in (a, b))
            ok = same if name in ("control", "the rules") else red
            good += ok; print("ok  " if ok else "BAD ", name, "seed", seed, err or f"Icarus on the text {a}, on yosys's reading {b}")
    print(f"{good} of {len(jobs)} as wanted"); sys.exit(good != len(jobs))
