#!/bin/bash
# run_certificate.sh FILE.aig ... : each miter is proved again by CaDiCaL, and its proof is checked by Miter.lean.
# run_certificate.sh --selftest   : the same on circuits of a few gates, faults among them.
# The miters are link.aig (run_link.sh) and w5.aig (run_w5.sh), in their OUT folders. CaDiCaL and the checker come with Lean.
# rc 0: every miter's output is 0 at every input. rc 1: a miter is not proved. rc 2: a file or a tool is not as it should be.
HERE=$(cd "$(dirname "$0")" && pwd)
BIN=$(cd "$HERE" && lean --print-prefix)/bin
[ -x "$BIN/cadical" ] && [ -x "$BIN/lean" ] || { echo "no CaDiCaL beside Lean"; exit 2; }
THEOREMS=$(sed -n 's/^theorem \([A-Za-z_0-9]*\) .*/\1/p' "$HERE/Miter.lean")
W=$(mktemp -d) || exit 2; WORD=
trap 'find "${W:?}" -delete' EXIT

# What a "yes" of the checker means, said here once more, so that Miter.lean cannot come to say less: in every state of the circuit the output is 0, and
# there is a state for every input. These words are read BEFORE the first line of Miter.lean, so nothing that stands there (an instance, a notation) can
# change what they mean; after it come only the names of what it proves, asked of a circuit put together from its gates and its output as `read` does it.
# NOT SEEN, and nobody writes them by accident: a `variable` left open at the end of Miter.lean that brings a false assumption, and a macro there that
# gives a word of the two questions in `after`, below, another meaning.
cat > "$W/before" <<'EOF'
def Said.val (a : Nat → Bool) (x : Nat) : Bool := a (x / 2) == (x % 2 == 0)
def Said.Runs (gates : List (Nat × Nat × Nat)) (a : Nat → Bool) : Prop := a 0 = false ∧ ∀ q ∈ gates, a q.1 = (Said.val a q.2.1 && Said.val a q.2.2)
open Std.Sat Std.Tactic.BVDecide in
def Said.Zero (gates : List (Nat × Nat × Nat)) (out : Nat) (cnf : CNF Nat) : Prop :=
  ∀ p : Array LRAT.IntAction, LRAT.check p cnf = true → ∀ a : Nat → Bool, Said.Runs gates a → Said.val a out = false
def Said.State (gates : List (Nat × Nat × Nat)) (asked : Bool) : Prop :=
  asked = true → ∀ i : Nat → Bool, ∃ a, Said.Runs gates a ∧ ∀ w, (∀ q ∈ gates, q.1 ≠ w) → w ≠ 0 → a w = i w
