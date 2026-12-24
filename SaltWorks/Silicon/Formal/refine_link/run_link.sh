#!/bin/sh
# run_link.sh — desk AAU W1: the SAT link from the Lean pin model to the FABRICATED RTL.
#
# WHAT IS PROVED: the Lean model's transition function and pin outputs EQUAL those of
# core32.v + busadapt8.v + plane32bus.v at jyh/tt-neural-dataflow-fabric@01e19f7. That holds for
# every value of every flop, every input (rst_n and sof included) and every Verilog `x` in the gold
# (freed by `setundef -anyseq`, so no fixed choice is made for them). The gold's flops are cut open
# (`expose -evert-dff`); each alias of a flop's output net is tied to ONE state input, and EVERY
# alias's next-state output is compared (comb_wrap.py refuses a flop it cannot place). Two
# machines with equal transition and output functions over the same state, started from the
# same state, agree in every cycle, so this is the sequential link the Lean theorem needs.
# ABC `iprove` decides the miter.
# THE CLOCK is not looked at here: comb_wrap.py ties clk to 0. That every flip-flop of these Verilog files takes clk at its
# rising edge is asked by ../refine_w5/run_w5.sh (clock_wrap.py), for the whole chip.
# CONTROL: the model with SRA/SRAI transcribed as an ARITHMETIC shift must be found NOT equivalent.
# ONE DRIVER FOR EACH NET: of two drivers yosys keeps one and says nothing, and ABC would speak of a design that nobody wrote. So
# one_driver.ys goes over the Verilog before anything is cleaned up, and over the miter, where the 64 freed bits below must be all that has
# no driver. CONTROLS, in the Verilog and in the model: an output driven a second time, by its own inverse, and a net tied to 0 and to 1.
# env: OUT (scratch, required) · TTDIR (tape-out clone)
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../../.." && pwd)
TTDIR=${TTDIR:-$HOME/projects/claude/seats/silicon/tt-neural-dataflow-fabric}
OUT=${OUT:?set OUT to a scratch directory}; mkdir -p "$OUT/fab"
REF=01e19f7
CORE_BLOB=e8a918015484e542d3d0cee2ded4722add55910a
BUS_BLOB=c06e10a301d3adf61cefea352d4ebd8841cff648
PLANE_BLOB=d13825ee
for f in core32.v busadapt8.v plane32bus.v; do git -C "$TTDIR" show "$REF:src/$f" > "$OUT/fab/$f"; done
[ "$(git hash-object "$OUT/fab/core32.v")" = "$CORE_BLOB" ] || { echo "⛔ core32.v blob"; exit 2; }
[ "$(git hash-object "$OUT/fab/busadapt8.v")" = "$BUS_BLOB" ] || { echo "⛔ busadapt8.v blob"; exit 2; }
case "$(git hash-object "$OUT/fab/plane32bus.v")" in $PLANE_BLOB*) ;; *) echo "⛔ plane32bus.v blob"; exit 2;; esac
echo "gold: $REF core32 $CORE_BLOB · busadapt8 $BUS_BLOB · plane32bus ${PLANE_BLOB}… · $(yosys -V | cut -d' ' -f1-2)"

( cd "$ROOT" && OUT_DIR="$OUT" ../saltbuild.sh SaltWorks/Silicon/Formal/refine_link/emit.lean ) > "$OUT/emit.log" 2>&1 \
  || { echo "⛔ emit failed"; tail -5 "$OUT/emit.log"; exit 2; }
echo "model: model_comb.v $(git hash-object "$OUT/model_comb.v") · mutant $(git hash-object "$OUT/model_comb_ashr.v")"

