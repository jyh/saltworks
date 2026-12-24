#!/bin/sh
# run_sequencer.sh: what stands around the three MAC cells of the submitted chip does what spec.v says, in every clock, by SAT.
#
#   sh SaltWorks/Silicon/Formal/sequencer/run_sequencer.sh
#
# The subject is the tile's top module, tt_um_saltworks_ndf_c32.v at 01e19f7 in jyh/tt-neural-dataflow-fabric, with its cells and serialisers: the counters, the
# strobes that load a weight, add a bias, multiply and send a result, and the header of each result. refine_w5/run_w5.sh ties these files to the netlist.
# WHAT IS ASKED, for every input; `start` of every state, the others of every state that a reset or a `sof` can lead to:
#   clocks-fabric, clocks-tile   of the switch fabric, and of the tile without it:
#             every flip-flop on both sides takes `clk` itself, at its rising edge, and none has a start value (yosys's `sat` does not
#             look at the edge, and takes a start value as given)
#   start     after one clock of reset or `sof`, whatever the registers held, the two sides stand in the relation of both.v (relation.py writes it),
#             if the page's weights and sums are taken to be what the chip's are: the page promises nothing of them before a load and a clear
#   outputs   in that relation the tile hands the same bits to the switch fabric as the page, with its own clock, reset and `sof` and eight bits to a
#             frame; and the host's pins have what the fabric says of port 5, and are outputs, where its own bit and `sof` are inputs
#   step      and after a clock they stand in it again, with any input, reset and `sof` among them
#   weights   from the page alone: a weight at its first use is the byte as it came and 24 copies of its last bit, the rule of
#             docs/ERRATUM-ndf-mac-weights-2026-12-23.md (weights: a start brings its invariant about, a clock keeps it, and it gives the rule)
#   frame     the submitted switch fabric counts the clocks as the page does, and carries a frame from any one port to any one port
# WHAT IS NOT: that the page is what anyone wanted: it has the erratum in it, at (1), (2) and (3). The CPU and its bus, which share the tile, are cut away here, and
# so is the fourth cell, which nothing reads. Trusted: yosys, its SAT solver, the cell library's functions, spec.v, and says.v for the last two.
# one_driver.ys goes over each side first, for a net with two drivers would let the solver prove anything.
# CONTROL: faults are planted in the submitted files and in the page, one at a time, and each must be refused, by the question that is named beside it.
#
# env: TTDIR (a clone of that repository) · LIB (the cell library's .lib; looked for under ~/.volare if absent) · OUT (scratch; a temporary directory if absent)
#      PLANTS=no asks the questions of the submitted files alone
# EXIT 0 = proved, and every planted fault refused · 1 = the tile differs from spec.v · 2 = could not run, or a control failed
set -u
HERE=$(cd "$(dirname "$0")" && pwd); REF=01e19f7ef1d1c68255ea424265251c0a377e4b7e
TTDIR=${TTDIR:-$HOME/projects/claude/seats/silicon/tt-neural-dataflow-fabric}
no() { echo "⛔ $*" >&2; exit 2; }
if [ -z "${OUT:-}" ]; then OUT=$(mktemp -d "${TMPDIR:-/tmp}/sequencer.XXXXXX") || exit 2; trap 'rm -rf "${OUT:?}"' EXIT; fi
mkdir -p "$OUT/chip" || exit 2
command -v yosys > /dev/null 2>&1 || no "yosys is not here"
LIB=${LIB:-$(find "$HOME/.volare" -path '*8afc8346a57fe1ab7934ba5a6056ea8b43078e71*sky130A*' -name sky130_fd_sc_hd__tt_025C_1v80.lib -print 2> /dev/null | sort | sed -n 1p)}
[ -f "$LIB" ] || no "the cell library is not here: '$LIB'"
TOP=tt_um_saltworks_ndf_c32.v; FAB=banyan_fabric.v
for f in $TOP mac_cell_signed_shell.v ser_organ.v $FAB bitserial_switch.v plane32bus.v; do git -C "$TTDIR" show "$REF:src/$f" > "$OUT/chip/$f" || no "src/$f at $REF is not in $TTDIR"; done
python3 "$HERE/relation.py" "$OUT" || exit 2

