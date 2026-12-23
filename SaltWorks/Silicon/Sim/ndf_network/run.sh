#!/bin/bash
# run.sh [rtl] [gates] [solver]        no argument: rtl
#
# Sends whole networks through the pins of the submitted chip (tt-neural-dataflow-fabric at 01e19f7) and compares with arithmetic.
#   rtl     the submitted Verilog. Needs iverilog and python3, nothing else.        under a minute
#   gates   the signed-off netlist, from the shuttle's repository. Needs the PDK.    some minutes
#   solver  is there any drive of the pins that loads another weight? yosys + PDK    some minutes, 16 GB of memory (SERIAL=1: 5 GB)
# environment: OUT     a scratch directory (default: a new one, removed at the end)
#              CHIP    a clone of the chip's repository, to read the sources from it and not from the network
#              NETLIST a local copy of the netlist
#              PDK     .../sky130A/libs.ref/sky130_fd_sc_hd of open_pdks 8afc8346 (default: looked for under ~/.volare)
#
# THE BENCH MUST BE RED ON THE SUBMITTED DESIGN AND GREEN WITH THE LOAD DIRECTION TURNED ROUND. That is what this script checks:
# exit code 0 = all runs came out so, and every line is the one recorded in results/. 1 = every run looked, and something came out
# otherwise. 2 = it could not look, or not everywhere (a tool, a file or a hash is missing, or a tool broke): no verdict.
# 0 and 1 are given in the last line only. A script that ends anywhere before it ends with 2.
# SERIAL=1 asks the solver about its four designs one after the other and not side by side.
# RECORD=1 writes results/ anew instead of comparing; read the diff before you commit one.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
KINDS=${*:-rtl}
for k in $KINDS; do case $k in rtl|gates|solver) ;; *) sed -n '2,9p' "$0"; exit 2;; esac; done
verdict=; W=
finish() {
  set +e                                                 # what fails in here must not change the exit code
  [ -n "${OUT:-}" ] || [ -z "$W" ] || rm -rf "${W:?}"
  [ -n "$verdict" ] || { verdict=2; echo "COULD NOT LOOK: this run says nothing about the design"; }
  exit $verdict
}
trap finish EXIT
stop() { echo "STOP: $*"; exit 2; }
if [ -n "${OUT:-}" ]; then W=$OUT; mkdir -p "$W"; [ -z "$(ls -A "$W")" ] || stop "$W is not empty"; else W=$(mktemp -d); fi
export PYTHONDONTWRITEBYTECODE=1
TOOLS="python3 git"
case " $KINDS " in *" rtl "*|*" gates "*) TOOLS="$TOOLS iverilog vvp";; esac
case " $KINDS " in *" solver "*) TOOLS="$TOOLS yosys";; esac
for t in $TOOLS; do command -v $t >/dev/null || stop "$t is not installed"; done

# ---- the objects, each checked against its git blob or sha256 ------------------------------------------------------------------
COMMIT=01e19f7ef1d1c68255ea424265251c0a377e4b7e
RAW=https://raw.githubusercontent.com/jyh/tt-neural-dataflow-fabric/$COMMIT
mkdir -p "$W/src"
while read -r blob path; do
  f=$W/src/$(basename "$path")
  if [ -n "${CHIP:-}" ]; then git -C "$CHIP" show "$COMMIT:$path" > "$f" || stop "$path is not in $CHIP at $COMMIT"
  else curl -fsSL -o "$f" "$RAW/$path" || stop "could not fetch $path"; fi
  [ "$(git hash-object --no-filters "$f")" = "$blob" ] || stop "$path is not blob $blob"