F=$OUT/fab
drivers() {  # $1 = the directory of the three files: 0 if each net has one driver, 4 if not
  yosys -q -p "read_verilog $1/core32.v $1/busadapt8.v $1/plane32bus.v; hierarchy -check -top plane32bus; proc -noopt; flatten; script $HERE/../one_driver.ys" > "$OUT/drivers.log" 2>&1 && return 0
  grep -q "ERROR: Found [0-9]* problems in 'check -assert'" "$OUT/drivers.log" && return 4
  echo "⛔ check did not run" >&2; tail -3 "$OUT/drivers.log" >&2; exit 2
}
drivers "$F" || { echo "⛔ the Verilog has a net with two drivers or with none, or a loop"; grep '^Warning' "$OUT/drivers.log" | head -3; exit 4; }
yosys -q -p "read_verilog $F/core32.v $F/busadapt8.v $F/plane32bus.v; hierarchy -top plane32bus; proc; flatten; memory; opt_clean; async2sync; dffunmap; expose -evert-dff; opt_clean; rename plane32bus gold_exp; write_verilog -noattr $OUT/gold_exp.v" \
  || { echo "⛔ gold cut-open failed"; exit 2; }
python3 "$HERE/comb_wrap.py" "$OUT/gold_exp.v" model_comb > "$OUT/chkbad.v" 2> "$OUT/wrap.log" || { cat "$OUT/wrap.log"; exit 2; }
echo "wrap: $(cat "$OUT/wrap.log")"

