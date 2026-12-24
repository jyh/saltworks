#!/bin/bash
# step.sh <workdir>      (run.sh calls it; it needs yosys, and some seconds)
#
# One clock edge of the submitted core and bus adapter (RTL), from EVERY state that a reset can lead to, with every input. A solver (yosys
# sat, MiniSat) is asked what sof does at that edge. The states are those in which `inv` of step.vh is true: it is true after a reset, and
# every edge keeps it, whatever sof and the pins do (the first question).
# Exit code 0: the seven answers are the ones wanted. 3: one is not. Any other: the solver gave no answer, or it broke.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); W=$1; D=$W/step; mkdir -p "$D"
python3 - "$W/src/busadapt8.v" "$W/ctl/busadapt8.v" "$HERE/step.vh" "$D" <<'PY'
import sys
ship, ctl, props, out = sys.argv[1:]
for name, path in (('ship', ship), ('ctl', ctl)):
    text = open(path).read()
    assert text.count('endmodule') == 1
    open(f'{out}/{name}.v', 'w').write(text.replace('endmodule', open(props).read()))
PY
rc=0
ask() {  # ask <ship|ctl> <question of step.vh> <wanted: true|false> <in words>
  local got a log=$D/$1.$2.log
  yosys -q -l "$log" -p "read_verilog -formal -D $2 $D/$1.v; read_verilog $W/src/core32.v $W/src/plane32bus.v; hierarchy -check -top plane32bus; proc; flatten; memory_map; opt_clean; async2sync; dffunmap; chformal -lower; sat -seq 2 -prove-skip 1 -prove-asserts -set-assumes plane32bus" > "$D/$1.$2.out" 2>&1 || true
  if   grep -q 'SAT proof finished - no model found: SUCCESS!' "$log"; then got=true;  a="true"
  elif grep -q 'SAT proof finished - model found: FAIL!'       "$log"; then got=false; a="false, the solver shows a case"
  else got=; a="NO ANSWER; the last line of yosys: $(tail -1 "$D/$1.$2.out")"; rc=2; fi
  printf '%s | %s\n' "$4" "$a"
  if [ -n "$got" ] && [ $got != "$3" ]; then echo "⛔ wanted: $3"; [ $rc = 2 ] || rc=3; fi
}
ask ship Q_INV     true  "a reset leads into the states asked about, and no edge leads out"
ask ship Q_AGAIN   true  "sof in phase 0, 1 or 2 of a fetch or load: the same loop starts again; only the bytes collected so far may differ"
ask ship Q_STORE   true  "sof in phase 0, 1 or 2 of a store: the store starts again with its address; only the bytes collected so far may differ"
ask ship Q_LAST    true  "sof in phase 3: the loop is done, and the next is the one that comes without sof (a store's address comes once more)"
ask ship Q_REACHED false "control: no state asked about has sof in phase 2 of a fetch"
ask ship Q_AGAIN3  false "control: sof in phase 3 of a fetch or load: the same loop starts again"
ask ctl  Q_AGAIN   false "control: without the repair of 2026-09-06, sof in phase 0, 1 or 2 of a fetch or load: the same loop starts again"
exit $rc