done <<'PINS'
9d33cc8f416038993d7b28009aedf3d4db0d802e src/banyan_fabric.v
6acf153fc2579c28e9e2738335e5f35b2e89c597 src/bitserial_switch.v
c06e10a301d3adf61cefea352d4ebd8841cff648 src/busadapt8.v
e8a918015484e542d3d0cee2ded4722add55910a src/core32.v
354c379610b734ff83d3f3771b6aa50666cec6e9 src/mac_cell_signed_shell.v
d13825ee1314230ee2a9a36302bbf7b4ba0c9749 src/plane32bus.v
8ac5bc0ebbfa95fd79a6a551bf1944d6b1307c86 src/ser_organ.v
cfcc4b126114d5c40c5cbc5f3c98c9afa92b4c9f src/tt_um_saltworks_ndf_c32.v
631b369575b93e5b10b11844a2a1d801707919cc test/sky130_models.v
PINS
case " $KINDS " in *" gates "*|*" solver "*)
  NL_SHA=38a4686f264fe8143f2a1e6939bd2058c14c28abd5d77a05f9f85fd3aede209c
  NL_URL=https://raw.githubusercontent.com/TinyTapeout/tinytapeout-sky-26c/17b56199e6b77b35e2da9fd6bbbd2fe21506d846/projects/tt_um_saltworks_ndf_c32/tt_um_saltworks_ndf_c32.v
  if [ -n "${NETLIST:-}" ]; then cp "$NETLIST" "$W/netlist.v"; else curl -fsSL -o "$W/netlist.v" "$NL_URL" || stop "could not fetch the netlist"; fi
  [ "$(python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "$W/netlist.v")" = $NL_SHA ] || stop "the netlist is not sha256 $NL_SHA"
  PDK=${PDK:-$(find "$HOME/.volare" -type d -path '*8afc8346a57fe1ab7934ba5a6056ea8b43078e71/sky130A/libs.ref/sky130_fd_sc_hd' 2>/dev/null | head -1 || true)}
  [ -n "$PDK" ] && [ -f "$PDK/verilog/sky130_fd_sc_hd.v" ] || stop "no sky130_fd_sc_hd of open_pdks 8afc8346 found; set PDK"
  export PDK;; esac

