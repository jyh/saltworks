#!/bin/sh
# run_w5.sh — desk AAU W5: the fabricated RTL (the whole tile, 01e19f7) equals the SIGNED-OFF NETLIST
# (gds run 34058427540, tt_submission, sha256 38a4686f…). Both sides' flops are cut open; every
# netlist flop bit is placed on the gold flop bit of its name (w5_wrap.py, which refuses one it cannot
# place); ABC decides the miter over all state, inputs and the gold's `x` bits. Cell functions come
# from the PDK's own liberty (sky130A 8afc8346, the run's pdk.json version). Power pins carry no logic
# and are stripped before reading. CONTROL: one netlist cell is mutated, and the miter must go SAT.
# ONE DRIVER FOR EACH NET: of two drivers yosys keeps one and says nothing, and ABC would speak of a design that nobody wrote. So
# one_driver.ys goes over the RTL and the netlist before anything is cleaned up. CONTROLS, in the RTL and in the netlist: an output driven a
# second time, by its own inverse; and uio_oe[2], a pin's direction, tied to 0 and then to 1. Without the script all four pass.
# THE CLOCK: the miter ties clk to 0 on both sides, so it says nothing of what clocks a flip-flop. clock_wrap.py asks that of each side by
# itself: every flip-flop takes the rising edge of clk, and no next state and no pin hangs on clk. Six CONTROLS, three on each side, that the
# miter passes: a flip-flop on another net, on clk held high, held low or inverted, and a next state and a pin that read clk.
# env: OUT (scratch, required) · TTDIR (tape-out clone) · GLNL (netlist path; fetched if absent)
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
TTDIR=${TTDIR:-$HOME/projects/claude/seats/silicon/tt-neural-dataflow-fabric}
OUT=${OUT:?set OUT to a scratch directory}; mkdir -p "$OUT/rtl"
REF=01e19f7
GL_SHA256=38a4686f264fe8143f2a1e6939bd2058c14c28abd5d77a05f9f85fd3aede209c
GL_URL=https://raw.githubusercontent.com/TinyTapeout/tinytapeout-sky-26c/17b56199e6b77b35e2da9fd6bbbd2fe21506d846/projects/tt_um_saltworks_ndf_c32/tt_um_saltworks_ndf_c32.v
PDKV=8afc8346a57fe1ab7934ba5a6056ea8b43078e71
SRCS="tt_um_saltworks_ndf_c32.v banyan_fabric.v bitserial_switch.v busadapt8.v core32.v mac_cell_signed_shell.v plane32bus.v ser_organ.v"
for f in $SRCS; do git -C "$TTDIR" show "$REF:src/$f" > "$OUT/rtl/$f"; done
GLNL=${GLNL:-$OUT/gl/tt_submission/tt_um_saltworks_ndf_c32.v}
# the run's own artifact expired on 2026-12-05; the shuttle's repository serves the same bytes (the sha256 below decides)
[ -f "$GLNL" ] || { mkdir -p "$(dirname "$GLNL")"; curl -fsSL -o "$GLNL" "$GL_URL"; }
[ "$(shasum -a 256 "$GLNL" | cut -d' ' -f1)" = "$GL_SHA256" ] || { echo "⛔ netlist sha256 mismatch"; exit 2; }
LIB=$(find "$HOME/.volare" -path "*$PDKV/sky130A/libs.ref/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__tt_025C_1v80.lib" 2>/dev/null | head -1)
[ -n "$LIB" ] || { echo "⛔ sky130A $PDKV liberty not found"; exit 2; }
echo "gold: RTL $REF ($(echo $SRCS | wc -w | tr -d ' ') files) · gate: netlist sha256 ${GL_SHA256%${GL_SHA256#????????????????}}… · lib $(shasum -a 256 "$LIB" | cut -c1-16)…"
# power pins: remove the two top-level ports and every .VPWR/.VGND/.VPB/.VNB connection
python3 - "$GLNL" "$OUT/gate.v" <<'PY'
import re, sys
t = open(sys.argv[1]).read()
n0 = len(re.findall(r'\.(VPWR|VGND|VPB|VNB)\s*\(', t))
t = re.sub(r'\.(VPWR|VGND|VPB|VNB)\s*\([^)]*\)\s*,?', '', t)
t = re.sub(r',\s*\)\s*;', ');', t)
t = re.sub(r'\(\s*,', '(', t)
t = re.sub(r'\b(VPWR|VGND),\s*', '', t, count=2)
t = re.sub(r'^\s*inout\s+(VPWR|VGND)\s*;\s*$', '', t, flags=re.M)
open(sys.argv[2], 'w').write(t)
print(f"stripped {n0} power-pin connections", file=sys.stderr)
PY
R=$OUT/rtl
read_rtl() { echo "read_liberty -ignore_miss_func $LIB; read_verilog -overwrite $HERE/dfxtp_model.v; read_verilog $(for f in $SRCS; do printf '%s ' "$1/$f"; done); hierarchy -top tt_um_saltworks_ndf_c32"; }
RD="$(read_rtl "$R"); proc; flatten"
refused() { grep -q "ERROR: Found [0-9]* problems in 'check -assert'" "$1"; } # by `check`, and not by an error of another kind
drivers() { yosys -q -p "$(read_rtl "$1"); proc -noopt; flatten; script $HERE/../one_driver.ys" > "$2" 2>&1; } # $1 = the directory of the RTL, $2 = the log
NOFF="select -assert-none t:\$*dff* t:\$*DFF* t:\$*dlatch* t:\$*DLATCH* t:\$*sr* t:\$*SR_* t:\$ff t:\$_FF_"
drivers "$R" "$OUT/drivers.log" || { echo "⛔ the RTL has a net with two drivers or with none, or a loop, or was not read"; tail -3 "$OUT/drivers.log"; exit 4; }
# cell-pin wires of the structurally written blocks are aliases of real nets; hide them BY NAME
# (the last name component is an uppercase pin: A, B, X, Y, Q, D, CLK …) so a flop surfaces once
yosys -p "$RD; select -list w:*" > "$OUT/gold_wires.txt" 2>&1 || { echo "⛔ gold read failed"; exit 2; }
python3 - "$OUT/gold_wires.txt" "$OUT/hide.ys" <<'PY'
import re, sys
names = [l.strip().split('/', 1)[1] for l in open(sys.argv[1]) if l.startswith('tt_um_saltworks_ndf_c32/')]
hide = [n for n in names if re.search(r'\.[A-Z][A-Z0-9_]*$', n) and not re.search(r'[\[\]*?]', n)]
open(sys.argv[2], 'w').write(''.join(f'rename -hide w:{n}\n' for n in hide))
print(f"gold: {len(names)} wires, {len(hide)} cell-pin names hidden", file=sys.stderr)
PY
cut_rtl() {  # $1 the directory of the RTL, $2 output, $3 the design before the cut
  yosys -q -p "$(read_rtl "$1"); proc; flatten; script $OUT/hide.ys; memory; opt_clean; async2sync; dffunmap; write_json $3; expose -evert-dff; opt_clean; $NOFF; rename tt_um_saltworks_ndf_c32 gold_exp; write_verilog -noattr $2"
}
cut_rtl "$R" "$OUT/gold_exp.v" "$OUT/gold_pre.json" || { echo "⛔ gold cut-open failed"; exit 2; }
python3 "$HERE/cut_netlist.py" "$OUT/gate.v" "$OUT/gate_cut.v" "$OUT/ff_map.tsv" || exit 2
cut_gate() {  # $1 cut netlist, $2 output
  # kent's hardening (#68 read): refuse by FUNCTION, not by name. After the cut no sequential cell of
  # ANY kind may remain; an uncut one (an edfxtp, a latch) would become a constant under the tied clock.
  yosys -q -p "read_liberty -ignore_miss_func $LIB; read_verilog $1; hierarchy -top tt_um_saltworks_ndf_c32; flatten; script $HERE/../one_driver.ys; opt_clean; $NOFF; rename tt_um_saltworks_ndf_c32 gate_exp; write_verilog -noattr $2"
}
cut_gate "$OUT/gate_cut.v" "$OUT/gate_exp.v" || { echo "⛔ gate read failed"; exit 2; }
python3 "$HERE/w5_wrap.py" "$OUT/gold_exp.v" "$OUT/ff_map.tsv" "$OUT/gold_pre.json" > "$OUT/w5bad.v" 2> "$OUT/wrap.log" || { cat "$OUT/wrap.log"; exit 2; }
echo "wrap: $(cat "$OUT/wrap.log")"
# An `x` is a free bit in the question, and a `z`, a net that nobody drives, too: left as it is, yosys calls it equal to anything
FREE="setundef -undef; setundef -anyseq"
sat() {  # $1 tag, $2 the module that asks, then the files: can its output `bad` be 1?
  tag=$1; top=$2; shift 2
  yosys -q -p "$(printf 'read_verilog %s; ' "$@")hierarchy -top $top; proc; flatten; opt_clean; $FREE; techmap; opt -fast; aigmap; opt_clean; write_aiger -zinit $OUT/$tag.aig" > "$OUT/$tag.ys.log" 2>&1 || { echo "⛔ $tag: AIG build failed"; tail -3 "$OUT/$tag.ys.log"; exit 2; } >&2
  yosys-abc -c "read $OUT/$tag.aig; strash; print_stats; iprove" > "$OUT/$tag.abc" 2>&1
  grep -E 'SATISFIABLE|UNSATISFIABLE|i/o' "$OUT/$tag.abc" | sed 's/\x1b\[[0-9;]*m//g; s/^.*: i\/o/i\/o/'
}
prove() { sat "$2" w5bad "$OUT/gold_exp.v" "$1" "$OUT/w5bad.v"; }  # $1 gate_exp, $2 tag
clock() {  # $1 a side cut open, $2 its module, $3 tag
  python3 "$HERE/clock_wrap.py" "$1" "$2" > "$OUT/$3.v" 2> "$OUT/$3.count" || { echo "⛔ $3: $(cat "$OUT/$3.count")"; exit 2; } >&2
  sat "$3" clkbad "$1" "$OUT/$3.v"
}
v=$(prove "$OUT/gate_exp.v" w5); echo "$v" | sed 's/^/w5: /'
echo "$v" | grep -q '^UNSATISFIABLE' || { echo "⛔ RTL ≠ NETLIST (or not proved)"; exit 3; }
# THE FREED-BIT ACCOUNTING: every freed bit is a netlist flop's state, a used primary input bit, or one
# of the gold's two regs[0] read leaves (32 bits each; regs is [1:31], so that read is `x`, muxed away)
fr=$(grep -F 'Treating undriven bit' "$OUT/w5.ys.log" | grep -v -c -E 'w5bad\.\\?(s_ffq_[0-9]+|ui_in|uio_in|rst_n|ena) ' || true)
st=$(grep -F 'Treating undriven bit' "$OUT/w5.ys.log" | grep -c -E 'w5bad\.\\?s_ffq_[0-9]+ ' || true)
echo "freed bits: netlist-flop state $st · other than state/inputs $fr (expected 1469 · 64)"
[ "$st" = 1469 ] && [ "$fr" = 64 ] || { echo "⛔ freed-bit accounting does not close"; exit 6; }
cn=$(clock "$OUT/gate_exp.v" gate_exp clk_net); cr=$(clock "$OUT/gold_exp.v" gold_exp clk_rtl)
for t in net rtl; do
  grep -q '^UNSATISFIABLE' "$OUT/clk_$t.abc" || { echo "⛔ $t: a flip-flop is not clocked by clk, or something else hangs on clk (or not proved)"; exit 3; }
  echo "clock, $t: every flip-flop takes the rising edge of clk, and nothing else hangs on it ($(cat "$OUT/clk_$t.count")): UNSATISFIABLE"