clocks() { # number of flip-flops: all of one kind, all on clk, none with a start value
  cat <<YS
select -assert-none a:init
design -push-copy
simplemap
opt_clean
select -assert-count $1 t:*DFF* t:*dff* t:*latch* t:*LATCH* t:\$ff t:\$_FF_ t:\$sr t:\$_SR_*
select -assert-count $1 w:clk %co1:+\$_DFF_P_[C] t:\$_DFF_P_ %i
design -pop
YS
}
SAT="sat -verify -enable_undef -set-def-inputs"
flat() { printf 'hierarchy -check -top %s\nproc -noopt\nflatten\nscript %s/../one_driver.ys\n' "$1" "$HERE"; }
prove() { # label top.v fabric.v spec.v -> prints the question that is not answered with yes, or `proved`
  cat > "$OUT/$1.ys" <<YS
read_verilog $4 $HERE/says.v
log QUESTION weights
$(flat weights)
opt_expr -keepdc
opt_clean
$SAT -seq 2 -set-at 1 realign 1 -set-def-at 1 known -prove-skip 1 -prove inv 1 weights
$SAT -seq 2 -set-at 1 inv 1 -set-def-at 1 known -prove-skip 1 -prove inv 1 weights
$SAT -seq 1 -set-at 1 inv 1 -set-def-at 1 known -prove rule 1 weights
design -reset
read_verilog $4 $HERE/says.v $3 $OUT/chip/bitserial_switch.v
log QUESTION clocks-fabric
$(flat frame)
select -assert-none a:init
opt_expr -keepdc
opt_clean
$(clocks 67)
log QUESTION frame
$SAT -seq 2 -set-at 1 realign 1 -set-def-at 1 known -prove-skip 1 -prove start 1 frame
$SAT -seq 2 -set-at 1 step 1 -set-def-at 1 known -prove-skip 1 -prove step 1 frame
$SAT -seq 14 -set-at 1 start 1 -set-def-at 1 known -set sent 1 -prove routed 1 frame
design -reset
read_liberty -ignore_miss_func $LIB
read_verilog -lib $OUT/chip/plane32bus.v
read_verilog $HERE/ports.v
read_verilog $2 $OUT/chip/mac_cell_signed_shell.v $OUT/chip/ser_organ.v
log QUESTION clocks-tile
$(flat tt_um_saltworks_ndf_c32)
select -assert-none a:init
expose -input w:fab.dout_there w:fab.cnt_there w:fab.valid_there w:retire_o
expose w:fab.clk_here w:fab.rst_here w:fab.sof_here w:fab.din_here w:fab.bits_here
delete t:fabric_elsewhere t:plane32bus
script $OUT/expose.ys
read_verilog $4 $OUT/both.v
$(flat both)
opt_expr -keepdc
opt_clean
$(clocks 612)
log QUESTION start
$SAT -seq 2 -set-at 1 realign 1 -set-def-at 1 known -prove-skip 1 -prove first 1 both
log QUESTION outputs
$SAT -seq 1 -set-at 1 rel 1 -prove same 1 both
log QUESTION step
$SAT -seq 2 -set-at 1 rel 1 -prove-skip 1 -prove rel 1 both
YS
  yosys -s "$OUT/$1.ys" > "$OUT/$1.log" 2>&1; yrc=$?; at=$(sed -n 's/^QUESTION //p' "$OUT/$1.log" | tail -n 1)
  if [ $yrc = 0 ] && [ "$(grep -c 'SAT proof finished - no model found: SUCCESS!' "$OUT/$1.log")" = 9 ]; then echo proved; return; fi
  [ $yrc = 0 ] && { echo "no verdict"; return; }
  if grep -q 'SAT proof finished - model found: FAIL!' "$OUT/$1.log"; then echo "$at"
  elif grep -q "ERROR: Found [0-9]* problems in 'check -assert'" "$OUT/$1.log"; then echo drivers
  elif [ "${at%-*}" = clocks ] && grep -q -E 'ERROR: Assertion failed: selection .*(a:init|DFF)' "$OUT/$1.log"; then echo "$at"
  else echo "no verdict"; fi
}

