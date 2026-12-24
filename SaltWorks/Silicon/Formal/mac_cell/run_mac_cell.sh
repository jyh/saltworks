#!/bin/sh
# run_mac_cell.sh: the MAC cell of the submitted chip does what spec.v says, in every clock, by SAT.
#
#   sh SaltWorks/Silicon/Formal/mac_cell/run_mac_cell.sh
#
# The cell is SaltWorks/Silicon/RTL/mac_cell_signed_shell.v, the same bytes as src/mac_cell_signed_shell.v at 01e19f7 in
# jyh/tt-neural-dataflow-fabric (the git blob is checked). refine_w5/run_w5.sh ties that file, in the whole tile, to the netlist.
# WHAT IS PROVED: if the 64 flip-flops of the cell and of spec.v hold the same bits, then for every input the 32 outputs are the
# same, and after the clock the flip-flops hold the same bits again. That is all that is assumed: `sat -tempinduct-inductonly` would assume
# the outputs equal too, and so it "proves" a cell with output 5 inverted, for no state is left (the first plant below).
# WHAT IS NOT: that the two start alike. At power-up the flip-flops hold anything; `clr` clears the accumulator, and only 32
# clocks of `en_wsh` replace the weight. Nothing here is about the sequencer that drives the cell, which loads most weights
# wrong (docs/ERRATUM-ndf-mac-weights-2026-12-23.md). Trusted: yosys, its SAT solver, the cell library's functions, spec.v.
# yosys' `sat` does not look at clocks, so that all 64 flip-flops take `clk` itself, at its rising edge, is asked beside it.
# Nor does it see a net with two drivers: it takes both as true, no state is left where they differ, and it "proves" the cell.
# So one_driver.ys goes over each side first; it refuses a net with two drivers, a net with none, and a loop. For the netlist it
# stands before `proc`, whose clean-up can take a second driver away unseen (the first of the two plants for it shows that).
# A value `x` in spec.v promises nothing, so it is no equal of a 0 or a 1 of the cell (`-enable_undef`; without it an `x` was read as 0). And a
# side that gives a register a start value is refused, because the start is not compared.
# CONTROL: faults are planted in the netlist, in its clocks and in the specification, one at a time, and each must be refused.
#
# env: LIB (the cell library's .lib; looked for under ~/.volare if absent) · OUT (scratch; a temporary directory if absent)
# EXIT 0 = proved, and every planted fault refused · 1 = the cell differs from spec.v · 2 = could not run, or a control failed
set -u
HERE=$(cd "$(dirname "$0")" && pwd); NET=$HERE/../../RTL/mac_cell_signed_shell.v; SPEC=$HERE/spec.v
BLOB=354c379610b734ff83d3f3771b6aa50666cec6e9
no() { echo "⛔ $*" >&2; exit 2; }
if [ -z "${OUT:-}" ]; then OUT=$(mktemp -d "${TMPDIR:-/tmp}/mac_cell.XXXXXX") || exit 2; trap 'rm -rf "${OUT:?}"' EXIT; fi
mkdir -p "$OUT" || exit 2
command -v yosys > /dev/null 2>&1 || no "yosys is not here"
LIB=${LIB:-$(find "$HOME/.volare" -path '*8afc8346a57fe1ab7934ba5a6056ea8b43078e71*sky130A*' -name sky130_fd_sc_hd__tt_025C_1v80.lib -print 2> /dev/null | sort | sed -n 1p)}
[ -f "$LIB" ] || no "the cell library is not here: '$LIB'"
[ "$(git hash-object "$NET")" = $BLOB ] || no "mac_cell_signed_shell.v is not the submitted file"

DEFD=$(k=3; while [ $k -le 66 ]; do printf ' -set-def-at 1 gate_i%d' $k; k=$((k + 1)); done) # and they are 0 or 1, as each input is in both clocks
STATE=$(k=3; while [ $k -le 66 ]; do printf ' w:i%d' $k; k=$((k + 1)); done)
SAME=$(k=3; while [ $k -le 66 ]; do printf ' -set-at 1 gate_i%d gold_i%d' $k $k; k=$((k + 1)); done) # and nothing else, in clock 1
side() { # one driver for each net; the flip-flops of one side: 64, all of one kind, all on clk; their outputs made visible under the netlist's names
  cat <<YS
proc -noopt
script $HERE/../one_driver.ys
select -assert-none a:init
opt_expr -keepdc
simplemap
opt_clean
select -assert-count 64 t:*DFF* t:*dff* t:*latch* t:*LATCH* t:\$ff t:\$_FF_ t:\$sr t:\$_SR_*
select -assert-count 64 w:clk %co1:+\$_DFF_P_[C] t:\$_DFF_P_ %i
select -assert-count 64$STATE
expose$STATE
rename mac_cell_signed_shell $1
design -stash $1
YS
}
prove() { # label netlist specification -> 0 proved, 1 a counterexample, 3 the clocks, the count or a start value of the flip-flops, 4 a net's drivers, 2 no verdict
  { cat <<YS
read_liberty -ignore_miss_func $LIB
read_verilog $2
hierarchy -check -top mac_cell_signed_shell
flatten
script $HERE/../one_driver.ys
YS
    side gate
    cat <<YS
design -reset
read_verilog $3
hierarchy -check -top mac_cell_signed_shell
YS
    side gold
    cat <<YS
design -copy-from gate -as gate gate
design -copy-from gold -as gold gold
miter -equiv -flatten -make_outputs gold gate miter
hierarchy -top miter
sat -verify -enable_undef -set-def-inputs -seq 2$SAME$DEFD -prove trigger 0 -show-inputs miter
YS
  } > "$OUT/$1.ys"
  yosys -s "$OUT/$1.ys" > "$OUT/$1.log" 2>&1; yrc=$?
  if [ $yrc = 0 ] && grep -q 'SAT proof finished - no model found: SUCCESS!' "$OUT/$1.log"; then return 0; fi
  [ $yrc = 0 ] && return 2
  grep -q 'SAT proof finished - model found: FAIL!' "$OUT/$1.log" && return 1
  grep -q 'ERROR: Assertion failed: selection .*w:i3 w:i4' "$OUT/$1.log" && return 2 # a name of a state's wire is missing: nothing was compared
  grep -q 'ERROR: Assertion failed: selection' "$OUT/$1.log" && return 3
  grep -q "ERROR: Found [0-9]* problems in 'check -assert'" "$OUT/$1.log" && return 4
  return 2
}

