#!/usr/bin/env python3
"""The SAT link from HostPort.lean to rv32i_port.v.

WHAT IS PROVED: from equal registers and equal inputs, the next value of each of the eleven registers and the seven outputs of the Verilog
EQUAL those of port_lean.v, the module that PortPrint.lean prints (emit.lean writes it). That holds for EVERY state and input, with rst_n 1. The kernel has checked
that the printed module means HostPort.lean's design (`printed_design`), by Verilog's rules as PortPrint.lean says them; rules.py tests those. Two machines with equal transitions and outputs, started from one state, agree in
every clock. yosys cuts the registers open (`expose -evert-dff`) and builds the miter, ABC's `iprove` decides it. Every register, output and
input is placed or the script refuses, and the free bits of the miter are its inputs and nothing else.
Every register switches at the rising edge of `clk`, and only there: what each flop takes for its clock must equal `clk` in the same miter, with
`clk` a free bit of it. (yosys shows a flop of the falling edge with `~clk`, one behind a gate with the gate's output.)
A second question, with rst_n 0: the design goes to LOOK, clock 0, with no request, and `mem_valid` is low in that clock.
The proof in PortPrint.lean speaks of wires by number, so the text must not give one name to two: yosys takes a name that is declared twice for one
wire and says nothing. The script refuses such a text first.
Each net must have one driver: of two, yosys keeps one and says nothing, and ABC would speak of a design that nobody wrote. So one_driver.ys
goes over the Verilog, and over the miter with the printed Lean in it, before anything is cleaned up. An output that nobody drives (z) or that
has no value (x) is a free bit in the miter; left as it is, yosys calls it equal to anything.
CONTROLS: 20 faults put into the Verilog, 3 into its clock, 2 into the printed Lean, 2 for the reset: each must be found NOT equal. One name given to two wires must be
seen. And in the Verilog and in the printed Lean, an output driven a second time, by its own inverse, and a net tied to 0 and to 1 must be refused, and an output that is z or x.
usage: link.py PORT_LEAN.v SCRATCH      a few seconds; the questions run side by side"""
import os, re, subprocess, sys
from multiprocessing import Pool
here = os.path.dirname(os.path.abspath(__file__)); lean, S = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
REGS = dict(mode=4, t=2, job=2, req=1, we=4, fetch=1, a0=8, a1=8, a2=8, x=32, d=32); IN = dict(uo=8, uio=2, mem_ready=1, mem_rdata=32)
OUT = dict(ui=8, mem_valid=1, mem_instr=1, mem_addr=32, mem_wdata=32, mem_wstrb=4, at_look=1)
ALIAS = {"sx": ("x", "", 32), "mem_wdata": ("d", "", 32), "mem_wstrb": ("we", "", 4), "mem_valid": ("req", "", 1)}      # other names of a register in the cut-open module
FAULT = {"lb as lbu": ("{24{sign & byt[7]}}", "{24{1'b0}}"), "lh as lhu": ("{16{sign & half[15]}}", "{16{1'b0}}"), "the lane of a byte from bit 1 alone": ("x[0] ? half[15:8]", "1'b0 ? half[15:8]"),
    "a store writes the whole word": ("4'b0001 << x[1:0]", "4'b1111"), "a store's address from the load's field": ("store ? d[11:7] : d[24:20]", "d[24:20]"), "no jal x0,-4 after a store": ("mode <= BACK; job <= DONE;", "mode <= LOOK; job <= DONE;"),
    "sra shifts in zeros": ("wire signed [31:0] sx", "wire [31:0] sx"), "rs1 and rs2 changed about": ("PK1:     word = {7'h00, d[19:15]", "PK1:     word = {7'h00, d[24:20]"), "the result to the wrong register": ("{20'h00002, d[11:7], 7'h03}", "{20'h00002, d[19:15], 7'h03}"),
    "jal x0,-12 is -8": ("32'hFF5FF06F", "32'hFF9FF06F"), "every load is this host's": ("(d[6:0] == 7'h03 && d[13:12] != 2'd3 && d[14:12] != 3'd6)", "(d[6:0] == 7'h03)"), "srl is taken for sra": (" && d[31:25] == 7'h20)", ")"), "the halves of sh": ("{2{a1, a0}}", "{2{a0, a1}}"),
    "a store takes a load's code": ("fetch <= uio == 2'd1", "fetch <= uio != 2'd0"), "a store does not wait for its answer": ("LOOK:  if (req) mode <= BACK;", "LOOK:  if (1'b0) mode <= BACK;"), "a load or a fetch does not wait": ("BACK:  if (req) mode <= AGAIN;", "BACK:  if (1'b0) mode <= AGAIN;"),
    "a load is given in the clock of its request": ("mode <= req ? AGAIN : PUT;", "mode <= PUT;"), "the request stays up after the answer": ("if (go) begin\n      req <= 1'b0;", "if (go) begin\n      req <= job == RESULT && t == 2'd0;"),
    "a load asks twice": ("if (shift) x <= sra;", "if (shift) x <= sra; else if (!req) begin req <= 1'b1; end"), "a load is called a fetch": ("job == WORD;", "job != DONE;")}