done
grep -q '^1469 clocks' "$OUT/clk_net.count" || { echo "⛔ not 1469 clocks in the netlist"; exit 6; }
# CONTROL: swap the first and2 that drives a core32 net for an or2 (same pins); the miter must go SAT
python3 - "$OUT/gate_cut.v" "$OUT/gate_cut_mut.v" <<'PY'
import re, sys
t = open(sys.argv[1]).read()
m = re.search(r'sky130_fd_sc_hd__and2_(\d+)(\s+\S+\s*\([^;]*?\.X\(\s*\\core\.u_core\.[^)]*\))', t, re.S)
if not m: sys.exit("⛔ no and2 driving a core32 net to mutate")
t = t[:m.start()] + 'sky130_fd_sc_hd__or2_' + m.group(1) + m.group(2) + t[m.end():]
open(sys.argv[2], 'w').write(t)
print("mutant: " + ' '.join(m.group(2).split())[:120], file=sys.stderr)
PY
mutant() { cut_gate "$OUT/gate_cut_mut.v" "$OUT/gate_exp_mut.v" && prove "$OUT/gate_exp_mut.v" w5mut; }
# CONTROL: a second driver, on each side: uo_out[0] is driven by its own inverse too, and uio_oe[2], tied to 0, is tied to 1 behind it
twice() { python3 -c 'import sys; t = "\n" + open(sys.argv[1]).read(); i = t.index("endmodule", t.index("\nmodule tt_um_saltworks_ndf_c32")); open(sys.argv[2], "w").write(t[:i] + sys.argv[3] + "\n" + t[i:])' "$@"; }
two() { refused "$1" && grep -q 'multiple conflicting drivers' "$1"; } # by `check`, and for that reason
rtl_twice() {  # $1 tag, $2 what is added
  mkdir -p "$OUT/$1.d"; cp "$R"/*.v "$OUT/$1.d/"; twice "$R/tt_um_saltworks_ndf_c32.v" "$OUT/$1.d/tt_um_saltworks_ndf_c32.v" "$2"
  if drivers "$OUT/$1.d" "$OUT/$1.log" || ! two "$OUT/$1.log"; then echo "passed: $2"; else echo REFUSED; fi
}
net_twice() {
  twice "$OUT/gate_cut.v" "$OUT/$1.cut.v" "$2"
  if cut_gate "$OUT/$1.cut.v" "$OUT/$1.exp.v" > "$OUT/$1.log" 2>&1 || ! two "$OUT/$1.log"; then echo "passed: $2"; else echo REFUSED; fi
}
grep -q '^ *assign uio_oe\[2\] = net;' "$OUT/gate_cut.v" || { echo "⛔ uio_oe[2] is not the net of a tie cell here"; exit 2; }
# CONTROLS on the clock; each one is a fault that the miter, with clk tied to 0, passes
swap() { python3 -c 'import sys; t = open(sys.argv[1]).read(); a, b = sys.argv[3:5]; assert t.count(a) == 1, "not there once: " + a; open(sys.argv[2], "w").write(t.replace(a, b))' "$@"; }
FF='sky130_fd_sc_hd__dfxtp_2 _11332_ (.CLK(clknet_leaf_2_clk),'
net_clock() {  # $1 tag, $2 old, $3 new, $4 a cell that is added
  swap "$OUT/gate.v" "$OUT/$1.s.v" "$2" "$3" && twice "$OUT/$1.s.v" "$OUT/$1.g.v" "$4" && python3 "$HERE/cut_netlist.py" "$OUT/$1.g.v" "$OUT/$1.cut.v" "$OUT/$1.tsv" &&
    cut_gate "$OUT/$1.cut.v" "$OUT/$1.exp.v" && clock "$OUT/$1.exp.v" gate_exp "$1"
}
rtl_swap() {  # $1 tag, $2 file, $3 old, $4 new
  mkdir -p "$OUT/$1.d" && cp "$R"/*.v "$OUT/$1.d/" && swap "$R/$2" "$OUT/$1.d/$2" "$3" "$4" && cut_rtl "$OUT/$1.d" "$OUT/$1.exp.v" "$OUT/$1.json"
}
rtl_clock() { rtl_swap "$@" && clock "$OUT/$1.exp.v" gold_exp "$1"; }
# CONTROL: uio_oe[2], a pin's direction, is driven by nobody (z), on each side: the comparison must go SAT
rtl_open() { rtl_swap "$@" && sat "$1" w5bad "$OUT/$1.exp.v" "$OUT/gate_exp.v" "$OUT/w5bad.v"; }
net_open() { swap "$OUT/gate_cut.v" "$OUT/$1.cut.v" "$2" "$3" && cut_gate "$OUT/$1.cut.v" "$OUT/$1.exp.v" && prove "$OUT/$1.exp.v" "$1"; }
OE="assign uio_oe  = 8'b1011_0011;"
PC='always @(posedge clk) if (!rst_n) pc_r <= 32'"'h0; else if (en) pc_r <= pc_next;"
# All controls, side by side; each one's verdict is read from its own file, which is empty until it has one
ctl() { t=$1; shift; "$@" > "$OUT/ctl_$t.out" 2>&1 & }
ctl mutant mutant
ctl two1 rtl_twice two1 'assign uo_out[0] = ~uo_out[0];'
ctl two2 rtl_twice two2 "assign uio_oe[2] = 1'b1;"
ctl two3 net_twice two3 'sky130_fd_sc_hd__inv_1 twice (.A(uo_out[0]), .Y(uo_out[0]));'
ctl two4 net_twice two4 'sky130_fd_sc_hd__conb_1 twice (.HI(net));'
ctl open1 rtl_open open1 tt_um_saltworks_ndf_c32.v "$OE" "assign uio_oe  = 8'b1011_0z11;"
ctl open2 net_open open2 'assign uio_oe[2] = net;' "assign uio_oe[2] = 1'bz;"
ctl clk1 net_clock clk1 "$FF" 'sky130_fd_sc_hd__dfxtp_2 _11332_ (.CLK(rst_n),' ''
ctl clk2 net_clock clk2 "$FF" 'sky130_fd_sc_hd__dfxtp_2 _11332_ (.CLK(late),' 'sky130_fd_sc_hd__or2_1 planted (.A(clk), .B(rst_n), .X(late));'
ctl clk3 net_clock clk3 '.D(_00000_)' '.D(late)' 'sky130_fd_sc_hd__and2b_1 planted (.A_N(clk), .B(_00000_), .X(late));'
ctl clk4 rtl_clock clk4 core32.v "$PC" "$(echo "$PC" | sed 's/posedge/negedge/')"
ctl clk5 rtl_clock clk5 core32.v 'always @(posedge clk) if (en && reg_we' 'wire gated = clk & en; always @(posedge gated) if (en && reg_we'
ctl clk6 rtl_clock clk6 tt_um_saltworks_ndf_c32.v "$OE" "assign uio_oe  = 8'b1011_0011 ^ {2'b0, clk, 5'b0};"
wait
sed 's/^/mutant: /' "$OUT/ctl_mutant.out"
grep -q '^SATISFIABLE' "$OUT/ctl_mutant.out" || { echo "⛔ MUTANT NOT REFUSED — the W5 miter cannot see a core cell"; exit 5; }
for t in two1 two2 two3 two4; do grep -qx REFUSED "$OUT/ctl_$t.out" || { echo "⛔ A SECOND DRIVER WAS NOT REFUSED: $t"; tail -3 "$OUT/ctl_$t.out"; exit 5; }; done
echo "a second driver: refused in the RTL and in the netlist"
for t in open1 open2; do grep -q '^SATISFIABLE' "$OUT/ctl_$t.out" || { echo "⛔ A PIN THAT NOBODY DRIVES WAS NOT REFUSED: $t"; tail -3 "$OUT/ctl_$t.out"; exit 5; }; done
echo "a pin that nobody drives: refused in the RTL and in the netlist"
for t in clk1 clk2 clk3 clk4 clk5 clk6; do grep -q '^SATISFIABLE' "$OUT/ctl_$t.out" || { echo "⛔ A FAULT ON THE CLOCK WAS NOT REFUSED: $t"; tail -3 "$OUT/ctl_$t.out"; exit 5; }; done
echo "six faults on the clock, three on each side: refused"
echo "W5 PROVEN; mutant control REFUSED"
