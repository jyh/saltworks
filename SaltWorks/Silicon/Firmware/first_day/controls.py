"""controls.py CHIPDIR WORKDIR: does first_day.py see a fault? CHIPDIR holds the Verilog files that run.sh wrote.

Each control breaks ONE thing, in a copy, by replacements that must each match exactly once. What must turn to
NEWS was written here before the control was first run: `must` are the lines that have to say NEWS ("A|B": one of
the two), `may` those that can follow from it. Any other line that says NEWS counts as wrong, and so does a run
that does not print every line. Host controls break first_day.py, chip controls the Verilog. Exit 0: none wrong.
"""

import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
CHIP, WORK = map(os.path.abspath, sys.argv[1:3])
HOST, TOP, CORE, BUS = "first_day.py", "tt_um_saltworks_ndf_c32.v", "core32.v", "busadapt8.v"
FILES = [TOP, CORE, BUS, "plane32bus.v", "banyan_fabric.v", "bitserial_switch.v", "mac_cell_signed_shell.v"]
FILES += ["ser_organ.v", "sky130_models.v"]
CPU = {"CPU", "80", "84", "88", "8c", "90"}
HEADS = {"SRA", "LW", "LW2"}
PROBES = HEADS | {"sra.%d" % n for n in range(11)} | {"%s.%d" % (t, n) for t in ("lw", "lw2") for n in range(6)}
ALL = {"COUNT", "PINS", "FLAG", "ZERO", "XOR"} | CPU | PROBES

# SRA has one fault, SRAI two (docs/ERRATUM-core32-2026-10-05.md): the shift itself, and the decoder, which drops
# the bit that tells SRAI from SRLI. So mending the shift alone must move the lines of SRA and none of SRAI.
SHIFT = ("$signed(rf1) >>> b_op[4:0]", "$unsigned($signed(rf1) >>> b_op[4:0])")
DECODE = ("is_immop ? {1'b0,funct3}", "is_immop ? {f7 & (funct3==3'b101),funct3}")
BYPASS = "(kind == T_LOAD && phase == 2'd3) ? {pin_in, in_acc[23:0]} : rdata_r;"
WIRE = "  wire retire_o;\n"

# (name, file, [(old, new)], must, may)
C = [
    ("nothing broken", None, [], set(), set()),
    # --- the host
    ("one wrong byte in a NOP, once", HOST,
     [("p.put((w >> 8 * k) & 0xFF,", "p.put((w >> 8 * k) & 0xFF ^ (0x7C if self.n == 41 else 0),")],
     {"COUNT"}, CPU | PROBES),
    ("weights and biases low bit first", HOST,
     [("packet(c, biases[c], True)", "packet(c, biases[c], False)"),
      ("packet(c, first[c], True)", "packet(c, first[c], False)"),
      ("second[0], True)", "second[0], False)"),
      ("second[1], True)", "second[1], False)"),
      ("second[2], True)", "second[2], False)")],
     {"XOR"}, set()),
    ("two known errors taken for right", HOST,
     [("(0x84, 0x08000000, 0xF8000000,", "(0x84, 0xF8000000, 0xF8000000,"),
      ("(0x88, 0, 0x12345678,", "(0x88, 0x12345678, 0x12345678,")],
     {"84", "88"}, set()),
    ("the host forgets what was stored", HOST,
     [("self.mem[self.beat & 0xFC] = self.word", "pass")],
     {"lw2.2"}, set()),
    # --- a chip without one of the known errors
    ("the shift is mended, not the decoder", CORE, [SHIFT], {"sra.1", "sra.6"}, set()),
    ("SRA and SRAI are right", CORE, [SHIFT, DECODE], {"84", "sra.0", "sra.1", "sra.5", "sra.6", "sra.8"}, set()),
    ("LW is right", BUS,
     [("assign c_dmem_rdata = rdata_r;", "assign c_dmem_rdata = " + BYPASS)],
     {"88", "lw.0", "lw.1", "lw.2", "lw.4", "lw2.1", "lw2.5"}, set()),
    # --- a chip with one more
    ("LW to x0 asks for no word", CORE,
     [("= is_load_w | is_store_w;", "= (is_load_w && rd != 5'd0) | is_store_w;")],
     {"lw2.3", "lw2.4"}, set()),
    ("SUB does ADD", CORE, [("rf1 - b_op", "rf1 + b_op")], {"sra.9"}, set()),
    ("XOR does OR", CORE, [("rf1 ^ b_op", "rf1 | b_op")], {"90"}, set()),
    ("the count goes up by 8", CORE, [("pc_q + 32'd4", "pc_q + 32'd8")], {"COUNT"}, CPU | PROBES | {"PINS"}),
    ("uo_out[5] stuck at 0", TOP,
     [(".addr_byte(uo_out)", ".addr_byte({uo_out[7:6], nc5, uo_out[4:0]})"),
      (WIRE, WIRE + "  wire nc5; assign uo_out[5] = 1'b0;\n")],
     {"PINS", "COUNT"}, CPU | PROBES),
    ("a pin that hangs on its input", TOP,
     [(".addr_byte(uo_out)", ".addr_byte({uo_out[7:1], raw0})"),
      (WIRE, WIRE + "  wire raw0; assign uo_out[0] = raw0 ^ (ui_in[7] & ~phase_o[0] & phase_o[1]);\n")],
     {"FLAG|CPU"}, CPU | PROBES | {"COUNT", "FLAG"}),
    ("the edge input is turned over", TOP,
     [("assign fab_in[4] = edge_in_dat;", "assign fab_in[4] = ~edge_in_dat;")],
     {"XOR"}, {"ZERO"}),
    ("the result is turned over", TOP,
     [("assign edge_out_dat = fab_out[5];", "assign edge_out_dat = ~fab_out[5];")],
     {"ZERO", "XOR"}, set()),
    ("the flag goes high one clock late", TOP,
     [("assign edge_out_vld = valid;", "reg vq; always @(posedge clk) vq <= valid; assign edge_out_vld = vq;")],
     {"FLAG"}, {"ZERO", "XOR", "CPU"} | HEADS),
]


