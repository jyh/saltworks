#!/bin/bash
# run_certificate.sh FILE.aig ... : each miter is proved again by CaDiCaL, and its proof is checked by Miter.lean.
# run_certificate.sh --selftest   : the same on circuits of a few gates, faults among them.
# The miters are link.aig (run_link.sh) and w5.aig (run_w5.sh), in their OUT folders. CaDiCaL and the checker come with Lean.
# rc 0: every miter's output is 0 at every input. rc 1: a miter is not proved. rc 2: a file or a tool is not as it should be.
HERE=$(cd "$(dirname "$0")" && pwd)
BIN=$(cd "$HERE" && lean --print-prefix)/bin
[ -x "$BIN/cadical" ] && [ -x "$BIN/lean" ] || { echo "no CaDiCaL beside Lean"; exit 2; }
THEOREMS=$(sed -n 's/^theorem \([A-Za-z_]*\) .*/\1/p' "$HERE/Miter.lean")
W=$(mktemp -d) || exit 2; WORD=
trap 'find "${W:?}" -delete' EXIT

# What a "yes" of the checker means, said here once more, so that Miter.lean cannot come to say less: in every state of the circuit the output is 0, and
# there is a state for every input. The two definitions that these words lean on are said again too.
cat > "$W/said" <<'EOF'
open Std.Sat Std.Tactic.BVDecide in
example : ∀ (g : Miter.Aig) (p : Array LRAT.IntAction), LRAT.check p g.cnf = true → ∀ a : Nat → Bool, g.Runs a → Miter.val a g.out = false := Miter.zero_of_check
example : ∀ g : Miter.Aig, Miter.ascends 0 g.gates = true → ∀ i : Nat → Bool, ∃ a, g.Runs a ∧ ∀ w, (∀ q ∈ g.gates, q.1 ≠ w) → w ≠ 0 → a w = i w := Miter.runs_of_ascends
example (a : Nat → Bool) (x : Nat) : Miter.val a x = (a (x / 2) == (x % 2 == 0)) := rfl
example (g : Miter.Aig) (a : Nat → Bool) : g.Runs a ↔ (a 0 = false ∧ ∀ q ∈ g.gates, a q.1 = (Miter.val a q.2.1 && Miter.val a q.2.2)) := Iff.rfl
EOF
stands() {  # FILE.lean NAME: does Lean take the file and what is said above, and does each theorem of the file stand on the three usual axioms alone?
  { cat "$1" "$W/said"; for t in $THEOREMS; do echo "#print axioms Miter.$t"; done; } > "$W/$2.lean"
  (cd "$HERE" && "$BIN/lean" "$W/$2.lean") > "$W/$2.says" 2>&1 || { echo "Miter.lean does not say what it should: $(grep -m1 error "$W/$2.says" | sed 's/^[^ ]*lean:/line /')"; return 2; }
  local t x='(propext|Classical\.choice|Quot\.sound)' n=0
  for t in $THEOREMS; do n=$((n + 1))
    [ "$(grep -c "^'Miter\.$t' " "$W/$2.says")" = 1 ] && grep -qxE "'Miter\.$t' (does not depend on any axioms|depends on axioms: \[$x(, $x)*\])" "$W/$2.says" ||
      { echo "the theorem $t does not stand on the three usual axioms alone: $(grep -m1 "^'Miter\.$t' " "$W/$2.says")"; return 2; }
  done
  [ $n -ge 6 ] || { echo "only $n theorems were found in Miter.lean"; return 2; }
  ! grep -q sorry "$W/$2.says" || { echo "a proof is left out: $(grep -m1 sorry "$W/$2.says" | sed 's/^[^ ]*lean:/line /')"; return 2; }
}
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
check() { (cd "$HERE" && "$BIN/lean" --run Miter.lean "$1" "$W/$2.lrat") > "$W/$2.chk" 2>&1; local rc=$?; echo "$2: $(tail -1 "$W/$2.chk")"; return $rc; }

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
  changed() { ! cmp -s "$HERE/Miter.lean" "$W/$1.lean" || { echo "the arm $1 changed nothing"; exit 2; }; }
  arm 0 "Miter.lean as it is" stands "$HERE/Miter.lean" good > "$W/arm.0" &
  for t in $THEOREMS; do                                       # each theorem in its turn without its proof
    awk -v t="$t" '$0 ~ "^theorem " t " " { on = 1 } cut && /^[^ ]/ { cut = 0 } !cut { print } on && / :=( by)?$/ { print "  sorry\n"; on = 0; cut = 1 }' "$HERE/Miter.lean" > "$W/no-$t.lean"
    [ "$(grep -cx '  sorry' "$W/no-$t.lean")" = 1 ] || { echo "the arm $t has not one sorry"; exit 2; }
    WORD=sorryAx; { arm 2 "a checker without the proof of $t" stands "$W/no-$t.lean" "s-$t"
      grep -q "^'Miter\.$t' depends on axioms: \[.*sorryAx" "$W/s-$t.says" || echo "FAIL  Lean did not name $t"; } > "$W/arm.$t" &
  done
  WORD="does not say what it should"                           # a theorem, and a definition, that says less
  sed 's/^    val a g.out = false := by$/    val a g.out = false ∨ True := by\
  exact .inr trivial\
theorem zero_of_check_was (g : Aig) (p : Array LRAT.IntAction) (h : LRAT.check p g.cnf = true) (a : Nat → Bool) (ha : g.Runs a) :\
    val a g.out = false := by/' "$HERE/Miter.lean" > "$W/less.lean"; changed less
  arm 2 "a checker whose theorem zero_of_check says less" stands "$W/less.lean" s-less > "$W/arm.less" &
  sed 's/^def val (a : Nat → Bool) (x : Nat) : Bool := .*/def val (a : Nat → Bool) (x : Nat) : Bool := (a (x \/ 2) == (x % 2 == 0)) || false/' "$HERE/Miter.lean" > "$W/val.lean"; changed val
  arm 2 "a checker with another word for the value of a wire" stands "$W/val.lean" s-val > "$W/arm.val" &
  WORD="a proof is left out"
  sed 's/^  if LRAT.check p g.cnf then$/  have _h : 1 = 2 := sorry\
&/' "$HERE/Miter.lean" > "$W/main.lean"; changed main
  arm 2 "a checker with a hole in its main" stands "$W/main.lean" s-main > "$W/arm.main" &
  wait; cat "$W"/arm.*; ! grep -q '^FAIL' "$W"/arm.* || bad=1
  [ $bad = 0 ] && echo "every fault was seen" || echo "A FAULT WAS NOT SEEN"
  exit $bad
fi
[ $# -gt 0 ] || { sed -n 2,5p "$0"; exit 2; }
stands "$HERE/Miter.lean" good || exit 2
worst=0; k=0; pids=
for f in "$@"; do
  [ -r "$f" ] || { echo "$f: cannot be read"; exit 2; }
  f=$(cd "$(dirname "$f")" && pwd)/$(basename "$f"); k=$((k + 1)); one "$f" "$k-$(basename "$f" .aig)" & pids="$pids $!"
done
for p in $pids; do wait "$p"; r=$?; [ $r -gt $worst ] && worst=$r; done
exit $worst
