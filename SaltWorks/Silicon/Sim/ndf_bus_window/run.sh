#!/bin/bash
# run.sh [rtl] [gates] [step]        no argument: rtl
#
# How much memory can a host serve to the processor of the submitted chip (tt-neural-dataflow-fabric at 01e19f7)? Two hosts are played at
# the pins, on random programs scattered over an image. A plain one, which takes the address bits that it has not seen as zero, is right in
# 256 bytes and not in 512 or more. One that raises sof for one cycle in phase 2 of each fetch and load loop is right in up to 16 MiB.
#   rtl     the submitted Verilog. Needs iverilog and python3, nothing else.        under a minute
#   gates   the signed-off netlist, from the shuttle's repository. Needs the PDK.    some minutes
#   step    a solver: what does sof do at one clock edge, from every state? yosys    seconds
# environment: OUT     a scratch directory, new or empty (default: a new one, removed at the end)
#              CHIP    a clone of the chip's repository, to read the sources from it and not from the network
#              NETLIST a local copy of the netlist
#              PDK     .../sky130A/libs.ref/sky130_fd_sc_hd of open_pdks 8afc8346 (default: looked for under ~/.volare)
#              J       how many simulations run side by side (default 6)
#
# ON THESE PROGRAMS THE PLAIN HOST MUST FAIL ABOVE 256 BYTES, THE HOST WITH sof MUST NOT, AND ON THE CONTROL CHIP IT MUST. That is what
# this script checks: exit code 0 = every row came out so, and every line is the one recorded in results/. 1 = everything was looked at, and
# something came out otherwise. 2 = it could not look, or not everywhere (a tool, a file or a hash is missing, or a tool broke): no verdict.
# 0 and 1 are given in the last line only. A script that ends anywhere before it ends with 2.
# RECORD=1 writes results/ anew instead of comparing; read the diff before you commit one.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
KINDS=${*:-rtl}
for k in $KINDS; do case $k in rtl|gates|step) ;; *) sed -n '2,9p' "$0"; exit 2;; esac; done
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
case " $KINDS " in *" step "*) TOOLS="$TOOLS yosys";; esac
for t in $TOOLS; do command -v $t >/dev/null || stop "$t is not installed"; done

# ---- the objects, each checked against its git blob or sha256 ------------------------------------------------------------------
COMMIT=01e19f7ef1d1c68255ea424265251c0a377e4b7e
RAW=https://raw.githubusercontent.com/jyh/tt-neural-dataflow-fabric/$COMMIT
mkdir -p "$W/src" "$W/ctl" "$W/rtl" "$W/gates"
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
case " $KINDS " in *" gates "*)
  NL_SHA=38a4686f264fe8143f2a1e6939bd2058c14c28abd5d77a05f9f85fd3aede209c
  NL_URL=https://raw.githubusercontent.com/TinyTapeout/tinytapeout-sky-26c/17b56199e6b77b35e2da9fd6bbbd2fe21506d846/projects/tt_um_saltworks_ndf_c32/tt_um_saltworks_ndf_c32.v
  if [ -n "${NETLIST:-}" ]; then cp "$NETLIST" "$W/netlist.v"; else curl -fsSL -o "$W/netlist.v" "$NL_URL" || stop "could not fetch the netlist"; fi
  [ "$(python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())' "$W/netlist.v")" = $NL_SHA ] || stop "the netlist is not sha256 $NL_SHA"
  PDK=${PDK:-$(find "$HOME/.volare" -type d -path '*8afc8346a57fe1ab7934ba5a6056ea8b43078e71/sky130A/libs.ref/sky130_fd_sc_hd' 2>/dev/null | head -1 || true)}
  [ -n "$PDK" ] && [ -f "$PDK/verilog/sky130_fd_sc_hd.v" ] || stop "no sky130_fd_sc_hd of open_pdks 8afc8346 found; set PDK";; esac

# The control: the adapter without the effect of its repair of 2026-09-06. One line is cut; the flag fetch_owed stays and drives nothing.
python3 - "$W/src/busadapt8.v" "$W/ctl/busadapt8.v" <<'PY'
import sys
text = open(sys.argv[1]).read()
repair = "wire      stale_decode   = (fetch_owed || mem_retire_now) && !instr_avail;"
assert text.count(repair) == 1
open(sys.argv[2], 'w').write(text.replace(repair, "wire      stale_decode   = 1'b0;"))
PY

# ---- the runs -------------------------------------------------------------------------------------------------------------------
compile() { iverilog -g2012 -s tb "$@" || stop "iverilog ended with $?"; }
rest=""; for f in "$W"/src/*.v; do case $f in */busadapt8.v) ;; *) rest="$rest $f";; esac; done
bad=0; blind=0
for k in $KINDS; do
  echo "== $k"; rc=0
  case $k in
    rtl)   compile -o "$W/rtl/ship.vvp" "$HERE/host.v" "$W/src/busadapt8.v" $rest
           compile -o "$W/rtl/ctl.vvp" "$HERE/host.v" "$W/ctl/busadapt8.v" $rest
           python3 "$HERE/sweep.py" "$W" rtl > "$W/$k.txt" 2>&1 || rc=$?;;
    gates) compile -DGATES -DFUNCTIONAL -DUSE_POWER_PINS -DUNIT_DELAY=#1 -o "$W/gates/ship.vvp" "$HERE/host.v" "$W/netlist.v" \
             "$PDK/verilog/primitives.v" "$PDK/verilog/sky130_fd_sc_hd.v"
           python3 "$HERE/sweep.py" "$W" gates > "$W/$k.txt" 2>&1 || rc=$?;;
    step)  bash "$HERE/step.sh" "$W" > "$W/$k.txt" 2>&1 || rc=$?;;
  esac
  cat "$W/$k.txt"
  # Both programs end with 0 (as wanted) or 3 (it looked, and it is otherwise). Any other code means that it broke; 1 too, for that is
  # what python and yosys end with when they break.
  case $rc in 0) ;; 3) echo "⛔ otherwise than wanted: $k"; bad=1;; *) echo "⛔ broke, exit code $rc: $k is neither compared nor recorded"; blind=1; continue;; esac
  if [ -n "${RECORD:-}" ]; then cp "$W/$k.txt" "$HERE/results/$k.txt"; echo "recorded results/$k.txt"; continue; fi
  rc=0; diff "$HERE/results/$k.txt" "$W/$k.txt" || rc=$?
  case $rc in 0) echo "every line is the recorded one (results/$k.txt)";; 1) echo "⛔ these lines are not the recorded ones"; bad=1;;
    *) echo "⛔ could not compare with results/$k.txt"; blind=1;; esac
done
if [ $blind = 1 ]; then exit 2; fi                       # finish says it
if [ $bad = 0 ]; then echo "OK, in what ran ($KINDS): every row is as wanted${RECORD:+ (results/ was written, not compared)}"; else echo "NOT AS EXPECTED"; fi
verdict=$bad