GOLD=$OUT/gold_exp.v
prove() {  # $1 = model verilog, $2 = tag; prints ABC's verdict line; ends with 4 if a net of the miter has two drivers
  # the first `check` names the bits with no driver: the 64 freed below, two words of 32. They get one, and then no net may be reported
  rc=0; yosys -p "read_verilog $GOLD; read_verilog $1; read_verilog $OUT/chkbad.v; hierarchy -check -top chkbad; proc -noopt; flatten; check; setundef -undriven -anyseq; script $HERE/../one_driver.ys" > "$OUT/$2.drivers" 2>&1 || rc=$?
  [ $rc = 0 ] || grep -q "ERROR: Found [0-9]* problems in 'check -assert'" "$OUT/$2.drivers" || { echo "⛔ $2: check did not run" >&2; exit 2; }
  words=$(sed -n 's/^Warning: Wire \([^ ]*\) \[[0-9]*\] is used but has no driver\.$/\1/p' "$OUT/$2.drivers" | sort | uniq -c | awk '{ n++; if ($1 != 32) n = 9 } END { print n + 0 }')
  { [ $rc = 0 ] && [ "$words" = 2 ] && grep -qx 'Found and reported 64 problems.' "$OUT/$2.drivers"; } \
    || { echo "⛔ $2: a net with two drivers, or more than the 64 free bits: $(grep '^Warning' "$OUT/$2.drivers" | grep -v 'has no driver' | head -1)" >&2; exit 4; }
  yosys -p "read_verilog $GOLD; read_verilog $1; read_verilog $OUT/chkbad.v; hierarchy -top chkbad; proc; flatten; opt_clean; setundef -undef; setundef -anyseq; techmap; opt -fast; aigmap; opt_clean; write_aiger -zinit $OUT/$2.aig" > "$OUT/$2.ys.log" 2>&1 \
    || { echo "⛔ $2: AIG build failed"; exit 2; }
  # THE FREED-BIT ACCOUNTING: every bit treated as free must be a primary input of the miter
  # (the 1,126 flop-state bits and the 10 input bits) or one of the gold's regs[0] read leaves
  # (2 ports x 32 bits; regs is declared [1:31], so that read is `x` and is muxed away by rs==0).
  # A `z`, a net that nobody drives, is freed too (`setundef -undef`); left as it is, yosys calls it equal to anything.
  grep -F 'Treating undriven bit' "$OUT/$2.ys.log" | sed -E 's/.*chkbad\.(\\?[^ ]*) \[?[0-9]*\]? ?like.*/\1/' > "$OUT/$2.freed"
  st=$(grep -c -E '^\\?s_u_(core|bus)_' "$OUT/$2.freed" || true)
  pi=$(grep -c -E '^\\?(rst_n|sof|instr_byte)$' "$OUT/$2.freed" || true)
  ot=$(grep -v -c -E '^\\?(s_u_(core|bus)_|rst_n$|sof$|instr_byte$)' "$OUT/$2.freed" || true)
  echo "freed bits: state $st · inputs $pi · other $ot (expected 1126 · 10 · 64)" >&2
  [ "$st" = 1126 ] && [ "$pi" = 10 ] && [ "$ot" = 64 ] || { echo "⛔ $2: freed-bit accounting does not close" >&2; exit 6; }
  yosys-abc -c "read $OUT/$2.aig; strash; print_stats; iprove" > "$OUT/$2.abc" 2>&1
  grep -E 'SATISFIABLE|UNSATISFIABLE|i/o' "$OUT/$2.abc" | sed 's/\x1b\[[0-9;]*m//g'
}
v=$(prove "$OUT/model_comb.v" link)
echo "$v" | sed 's/^/link: /'
echo "$v" | grep -q '^UNSATISFIABLE' || { echo "⛔ LINK NOT PROVED"; exit 3; }
m=$(prove "$OUT/model_comb_ashr.v" mutant)
echo "$m" | sed 's/^/mutant: /'
echo "$m" | grep -q '^SATISFIABLE' || { echo "⛔ MUTANT NOT REFUSED — the link cannot see SRA/SRAI"; exit 5; }
# CONTROL: a second driver, on each side, as the last line of a module that has the output phase_o; `tied` is a net that is 0 and 1.
twice() { python3 -c 'import sys; t = "\n" + open(sys.argv[1]).read(); i = t.index("endmodule", t.index("\nmodule " + sys.argv[3])); open(sys.argv[2], "w").write(t[:i] + sys.argv[4] + "\n" + t[i:])' "$@"; }
mkdir -p "$OUT/twice"; cp "$F/core32.v" "$F/busadapt8.v" "$OUT/twice/"
for more in 'assign phase_o = ~phase_o;' "wire tied; assign tied = 1'b0; assign tied = 1'b1;"; do
  twice "$F/plane32bus.v" "$OUT/twice/plane32bus.v" plane32bus "$more"
  rc=0; drivers "$OUT/twice" || rc=$?
  { [ $rc = 4 ] && grep -q 'multiple conflicting drivers' "$OUT/drivers.log"; } || { echo "⛔ A SECOND DRIVER IN THE VERILOG WAS NOT REFUSED: $more"; exit 5; }
  twice "$OUT/model_comb.v" "$OUT/model_comb_twice.v" model_comb "$more"
  rc=0; ( prove "$OUT/model_comb_twice.v" twice ) > "$OUT/twice.out" 2>&1 || rc=$?
  { [ $rc = 4 ] && grep -q 'multiple conflicting drivers' "$OUT/twice.drivers"; } || { echo "⛔ A SECOND DRIVER IN THE MODEL WAS NOT REFUSED: $more"; exit 5; }
done
echo "a second driver: refused in the Verilog and in the model"
# CONTROL: the eight pins addr_byte are driven by nobody (z), in the Verilog as it is cut open and in the model: the link must go SAT
nobody() { sed "s/^\( *assign addr_byte = \).*;\$/\18'bz;/" "$1" > "$2"; [ "$(grep -c "^ *assign addr_byte = 8'bz;" "$2")" = 1 ] || { echo "⛔ no line that drives addr_byte in $1"; exit 2; }; }
nobody "$OUT/gold_exp.v" "$OUT/gold_open.v"; nobody "$OUT/model_comb.v" "$OUT/model_open.v"
( GOLD=$OUT/gold_open.v; prove "$OUT/model_comb.v" open1 ) > "$OUT/open1.out" 2>&1 & ( prove "$OUT/model_open.v" open2 ) > "$OUT/open2.out" 2>&1 & wait
for t in open1 open2; do grep -q '^SATISFIABLE' "$OUT/$t.out" || { echo "⛔ PINS THAT NOBODY DRIVES WERE NOT REFUSED: $t"; tail -3 "$OUT/$t.out"; exit 5; }; done
echo "pins that nobody drives: refused in the Verilog and in the model"
echo "LINK PROVEN; mutant control REFUSED"