prove cell "$NET" "$SPEC"
case $? in
  0) echo "the submitted cell equals spec.v: $(grep 'Solving problem' "$OUT/cell.log" | tail -n 1 | sed 's/.*with //')" ;;
  1) echo "⛔ THE CELL DIFFERS FROM spec.v; the inputs are in cell.log (set OUT to keep it)"; exit 1 ;;
  3) echo "⛔ THE CELL DIFFERS FROM spec.v: not 64 flip-flops, or not all on clk at its rising edge, or one has a start value"; exit 1 ;;
  4) grep '^Warning: ' "$OUT/cell.log" | head -n 3 >&2; no "a net with two drivers or with none, or a loop: SAT can say nothing of it" ;;
  *) tail -n 3 "$OUT/cell.log" >&2; no "no verdict" ;;
esac

n=0
plant() { # want(1|3|4) file(net|spec) label sed-program: one fault, and it must be refused for its own reason
  if [ "$2" = net ]; then src=$NET; else src=$SPEC; fi
  n=$((n + 1)); sed "$4" "$src" > "$OUT/p$n.v"
  [ "$(diff "$src" "$OUT/p$n.v" | grep -c '^>')" = 1 ] || no "plant $n ($3) did not change one line"
  if [ "$2" = net ]; then prove "p$n" "$OUT/p$n.v" "$SPEC"; else prove "p$n" "$NET" "$OUT/p$n.v"; fi
  got=$?; [ $got = "$1" ] || no "plant $n ($3): wanted $1, got $got ($OUT/p$n.log)"
  printf 'refused: %-4s %s\n' "$2" "$3"
}
plant 1 net  'output 5 inverted, no state touched'         's/^  assign o5 = \(.*\);/  assign o5 = ~\1;/'
plant 1 net  'weight bit 7 kept when it should move'       's/\( m7 (.*\)\.S(en_wsh)/\1.S(en_acc)/'
plant 1 net  'accumulator bit 31 takes the wrong sum bit'  's/^  assign ns63 = n288;/  assign ns63 = n283;/'
plant 1 net  'one gate of the adder: or in place of xor'   's/__xor2_1 g287 /__or2_1 g287 /'
plant 3 net  'one flip-flop on the falling edge'           's/^\(  sky130_fd_sc_hd__dfxtp_2 q40 (.CLK(\)clk)/\1~clk)/'
plant 3 net  'one flip-flop on another clock'              's/^\(  sky130_fd_sc_hd__dfxtp_2 q40 (.CLK(\)clk)/\1i0)/'
plant 3 net  'one flip-flop left out'                      's/^  sky130_fd_sc_hd__dfxtp_2 q40 .*$/  assign i43 = 0;/'
plant 4 net  'a net driven twice, by its own inverse'      's/^endmodule/  sky130_fd_sc_hd__inv_1 twice (.A(d40), .Y(d40)); endmodule/'
plant 4 net  'output 5 driven twice, by an input too'      's/^endmodule/  assign o5 = i0; endmodule/'
plant 4 net  'a net tied to 0, then to 1'                  's/^endmodule/  wire tied; assign tied = 0; assign tied = 1; endmodule/'
plant 1 spec 'the sign cycle adds'                         's/acc - w/acc + w/'
plant 1 spec 'the enable goes before the clear'            's/^    if (clr) acc <= 0; /    if (clr \& !en_acc) acc <= 0; /'
plant 1 spec 'x comes in whether or not load is on'        's/x & load}/x}/'
plant 1 spec 'the weight moves the other way'              's/{w\[30:0\], x & load}/{x \& load, w[31:1]}/'
plant 1 spec 'the sum is kept without an enable'           's/else if (en_acc) acc/else acc/'
plant 1 spec 'the clear leaves the sum open'               's/^    if (clr) acc <= 0; /    if (clr) acc <= 32'"'"'bx; /'
plant 1 spec 'the bit below is open while load is off'     's/x & load}/load ? x : 1'"'"'bx}/'
plant 3 spec 'the registers start at 0'                    's/^  reg \[31:0\] w, acc;/  reg [31:0] w = 0, acc = 0;/'
plant 4 spec 'output 5 driven twice, by its own inverse'   's/^endmodule/  assign o5 = ~o5; endmodule/'
plant 4 spec 'a net tied to 0, then to 1'                  's/^endmodule/  wire tied; assign tied = 0; assign tied = 1; endmodule/'
echo "MAC CELL PROVEN; $n planted faults REFUSED"