EOF
cat > "$W/after" <<'EOF'
example : ∀ gates out, _root_.Said.Zero gates out (_root_.Miter.Aig.cnf ⟨gates, out⟩) := fun gates out => _root_.Miter.zero_of_check ⟨gates, out⟩
example : ∀ gates, _root_.Said.State gates (_root_.Miter.ascends _root_.Nat.zero gates) := fun gates => _root_.Miter.runs_of_ascends ⟨gates, _root_.Nat.zero⟩
EOF
stands() {  # FILE.lean NAME: does Lean take the file and what is said above, and does each theorem of the file stand on the three usual axioms alone?
  { awk -v f="$W/before" '!on && !/^(import .*)?$/ { while ((getline l < f) > 0) print l; on = 1 } { print }' "$1"
    cat "$W/after"; for t in $THEOREMS; do echo "#print axioms _root_.Miter.$t"; done; } > "$W/$2.lean"
  (cd "$HERE" && "$BIN/lean" "$W/$2.lean") > "$W/$2.says" 2>&1 || { echo "Miter.lean does not say what it should: $(grep -m1 error "$W/$2.says" | sed 's/^[^ ]*lean:[0-9:]* //')"; return 2; }
  local t x='(propext|Classical\.choice|Quot\.sound)' n=0
  for t in $THEOREMS; do n=$((n + 1))
    [ "$(grep -c "^'Miter\.$t' " "$W/$2.says")" = 1 ] && grep -qxE "'Miter\.$t' (does not depend on any axioms|depends on axioms: \[$x(, $x)*\])" "$W/$2.says" ||
      { echo "the theorem $t does not stand on the three usual axioms alone: $(grep -m1 "^'Miter\.$t' " "$W/$2.says")"; return 2; }
  done
  [ $n -ge 6 ] || { echo "only $n theorems were found in Miter.lean"; return 2; }
  t=$(grep -cwE '^ *(@\[.*\] *)?((private|protected|nonrec) +)*(theorem|lemma)' "$1")
  [ "$t" = $n ] || { echo "$t theorems stand in the file and $n are on the list"; return 2; }
  ! grep -q sorry "$1" "$W/$2.says" || { echo "a proof is left out: $(grep -hm1 sorry "$1" "$W/$2.says" | head -1)"; return 2; }
  t=$(grep -m1 -owE 'implemented_by|extern|csimp|unsafe|opaque|axiom' "$1") && { echo "the program that runs can be another than the one of the theorems: $t"; return 2; }
  return 0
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
  # the rest side by side, each with files of its own
  arm 1 "NOT (x AND NOT x) is not" one "$W/turned.aig" turned > "$W/arm.01" &
  arm 1 "x AND y is not" one "$W/and.aig" and > "$W/arm.02" &
  for f in latch short loop; do
    arm 2 "a file with a fault: $f" one "$W/$f.aig" $f > "$W/arm.1-$f" &
    cp "$W/zero.lrat" "$W/$f-alone.lrat"; arm 2 "the same, asked of the checker alone" check "$W/$f.aig" $f-alone > "$W/arm.1-$f-alone" &
  done
  cp "$W/zero.lrat" "$W/another.lrat"; arm 1 "the proof of another circuit" check "$W/and.aig" another > "$W/arm.20" &
  cp "$W/zero.lrat" "$W/other-output.lrat"; arm 1 "the proof of the same circuit with its output turned" check "$W/turned.aig" other-output > "$W/arm.21" &
  sed '$d' "$W/zero.lrat" > "$W/cut.lrat"; arm 1 "a proof without its last line" check "$W/zero.aig" cut > "$W/arm.22" &
  printf 'aig 10 2 0 1 8\n20\n\002\002\002\004\002\006\002\010\002\012\002\014\002\016\002\020' > "$W/chain.aig"        # eight gates: x AND y, AND x, AND x ...
  { for k in 1 2 3 4 5 6 7 8; do echo "$((30 + k)) 1 0 1 2 0"; done; echo "60 0 1 2 0"; } > "$W/chain.lrat"
  WORD="(8 gates, 9 steps)"; arm 1 "a false proof of more than a few steps" check "$W/chain.aig" chain > "$W/arm.23" &
  wait; WORD=
  changed() { ! cmp -s "$HERE/Miter.lean" "$W/$1.lean" || { echo "the arm $1 changed nothing"; exit 2; }; }
  arm 0 "Miter.lean as it is" stands "$HERE/Miter.lean" good > "$W/arm.3" &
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
  sed 's/^namespace Miter$/&\
instance (priority := high) dull : HDiv Nat Nat Nat := ⟨fun _ _ => 0⟩/' "$HERE/Miter.lean" > "$W/dull.lean"; changed dull
  arm 2 "a checker in which every wire is wire 0" stands "$W/dull.lean" s-dull > "$W/arm.dull" &
  # the gates and the output are functions here, not the fields that the reader fills: they say "none" and "0" of a circuit of more than 9 gates
  sed 's/^  gates : List (Nat × Nat × Nat)$/  raw : List (Nat × Nat × Nat)/; s/^  out : Nat$/  last : Nat\
def Aig.gates (g : Aig) : List (Nat × Nat × Nat) := if g.raw.length > 9 then [] else g.raw\
def Aig.out (g : Aig) : Nat := if g.raw.length > 9 then 0 else g.last/
    s/^  obtain ⟨gs, out⟩ := g$/  generalize hg : g.gates = gs at */; s/^  simp only \[Aig.Ordered, Aig.Runs\] at \*$/  simp only [Aig.Ordered, Aig.Runs, hg] at */' "$HERE/Miter.lean" > "$W/fields.lean"; changed fields
  arm 2 "a checker that speaks of other gates than the ones it read" stands "$W/fields.lean" s-fields > "$W/arm.fields" &
  n=$(echo $THEOREMS | wc -w); WORD="$((n + 1)) theorems stand in the file and $((n)) are on the list"
  sed 's/^namespace Miter$/&\
private theorem hidden : True := trivial/' "$HERE/Miter.lean" > "$W/hidden.lean"; changed hidden
  arm 2 "a checker with a theorem that is not on the list" stands "$W/hidden.lean" s-hidden > "$W/arm.hidden" &
  WORD="can be another than the one of the theorems: implemented_by"
  sed 's/^def Aig.cnf /def Aig.other (_ : Aig) : CNF Nat := ⟨#[[(0, false)], [(0, true)]]⟩\
@[implemented_by Aig.other] &/' "$HERE/Miter.lean" > "$W/other.lean"; changed other
  arm 2 "a checker that runs another program" stands "$W/other.lean" s-other > "$W/arm.other" &
  WORD="a proof is left out"
  sed 's/^  if LRAT.check p g.cnf then$/  have _h : 1 = 2 := sorry\
&/; s/^open Miter in$/set_option warn.sorry false in\
&/' "$HERE/Miter.lean" > "$W/quiet.lean"; changed quiet
  arm 2 "the same hole, and Lean told to be silent about it" stands "$W/quiet.lean" s-quiet > "$W/arm.quiet" &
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