CLOCKFAULT = {"the registers at the falling edge": ("always @(posedge clk)", "always @(negedge clk)"),
    "two of them at the falling edge": ("  always @(posedge clk) begin\n    t <= t + 2'd1;\n    if (t == 2'd0) begin fetch <= uio == 2'd1; a0 <= uo; end\n",
        "  always @(negedge clk) if (t == 2'd0) begin fetch <= uio == 2'd1; a0 <= uo; end\n  always @(posedge clk) begin\n    t <= t + 2'd1;\n"),
    "a clock with a gate in it": ("  always @(posedge clk) begin", "  wire gated = clk && !mem_ready;\n  always @(posedge gated) begin")}
LEANFAULT = {"Lean: sra shifts in zeros": ("$signed(", "("), "Lean: jal x0,-4 is -8": ("32'hffdff06f", "32'hff9ff06f")}
RESETFAULT = {"the port asks in reset": ("assign mem_valid = rst_n && req;", "assign mem_valid = req;"), "a request outlives the reset": ("t <= 2'd0; req <= 1'b0; end", "t <= 2'd0; end")}
TWICE = {"a second driver of mem_instr": "assign mem_instr = ~mem_instr;", "a net tied to 0, then to 1": "wire tied; assign tied = 1'b0; assign tied = 1'b1;"}
NOBODY = {"mem_instr is z": "1'bz", "mem_instr is x": "1'bx"}
ONE = os.path.join(os.path.dirname(here), "one_driver.ys")
BITS = sum(REGS.values()) + sum(IN.values()); COUNTS = "NO VERDICT (free bits %d, wanted %d; inputs with clk %s, wanted %d)"
FREED = COUNTS % (BITS, BITS, BITS + 2, BITS + 1)
class TwoDrivers(Exception): pass
def sh(*a):
    p = subprocess.run(a, capture_output=True, text=True, timeout=60); two = re.search(r"multiple conflicting drivers for (\w+)\.", p.stdout + p.stderr)
    if p.returncode and two and re.search(r"ERROR: Found \d+ problems in 'check -assert'", p.stdout + p.stderr): raise TwoDrivers(two.group(1))
    if p.returncode: raise RuntimeError("FAILED: %s\n%s" % (" ".join(a)[:300], (p.stdout + p.stderr)[-1500:]))
    return p.stdout
def twice(text):
    """-> the names that a printed module declares or assigns more than once"""
    lists = re.findall(r"\bwire \[\d+:0\] (\w+)", text), re.findall(r"^  assign (\w+) =", text, re.M)
    return sorted({n for l in lists for n in l if l.count(n) > 1})
def ask(job):
    try: return compare(job)
    except TwoDrivers as e: return job[1], "TWO DRIVERS in %s" % e, "refused by yosys's check"
