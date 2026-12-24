#!/bin/bash
# drives.sh <workdir> <rtl|gates> <asis|turned>      (run.sh calls it; it needs yosys and the PDK, 5 GB of memory and some minutes)
#
# Is there ANY drive of the pins that puts another int8 weight in a cell? A solver (yosys sat, MiniSat) looks for one.
# Every register starts with any value at all. Cycle 1 realigns (sof, or reset, or both). Then 309 cycles in which every other pin
# is free. The frame, cycle and extension counters depend only on the cycles since the last realign, and a run of the timetable is
# 308 cycles. So every use of a weight in every longer run, with sof at any time, is one of these cycles after some realign.
# Not covered: the state after power-up and before the first realign, and anything electrical.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); W=$1; KIND=$2; VARIANT=$3; D=$W/solver-$KIND-$VARIANT; mkdir -p "$D"
LIB=$PDK/lib/sky130_fd_sc_hd__tt_025C_1v80.lib
[ -f "$LIB" ] || { echo "STOP: no liberty file at $LIB"; exit 2; }
if [ "$KIND" = rtl ]; then
  SRC=""; for f in "$W"/src/*.v; do case $f in */sky130_models.v) ;; *) SRC="$SRC $f";; esac; done
else
  # the cells that hold no logic, and the power pins, are not in the liberty file's view of the design
  python3 - "$W/netlist.v" "$D/logic.v" <<'PY'
import re, sys
t = open(sys.argv[1]).read()
t = re.sub(r"\n\s*sky130_\w+__(decap|fill|tapvpwrvgnd|diode)\w*\s+\S+\s*\((?:[^;]*?)\);", "", t)
t = re.sub(r",?\s*\.(VPWR|VGND|VPB|VNB)\(\w+\)", "", t)
t = re.sub(r"\(\s*,", "(", t)
open(sys.argv[2], 'w').write(t)
PY
  SRC=$D/logic.v
fi
broke() { echo "STOP: yosys ended with $1; the end of $2:"; tail -3 "$2"; exit 2; }
yosys -q -p "read_liberty -ignore_miss_func $LIB; read_verilog -sv $SRC; hierarchy -top tt_um_saltworks_ndf_c32; proc; flatten; opt_clean; write_verilog -noattr $D/flat.v" > "$D/flatten.log" 2>&1 || broke $? "$D/flatten.log"
python3 "$HERE/mkmon.py" "$D/flat.v" "$D/question.v" "$VARIANT"
yosys -q -p "read_verilog -sv $D/question.v; hierarchy -top chk; proc; flatten; opt_clean; opt; memory_map; opt -full; opt_clean -purge; write_rtlil $D/question.il" > "$D/question.log" 2>&1 || broke $? "$D/question.log"

# Exit code 0: the four answers are the ones wanted for this variant. 3: one is not. Any other: the solver gave no answer, or it broke.
rc=0
ask() {  # ask <signal> <wanted when asis: none|one> <wanted when turned> <what a run in which the signal is 1 would be>
  local want=$2 got a; [ "$VARIANT" = turned ] && want=$3
  yosys -p "read_rtlil $D/question.il; sat -seq 310 -prove $1 0 -timeout 1500 chk" > "$D/$1.log" 2>&1 || true
  if   grep -q 'SAT proof finished - no model found: SUCCESS!' "$D/$1.log"; then got=none; a="no such run exists"
  elif grep -q 'SAT proof finished - model found: FAIL!'       "$D/$1.log"; then got=one;  a="the solver shows one"
  else got=; a="NO ANSWER; the last line of yosys: $(tail -1 "$D/$1.log")"; rc=2; fi
  printf '%s, %s | %s | %s\n' "$KIND" "$VARIANT" "$4" "$a"
  if [ -n "$got" ] && [ $got != "$want" ]; then echo "⛔ wanted: $want"; [ $rc = 2 ] || rc=3; fi
}
ask bad     none one  "a use at which bits 24..0 are not 25 copies of one bit"
ask hit_m1  one  one  "cell 0 uses -1"
ask hit_top one  none "cell 2 uses a5ffffff"
ask hit_45  none one  "cell 0 uses -45"
exit $rc
