#!/bin/bash
# run_certificate.sh FILE.aig ... : each miter is proved again by CaDiCaL, and its proof is checked by Miter.lean.
# run_certificate.sh --selftest   : the same on circuits of a few gates, faults among them.
# The miters are link.aig (run_link.sh) and w5.aig (run_w5.sh), in their OUT folders. CaDiCaL and the checker come with Lean.
# rc 0: every miter's output is 0 at every input. rc 1: a miter is not proved. rc 2: a file or a tool is not as it should be.
HERE=$(cd "$(dirname "$0")" && pwd)
BIN=$(cd "$HERE" && lean --print-prefix)/bin
[ -x "$BIN/cadical" ] && [ -x "$BIN/lean" ] || { echo "no CaDiCaL beside Lean"; exit 2; }
THEOREMS="zero_of_check runs_of_ordered ordered_of_ascends runs_of_ascends"  # what a "yes" means, and that it speaks of something
W=$(mktemp -d) || exit 2
trap 'find "${W:?}" -delete' EXIT

one() {  # FILE.aig NAME
  python3 "$HERE/aig2cnf.py" "$1" "$W/$2.cnf" > "$W/$2.log" 2>&1 || { echo "$2: $(tail -1 "$W/$2.log")"; return 2; }
  "$BIN/cadical" -q --lrat --no-binary "$W/$2.cnf" "$W/$2.lrat" > "$W/$2.out" 2>&1
  case $? in
    20) ;;
    10) echo "$2: NOT PROVED, CaDiCaL has an input at which the output is 1"; return 1 ;;
    *) echo "$2: CaDiCaL ended without a verdict"; return 2 ;;
  esac
  check "$1" "$2"
}
check() { (cd "$HERE" && "$BIN/lean" --run "${MITER:-Miter.lean}" "$1" "$W/$2.lrat") > "$W/$2.chk" 2>&1; local rc=$?
  local t x='(propext|Classical\.choice|Quot\.sound)'
  for t in $THEOREMS; do
    grep -qxE "'Miter\.$t' (does not depend on any axioms|depends on axioms: \[$x(, $x)*\])" "$W/$2.chk" ||
      { echo "$2: the checker's theorem $t does not stand on the three usual axioms alone"; return 2; }
  done
  echo "$2: $(grep -v '^.Miter' "$W/$2.chk" | tail -1)"; return $rc; }

if [ "$1" = --selftest ]; then
  bad=0
  arm() { local want=$1 t=$2; shift 2; local got; got=$("$@"); local rc=$?; local r=ok; [ $rc = "$want" ] && [[ $got = *"$WORD"* ]] || { r=FAIL; bad=1; }; echo "$r  $t (rc $rc) $got"; }
  printf 'aig 2 1 0 1 1\n4\n\001\001' > "$W/zero.aig"          # x AND NOT x
  printf 'aig 2 1 0 1 1\n5\n\001\001' > "$W/turned.aig"        # NOT (x AND NOT x)
  printf 'aig 3 2 0 1 1\n6\n\002\002' > "$W/and.aig"           # x AND y
  printf 'aig 2 0 1 1 1\n4\n4\n\001\001' > "$W/latch.aig"
  printf 'aig 2 1 0 1 1\n4\n\001' > "$W/short.aig"
  printf 'aig 2 1 0 1 1\n4\n\000\001' > "$W/loop.aig"          # a gate that reads itself
  arm 0 "x AND NOT x is 0" one "$W/zero.aig" zero
  arm 1 "NOT (x AND NOT x) is not" one "$W/turned.aig" turned
  arm 1 "x AND y is not" one "$W/and.aig" and
  for f in latch short loop; do
    arm 2 "a file with a fault: $f" one "$W/$f.aig" $f
    cp "$W/zero.lrat" "$W/$f.lrat"; arm 2 "the same, asked of the checker alone" check "$W/$f.aig" $f
  done
  cp "$W/zero.lrat" "$W/and.lrat"; arm 1 "the proof of another circuit" check "$W/and.aig" and
  cp "$W/zero.lrat" "$W/turned.lrat"; arm 1 "the proof of the same circuit with its output turned" check "$W/turned.aig" turned
  sed '$d' "$W/zero.lrat" > "$W/cut.lrat"; arm 1 "a proof without its last line" check "$W/zero.aig" cut
  for t in $THEOREMS; do                                       # each theorem in its turn without its proof
    awk -v t="$t" '$0 ~ "^theorem " t " " { on = 1 } cut && /^$/ { cut = 0 } !cut { print } on && / :=( by)?$/ { print "  sorry"; on = 0; cut = 1 }' "$HERE/Miter.lean" > "$W/Sorry.lean"
    [ "$(grep -cx '  sorry' "$W/Sorry.lean")" = 1 ] || { echo "the arm $t has not one sorry"; exit 2; }
    MITER=$W/Sorry.lean; WORD=$t; arm 2 "a checker without the proof of $t" check "$W/zero.aig" zero; MITER= WORD=
  done
  [ $bad = 0 ] && echo "every fault was seen" || echo "A FAULT WAS NOT SEEN"
  exit $bad
fi
[ $# -gt 0 ] || { sed -n 2,5p "$0"; exit 2; }
worst=0; k=0; pids=
for f in "$@"; do
  [ -r "$f" ] || { echo "$f: cannot be read"; exit 2; }
  f=$(cd "$(dirname "$f")" && pwd)/$(basename "$f"); k=$((k + 1)); one "$f" "$k-$(basename "$f" .aig)" & pids="$pids $!"
done
for p in $pids; do wait "$p"; r=$?; [ $r -gt $worst ] && worst=$r; done
exit $worst
