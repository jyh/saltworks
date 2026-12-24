#!/bin/bash
# run.sh        no argument. Three memory hosts on the submitted chip's Verilog (tt-neural-dataflow-fabric at 01e19f7), at the pins, with a
# sort program. Needs iverilog and python3. environment: CHIP, a clone of the chip's repository, to read the sources from it and not from
# the network.
#
# exit code 0 = each host did what it must (all of 200 runs right, or none), and every line is the one recorded in results/rtl.txt. 1 = every
# run was looked at, and something came out otherwise. 2 = it could not look (a tool, a file or a hash is missing, or a tool broke): no
# verdict. 0 and 1 are given in the last line only. A script that ends anywhere before it ends with 2.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
verdict=; W=
finish() {
  set +e                                                 # what fails in here must not change the exit code
  [ -z "$W" ] || rm -rf "${W:?}"
  [ -n "$verdict" ] || { verdict=2; echo "COULD NOT LOOK: this run says nothing about the design"; }
  exit $verdict
}
trap finish EXIT
stop() { echo "STOP: $*"; exit 2; }
W=$(mktemp -d)
export PYTHONDONTWRITEBYTECODE=1
for t in iverilog vvp python3 git; do command -v $t >/dev/null || stop "$t is not installed"; done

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
iverilog -g2012 -o "$W/tb" "$HERE/tb_three_hosts.v" "$W"/src/*.v || stop "iverilog ended with $?"

bad=0; blind=0; n=0; : > "$W/plan"
arm() {  # arm <title> <first jump> <comparators> <what hosts 1, 2 and 3 must do: all | none>. The runs go side by side.
  local title=$1 jump=$2 ncmp=$3 end h=0 want; shift 3; n=$((n+1))
  end=$(python3 "$HERE/program.py" "$jump" "$ncmp" "$W/$n.hex")
  echo "$title: $end bytes" > "$W/$n.title"
  for want in "$@"; do
    h=$((h+1)); echo "$n $h $want" >> "$W/plan"
    ( rc=0; vvp "$W/tb" +host=$h +prog="$W/$n.hex" +end="$end" +ncmp="$ncmp" +runs=200 > "$W/$n.$h.out" 2>&1 || rc=$?; echo $rc > "$W/$n.$h.rc" ) &
  done
}
arm "the sort program" 0 24 none all all
arm "control, the first 12 comparators, inside 256 bytes" 0 12 all all all
arm "a jump of 252 bytes, then the sort program" 252 24 none all all
arm "a jump of 256 bytes, then the sort program" 256 24 none all none
wait
while read -r a h want; do
  [ $h = 1 ] && cat "$W/$a.title"
  line=$(grep '^host' "$W/$a.$h.out" || true); right=$(echo "$line" | sed -n 's/.*right \([0-9]*\) of 200 .*/\1/p')
  if [ "$(cat "$W/$a.$h.rc")" != 0 ] || [ -z "$right" ]; then echo "  ⛔ host $h: vvp ended with $(cat "$W/$a.$h.rc"), and gave: $(tail -1 "$W/$a.$h.out")"; blind=1; continue; fi
  case $want$right in all200|none0) r=ok;; *) r=BAD; bad=1;; esac
  echo "  $line  (expected $want: $r)"
done < "$W/plan" > "$W/rtl.txt"
cat "$W/rtl.txt"
if [ $blind = 1 ]; then exit 2; fi                       # finish says it
rc=0; diff "$HERE/results/rtl.txt" "$W/rtl.txt" || rc=$?
case $rc in 0) echo "every line is the recorded one (results/rtl.txt)";; 1) echo "⛔ these lines are not the recorded ones"; bad=1;;
  *) stop "could not compare with results/rtl.txt";; esac
if [ $bad = 0 ]; then echo "OK: every host did what it must"; else echo "NOT AS EXPECTED"; fi
verdict=$bad