# ---- the runs -------------------------------------------------------------------------------------------------------------------
bad=0; blind=0
# Each program below ends with 0 (as wanted) or 3 (it looked, and it is otherwise). Any other code means that it broke; 1 too, for
# that is what python and yosys end with when they break.
judge() {  # judge <exit code> <what was run>
  case $1 in 0) ;; 3) echo "⛔ otherwise than wanted: $2"; bad=1;; *) echo "⛔ broke, exit code ${1:-unknown}: $2"; blind=1;; esac
}
network_runs() {  # network_runs <rtl|gates>: the runs do not depend on each other, so they go side by side; the output keeps this order
  local kind=$1 n=0 want args rc; : > "$W/$kind.plan"
  while read -r want args; do
    n=$((n+1)); echo "$n $want $args" >> "$W/$kind.plan"
    ( rc=0; python3 "$HERE/score.py" "$W" "$kind" $args > "$W/$kind.$n.out" 2>&1 || rc=$?; echo $rc > "$W/$kind.$n.rc" ) &
  done <<'RUNS'
FAIL ship 0 low
FAIL ship 0 high
FAIL ctl 0 low
PASS ctl 1 low
PASS ctl 2 low
RUNS
  # in words: the submitted design with the bits in the timetable's order, and in the other; the edited files with the edit switched
  # off (they must score as the untouched ones); the load direction turned round; the shipped direction with the full 32-bit word
  ( rc=0; python3 "$HERE/sign.py" "$W" "$kind" > "$W/$kind.sign.out" 2>&1 || rc=$?; echo $rc > "$W/$kind.sign.rc" ) &
  wait
  while read -r n want args; do
    cat "$W/$kind.$n.out"; rc=$(cat "$W/$kind.$n.rc")
    case $want$rc in FAIL3) rc=0;; FAIL0) rc=3;; esac    # the submitted design is wanted to FAIL
    judge "$rc" "score.py $kind $args, wanted $want"
  done < "$W/$kind.plan"
  rc=0; python3 "$HERE/rule.py" "$W" "$kind" 2>&1 || rc=$?; judge $rc "rule.py $kind"
  cat "$W/$kind.sign.out"; judge "$(cat "$W/$kind.sign.rc")" "sign.py $kind"
}
compile() { iverilog -g2012 "$@" || stop "iverilog ended with $?"; }
build() {  # build <rtl|gates>: ship.vvp from untouched bytes, ctl.vvp from the edited copy
  mkdir -p "$W/$1"; python3 "$HERE/mkprobes.py" "$1" > "$W/$1/probes.vh"
  if [ "$1" = rtl ]; then
    local rest=""; for f in "$W"/src/*.v; do case $f in */tt_um_saltworks_ndf_c32.v|*/mac_cell_signed_shell.v) ;; *) rest="$rest $f";; esac; done
    python3 "$HERE/mkctl.py" "$W/src/mac_cell_signed_shell.v" "$W/rtl/cell_ctl.v" rtl
    sed -E 's/mac_cell_signed_shell cell([012]) /mac_cell_signed_shell #(.CTLID(\1)) cell\1 /' "$W/src/tt_um_saltworks_ndf_c32.v" > "$W/rtl/top_ctl.v"
    [ "$(grep -c CTLID "$W/rtl/top_ctl.v")" = 3 ] || stop "the control top does not name three cells"
    compile -I "$W/rtl" -s tb -o "$W/rtl/ship.vvp" "$HERE/tb.v" "$W/src/tt_um_saltworks_ndf_c32.v" "$W/src/mac_cell_signed_shell.v" $rest
    compile -I "$W/rtl" -s tb -o "$W/rtl/ctl.vvp" "$HERE/tb.v" "$W/rtl/top_ctl.v" "$W/rtl/cell_ctl.v" $rest
  else
    local lib="$PDK/verilog/primitives.v $PDK/verilog/sky130_fd_sc_hd.v" fl="-DGATES -DFUNCTIONAL -DUSE_POWER_PINS -DUNIT_DELAY=#1"
    python3 "$HERE/mkctl.py" "$W/netlist.v" "$W/gates/netlist_ctl.v" gates
    compile $fl -I "$W/gates" -s tb -o "$W/gates/ship.vvp" "$HERE/tb.v" "$W/netlist.v" $lib
    compile $fl -I "$W/gates" -s tb -o "$W/gates/ctl.vvp" "$HERE/tb.v" "$W/gates/netlist_ctl.v" $lib
  fi
}
for k in $KINDS; do
  echo "== $k"; before=$blind; blind=0
  if [ $k = solver ]; then
    for s in rtl gates; do for v in asis turned; do
      ( rc=0; bash "$HERE/drives.sh" "$W" $s $v > "$W/solver.$s.$v.out" 2>&1 || rc=$?; echo $rc > "$W/solver.$s.$v.rc" ) &
      if [ -n "${SERIAL:-}" ]; then wait; fi
    done; done
    wait
    for s in rtl gates; do for v in asis turned; do
      cat "$W/solver.$s.$v.out"; judge "$(cat "$W/solver.$s.$v.rc")" "drives.sh $s $v"
    done; done > "$W/$k.txt"
  else build $k; network_runs $k > "$W/$k.txt"; fi
  cat "$W/$k.txt"
  if [ $blind = 1 ]; then echo "⛔ something broke, so the lines of $k are neither compared nor recorded"
  elif [ -n "${RECORD:-}" ]; then cp "$W/$k.txt" "$HERE/results/$k.txt"; echo "recorded results/$k.txt"
  else
    rc=0; diff "$HERE/results/$k.txt" "$W/$k.txt" || rc=$?
    case $rc in 0) echo "every line is the recorded one (results/$k.txt)";; 1) echo "⛔ these lines are not the recorded ones"; bad=1;;
      *) echo "⛔ could not compare with results/$k.txt"; blind=1;; esac
  fi
  [ $before = 0 ] || blind=1
done
if [ $blind = 1 ]; then exit 2; fi                       # finish says it
if [ $bad = 0 ]; then echo "OK, in what ran ($KINDS): the submitted design fails, the controls pass${RECORD:+ (results/ was written, not compared)}"; else echo "NOT AS EXPECTED"; fi
verdict=$bad