def compare(job):
    """-> (name, verdict, what was compared). `kind` is run or reset"""
    k, name, gold, gate, kind = job; D = os.path.join(S, "q%d" % k); os.makedirs(D, exist_ok=True); open(D + "/gold.v", "w").write(gold); open(D + "/gate.v", "w").write(gate)
    sh("yosys", "-q", "-p", "read_verilog -sv %s/gold.v; hierarchy -check -top rv32i_port; proc -noopt; flatten; script %s; opt_clean -purge; dffunmap; expose -evert-dff; opt_clean -purge; rename -top gold_exp; write_verilog -noattr %s/exp.v" % (D, ONE, D))
    exp = re.sub(r"(?s)\bfunction\b.*?\bendfunction\b", "", open(D + "/exp.v").read()); head = set(re.search(r"module gold_exp\((.*?)\);", exp, re.S).group(1).replace(",", " ").split())      # a `function` in the text has inputs of its own
    ports = [q for q in re.findall(r"^\s*(input|output)\s*(?:\[(\d+):0\])?\s*(\\\S+|\w+)\s*;", exp, re.M) if q[2] in head]
    if len(ports) != len(head) or len({q[2] for q in ports}) != len(head): raise RuntimeError("REFUSED: %d ports read of %d" % (len(ports), len(head)))
    conn, eq, seen, wires, inner, clocks, flops = [], [], set(), [], [], {}, set()
    for way, hi, nm in ports:
        b = nm.lstrip("\\"); f, _, kindp = b.rpartition(".")
        if kindp == "c" and f: clocks[f] = v = "c_" + b.replace(".", "_"); wires.append("wire [%s:0] %s;" % (hi or 0, v)); conn.append(".\\%s (%s)" % (b, v)); continue      # what a flop takes for its clock
        if f:
            if kindp == "d": flops.add(f)
            f, bit, size = ALIAS.get(f, (f, "", REGS.get(f)))
            if f not in REGS or int(hi or 0) + 1 != size: raise RuntimeError("REFUSED: cannot place the port %s" % b)
            if kindp == "q": conn.append(".\\%s (s_%s%s)" % (b, f, bit)); seen.add(f) if not bit else None
            elif kindp == "d": v = "g_" + b.replace(".", "_"); wires.append("wire [%s:0] %s;" % (hi or 0, v)); conn.append(".\\%s (%s)" % (b, v)); eq.append((v, "n_" + f + bit))
            else: raise RuntimeError("REFUSED: port %s" % b)
        elif b in OUT: v = "g_" + b; wires.append("wire [%s:0] %s;" % (hi or 0, v)); conn.append(".%s(%s)" % (b, v)); eq.append((v, "m_" + b))
        elif b in IN: conn.append(".%s(%s)" % (b, b))
        elif b == "rst_n": conn.append(".rst_n(1'b%d)" % (kind == "run"))
        elif b == "clk": conn.append(".clk(clk)")
        elif way == "output": inner.append(b)                                                                  # a wire inside, shown by `expose`; not compared
        else: raise RuntimeError("REFUSED: unknown input %s" % b)
    if seen != set(REGS) or {"n_" + r for r in REGS} | {"m_" + o for o in OUT} != {b.split("[")[0] for _, b in eq}: raise RuntimeError("REFUSED: a register or an output is not compared: %s" % sorted(eq))
    if set(clocks) != flops: raise RuntimeError("REFUSED: a flop without its clock: %s" % sorted(set(clocks) ^ flops))
    at = {b: v for v, b in eq}
    if kind == "reset": bad = "!(%s == 4'd0 && %s == 2'd0 && %s == 1'd0 && %s == 1'd0)" % tuple(at[k] for k in ("n_mode", "n_t", "n_req", "m_mem_valid"))
    else: bad = "!(%s)" % " && ".join("(%s == %s)" % e for e in eq)
    bad += "".join(" || %s != clk" % v for v in clocks.values())
    t = ["module miter(" + ", ".join(["input wire [%d:0] s_%s" % (n - 1, r) for r, n in REGS.items()] + ["input wire [%d:0] %s" % (n - 1, i) for i, n in IN.items()] + ["input wire clk"]) + ", output wire bad);"] + wires
    t += ["wire [%d:0] n_%s;" % (n - 1, r) for r, n in REGS.items()] + ["wire [%d:0] m_%s;" % (n - 1, o) for o, n in OUT.items()] + ["gold_exp g(%s);" % ", ".join(conn)]
    t += ["port_lean m(%s);" % ", ".join([".s_%s(s_%s), .n_%s(n_%s)" % (r, r, r, r) for r in REGS] + [".%s(%s)" % (i, i) for i in IN] + [".%s(m_%s)" % (o, o) for o in OUT]), "assign bad = %s;" % bad, "endmodule"]
    open(D + "/miter.v", "w").write("\n".join(t) + "\n")
    log = sh("yosys", "-p", "read_verilog %s/exp.v %s/gate.v %s/miter.v; hierarchy -check -top miter; proc -noopt; flatten; script %s; opt_clean; setundef -undef; setundef -anyseq; techmap; opt -fast; aigmap; opt_clean; write_aiger %s/q.aig" % (D, D, D, ONE, D))
    free = [b for b in re.findall(r"Treating undriven bit miter\.\\?(\S+)", log) if b != "clk"]      # `clk == clk` is folded, so clk may be there or not
    names = {"s_" + r for r in REGS} | set(IN); abc = sh("yosys-abc", "-c", "read %s/q.aig; print_stats; strash; iprove" % D); io = re.search(r"i/o =\s*(\d+)/\s*(\d+)", abc)
    v = "EQUAL" if re.search(r"^UNSATISFIABLE", abc, re.M) else "NOT EQUAL" if re.search(r"^SATISFIABLE", abc, re.M) else "NO VERDICT"
    if (kind == "run" and len(free) != BITS) or not {f.split("[")[0] for f in free} <= names or not io or io.group(2) != "1" or int(io.group(1)) != BITS + 1: v = COUNTS % (len(free), BITS, io and io.group(1), BITS + 1)
    return name, v, "%d comparisons, %d clocks, %d bits in" % (len(eq), len(clocks), BITS + 1)