def run(name, file, subs):
    """the exit code and the report of the host in a folder of its own, with one thing broken"""
    d = os.path.join(WORK, re.sub(r"\W+", "-", name))
    os.makedirs(d, exist_ok=True)
    for f in FILES + [HOST, "pins.v"]:
        with open(os.path.join(HERE if f in (HOST, "pins.v") else CHIP, f), encoding="utf-8") as source:
            text = source.read()
        for old, new in subs if f == file else []:
            assert text.count(old) == 1, "%s: %r stands %d times in %s" % (name, old, text.count(old), f)
            text = text.replace(old, new)
        with open(os.path.join(d, f), "w", encoding="utf-8") as copy:
            copy.write(text)
    build = ["iverilog", "-g2012", "-o", "pins.vvp", "-s", "pins", "pins.v"] + FILES
    p = subprocess.run(build, cwd=d, capture_output=True, text=True)
    if p.returncode:
        return p.returncode, "NOT BUILT " + p.stderr[:300]
    host = [sys.executable, "-B", HOST, "pins.vvp"]
    p = subprocess.run(host, cwd=d, capture_output=True, text=True, timeout=120)
    return p.returncode, p.stdout + p.stderr


def main():
    wrong = 0
    for name, file, subs, must, may in C:
        rc, out = run(name, file, subs)
        lines = [l.split() for l in out.splitlines()]
        seen = {l[0] for l in lines if l and l[0] in ALL}
        news = {l[0] for l in lines if len(l) > 1 and l[0] in ALL and l[1] == "NEWS"}
        # A simulated chip can show x where a made one shows 0 or 1; the host stops there.
        cut = out.strip().splitlines()[-1].startswith("the pins show")
        allowed = may | {x for m in must for x in m.split("|")}
        ok = all(news & set(m.split("|")) for m in must) and news <= allowed
        ok = ok and rc == (1 if must else 0) and (seen == ALL or cut and bool(must))
        wrong += not ok
        tail = " | then the pins show x, and the run ends there" if cut else ""
        print("%-6s %-37s NEWS: %s%s" % ("ok" if ok else "WRONG", name, " ".join(sorted(news)) or "none", tail))
        if not ok:
            print("    rc %d, must %s, may %s\n%s" % (rc, sorted(must), sorted(may), out[-600:]))
    print("controls wrong: %d of %d" % (wrong, len(C)))
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())