got=$(prove submitted "$OUT/chip/$TOP" "$OUT/chip/$FAB" "$HERE/spec.v")
case $got in
  proved) echo "the submitted sequencer does what spec.v says: $(grep 'Solving problem' "$OUT/submitted.log" | tail -n 1 | sed 's/.*with //')" ;;
  drivers) grep '^Warning: ' "$OUT/submitted.log" | head -n 3 >&2; no "a net with two drivers or with none, or a loop: SAT can say nothing of it" ;;
  "no verdict") tail -n 3 "$OUT/submitted.log" >&2; no "no verdict" ;;
  *) echo "⛔ THE TILE DIFFERS FROM spec.v, at the question '$got' (set OUT to keep submitted.log)"; exit 1 ;;
esac
[ "${PLANTS:-yes}" = no ] && { echo "NO FAULT WAS PLANTED"; exit 0; }

n=0
plant() { # question file(top|fabric|page) label sed-program: one fault, and it must be refused by that question
  t=$OUT/chip/$TOP; b=$OUT/chip/$FAB; s=$HERE/spec.v; n=$((n + 1)); p=$OUT/p$n.v
  case $2 in top) src=$t; t=$p ;; fabric) src=$b; b=$p ;; page) src=$s; s=$p ;; esac
  sed "$4" "$src" > "$p"
  [ "$(diff "$src" "$p" | grep -c '^>')" = 1 ] || no "plant $n ($3) did not change one line"
  [ "${PLANTS:-yes}" = lines ] && return
  got=$(prove "p$n" "$t" "$b" "$s"); [ "$got" = "$1" ] || no "plant $n ($3): wanted $1, got $got ($OUT/p$n.log)"
  printf 'refused: %-7s %-13s %s\n' "$2" "$1" "$3"
}
plant start   top 'sof does not set the counters back'                       's/^    if (!rst_n || sof) begin cyc /    if (!rst_n) begin cyc /'
plant step    top 'the run goes on one frame less'                           "s/frame_end && frm != 5'd22/frame_end \&\& frm != 5'd21/"
plant step    top 'cell 0 loads its second weight a frame early'             "s/^  wire ld_f0 = \(.*\)(frm==5'd8);/  wire ld_f0 = \1(frm==5'd7);/"
plant step    top 'the last bit is loaded 23 times more, not 24'             "s/ext1 <= 5'd24;/ext1 <= 5'd23;/"
plant step    top 'the first bit of the byte is held, not the last'          "s/if (ld_f1 && sign_cyc) sh1/if (ld_f1 \&\& cyc == 4'd6) sh1/"
plant step    top 'cell 2 adds its bias a clock early'                       "s/^  wire bias2 = \(.*\)4'd11/  wire bias2 = \14'd10/"
plant step    top 'cell 1 takes its input from port 0'                       's/(st_f1 && payload) ? fab_out\[1\]/(st_f1 \&\& payload) ? fab_out[0]/'
plant step    top 'the eighth bit of an input counts as plus'                "s/^  wire sgn2  = st_f2 && sign_cyc;/  wire sgn2  = 1'b0;/"
plant step    top 'the sums are not cleared at the start of a run'           "s/^  wire clr   = .*/  wire clr   = 1'b0;/"
plant step    top 'the weight stands still while an input comes in'          's/^  wire en_w0 = load0 || (st_f0 && payload) || bias0;/  wire en_w0 = load0 || bias0;/'
plant step    top 'the result of cell 1 is taken a frame early'              "s/^  wire act1 = (frm==5'd16)/  wire act1 = (frm==5'd15)/"
plant step    top 'the result of cell 2 is taken before its last input'      "s/^  wire act2 = (frm==5'd17)/  wire act2 = (frm==5'd16)/"
plant outputs top 'the result of cell 2 is sent to port 4'                   "s/hdr_bit(3'd5, cyc)/hdr_bit(3'd4, cyc)/"
plant outputs top 'the third activity bit of a header is missing'            "s/c==4'd2||c==4'd4)/c==4'd2)/"
plant outputs top 'cell 1 sends a frame early'                               "s/^  wire em_f1 = (frm==5'd17);/  wire em_f1 = (frm==5'd16);/"
plant outputs top 'the port that nothing sends into sends what the host does' "s/^  assign fab_in\[6\] = 1'b0;/  assign fab_in[6] = edge_in_dat;/"
plant clocks-tile top 'the held bits are taken at the falling edge'          '/^  reg sh0, sh1, sh2;/{n;s/posedge/negedge/;}'
plant clocks-tile top 'a held bit starts at 0 without a reset'               "s/^  reg sh0, sh1, sh2;/  reg sh0 = 1'b0, sh1, sh2;/"
plant outputs top 'the fabric never hears of sof'                            "63s/\.sof(sof),$/.sof(1'b0),/"
plant outputs top 'two inputs of the fabric are exchanged'                   's/^    \.din(fab_in), \.dout(fab_out), .*/    .din({fab_in[7:2], fab_in[0], fab_in[1]}), .dout(fab_out), .cnt_o(cnt_o), .valid(valid)/'
plant outputs top 'the fabric is built for nine bits to a frame'              's/#(\.PAYLOAD(8)) fab/#(.PAYLOAD(9)) fab/'
plant outputs top 'the pin of the result is no output'                       "s/^  assign uio_oe  = 8'b1011_0011;/  assign uio_oe  = 8'b1010_0011;/"
plant outputs top 'the host is never told that a byte is there'              "s/^  assign edge_out_vld = valid;/  assign edge_out_vld = 1'b0;/"
plant drivers top 'a port of the fabric is driven twice, to 0 and by a cell' "s/^  assign fab_in\[3\] = 1'b0;/  assign fab_in[2] = 1'b0;/"
plant weights page 'the weight moves down when a bit comes in'               's/w <= {w\[30:0\], d};/w <= {d, w[31:1]};/'
plant weights page 'zeros below the byte, not copies of its last bit'        's/w <= {w\[30:0\], w\[0\]};/w <= {w[30:0], 1'"'"'b0};/'
plant step    page 'the bias is added twice'                                 's/f == B+2 && c == 11;/f == B+2 \&\& (c == 11 || c == 12);/'
plant step    page 'a negative sum is sent as it is'                         's/s <= sum\[31\] ? 0 : sum;/s <= sum;/'
plant outputs page 'the low byte of the sum is sent'                         's/byte_ ? s\[c\]/byte_ ? s[c-6]/'
plant clocks-fabric page 'the frames start at 0 without a reset'             's/^  always @(posedge clk)$/  initial f = 0; always @(posedge clk)/'
plant clocks-fabric fabric 'the fabric counts at the falling edge'          's/always @(posedge clk) begin/always @(negedge clk) begin/'
plant frame   fabric 'the fabric counts 13 clocks'                           's/cnt == FRAME - 1/cnt == FRAME - 2/'
plant frame   fabric 'sof does not set the fabric back'                      's/^        else if (sof)    cnt <= .*/        else if (sof)    cnt <= cnt;/'
plant frame   fabric 'one switch has its two outputs exchanged'              's/\.out0(w2\[4\]), \.out1(w2\[5\])/.out0(w2[5]), .out1(w2[4])/'
plant frame   fabric 'the switches take the address a clock late'            's/(cnt == 2 \* s + 1)/(cnt == 2 * s + 2)/'
[ "${PLANTS:-yes}" = lines ] && { echo "$n faults, one line each; NONE WAS ASKED"; exit 0; }
echo "SEQUENCER PROVEN; $n planted faults REFUSED"