if __name__ == "__main__":
    os.makedirs(S, exist_ok=True); g = open(here + "/rv32i_port.v").read(); l = open(lean).read()
    if twice(l): sys.exit("REFUSED: names given twice: %s" % twice(l))
    assert l.count(" n6 =") == 1 and twice(l.replace(" n6 =", " n5 =")) == ["n5"], "the check of the names is blind"
    jobs = [("rv32i_port.v and HostPort.lean", g, l, "run"), ("in reset: to LOOK, clock 0, no request, mem_valid low", g, l, "reset")]; want = ["EQUAL", "EQUAL"]
    for f, kind in (FAULT, "run"), (CLOCKFAULT, "run"), (RESETFAULT, "reset"):
        for n, (a, b) in f.items(): assert g.count(a) == 1, a; jobs.append((n, g.replace(a, b), l, kind)); want.append("NOT EQUAL")
    for n, (a, b) in LEANFAULT.items(): assert l.count(a) >= 1, a; jobs.append((n, g, l.replace(a, b), "run")); want.append("NOT EQUAL")
    for side, (where, at) in enumerate((("the Verilog", "rv32i_port"), ("Lean", "miter"))):
        for n, more in TWICE.items():
            t = [g, l]; assert t[side].count("\nendmodule") == 1; t[side] = t[side].replace("\nendmodule", "\n  " + more + "\nendmodule"); jobs.append((where + ": " + n, *t, "run")); want.append("TWO DRIVERS in " + at)
        for n, value in NOBODY.items():
            t = [g, l]; t[side], k = re.subn(r"(?m)^( *assign mem_instr\s*= )[^;]*;", lambda m: m[1] + value + ";", t[side]); assert k == 1; jobs.append((where + ": " + n, *t, "run")); want.append(FREED)
    with Pool(4) as pool: res = pool.map_async(ask, [(k, *j) for k, j in enumerate(jobs)], 1).get(100)
    bad = 0
    for (n, v, c), w, j in zip(res, want, jobs): ok = v == w; bad += not ok; print("%s %s %s: %s; %s" % ("ok  " if ok else "FAIL", "control," if w != "EQUAL" else "       ", n, "PROVED" if v == "EQUAL" and j[3] == "reset" else v, c))
    print("%d questions, %d not as they should be; %s" % (len(jobs), bad, sh("yosys", "-V").split(" (")[0])); sys.exit(bad > 0)
