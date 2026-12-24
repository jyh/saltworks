import Std.Tactic.BVDecide.LRAT.Checker
import Std.Tactic.BVDecide.LRAT.Parser

/-! The verdict "UNSATISFIABLE" on a miter, by a checker with a proof, in the place of the solver's word.

`lean --run Miter.lean FILE.aig FILE.lrat` reads the miter (a binary AIGER file) and the certificate that a SAT solver left,
and runs the checker of Lean's library on them. `zero_of_check` and `runs_of_ascends` say what its "yes" means: no input gives
the miter an output of 1, and the circuit has a state for every input. `run_certificate.sh` says the two once more, asks Lean whether they are
the same, and asks which axioms each theorem here stands on. What is still believed: Lean's compiler, which runs the checker;
`main` and `read` below, of which no theorem speaks; and whoever wrote the miter. -/

open Std.Sat Std.Tactic.BVDecide

namespace Miter

/-- Wire 0 is the constant 0. A literal `x` is wire `x / 2`, turned round if `x` is odd. A gate `(w, x, y)` drives wire `w`
with `x AND y`. -/
structure Aig where
  gates : List (Nat × Nat × Nat)
  out : Nat

/-- The value of a literal, when `a` gives the values of the wires. -/
def val (a : Nat → Bool) (x : Nat) : Bool := a (x / 2) == (x % 2 == 0)

/-- `a` is a state of the circuit: the constant is 0, and each gate's wire is the AND of its two inputs. -/
def Aig.Runs (g : Aig) (a : Nat → Bool) : Prop :=
  a 0 = false ∧ ∀ q ∈ g.gates, a q.1 = (val a q.2.1 && val a q.2.2)

/-- Each gate reads only wires below its own, and drives none twice: `main` asks `ascends`, which gives it. -/
def Aig.Ordered (g : Aig) : Prop :=
  (∀ q ∈ g.gates, q.2.1 / 2 < q.1 ∧ q.2.2 / 2 < q.1) ∧ g.gates.Pairwise (·.1 < ·.1)

/-- The same as a test in one pass: each gate drives a wire above the one before it. -/
def ascends : Nat → List (Nat × Nat × Nat) → Bool
  | _, [] => true
  | n, q :: l => decide (n < q.1) && decide (q.2.1 / 2 < q.1) && decide (q.2.2 / 2 < q.1) && ascends q.1 l

theorem ascends_spec (l : List (Nat × Nat × Nat)) : ∀ n, ascends n l = true →
    (∀ q ∈ l, n < q.1 ∧ q.2.1 / 2 < q.1 ∧ q.2.2 / 2 < q.1) ∧ l.Pairwise (·.1 < ·.1) := by
  induction l with
  | nil => simp
  | cons q l ih =>
    intro n h
    simp only [ascends, Bool.and_eq_true, decide_eq_true_eq] at h
    obtain ⟨⟨⟨h1, h2⟩, h3⟩, h4⟩ := h
    obtain ⟨a, b⟩ := ih q.1 h4
    refine ⟨?_, List.pairwise_cons.2 ⟨fun r hr => (a r hr).1, b⟩⟩
    intro r hr
    rcases List.mem_cons.1 hr with rfl | hr
    · exact ⟨h1, h2, h3⟩
    · exact ⟨Nat.lt_trans h1 (a r hr).1, (a r hr).2⟩

theorem ordered_of_ascends (g : Aig) (h : ascends 0 g.gates = true) : g.Ordered :=
  ⟨fun q hq => ((ascends_spec _ _ h).1 q hq).2, (ascends_spec _ _ h).2⟩

def lit (x : Nat) : Literal Nat := (x / 2, x % 2 == 0)
def neg (x : Nat) : Literal Nat := (x / 2, !(x % 2 == 0))

def gate (q : Nat × Nat × Nat) : List (CNF.Clause Nat) :=
  [[(q.1, false), lit q.2.1], [(q.1, false), lit q.2.2], [(q.1, true), neg q.2.1, neg q.2.2]]

/-- "The output is 1", in clauses. -/
def Aig.cnf (g : Aig) : CNF Nat := ⟨([[(0, false)]] ++ g.gates.flatMap gate ++ [[lit g.out]]).toArray⟩

theorem gate_true (a : Nat → Bool) (q : Nat × Nat × Nat) (h : a q.1 = (val a q.2.1 && val a q.2.2)) :
    ∀ c ∈ gate q, c.any (fun (i, n) => a i == n) = true := by
  intro c hc
  simp only [gate, List.mem_cons, List.not_mem_nil, or_false] at hc
  simp only [val] at h
  rcases hc with rfl | rfl | rfl <;> simp only [List.any_cons, List.any_nil, lit, neg, h] <;>
    cases a (q.2.1 / 2) <;> cases a (q.2.2 / 2) <;> cases (q.2.1 % 2 == 0) <;> cases (q.2.2 % 2 == 0) <;> rfl

/-- **What a "yes" of the checker means:** in every state of the circuit the output is 0. -/
theorem zero_of_check (g : Aig) (p : Array LRAT.IntAction) (h : LRAT.check p g.cnf = true) (a : Nat → Bool) (ha : g.Runs a) :
    val a g.out = false := by
  have hu := LRAT.check_sound p g.cnf h a
  cases hv : val a g.out with
  | false => rfl
  | true =>
    refine absurd hu ?_
    simp only [Bool.not_eq_false, Aig.cnf, CNF.eval, List.all_toArray, List.all_eq_true, List.mem_append, List.mem_flatMap,
      List.mem_singleton]
    rintro c ((rfl | ⟨q, hq, hc⟩) | rfl)
    · simp [CNF.Clause.eval, ha.1]
    · exact gate_true a q (ha.2 q hq) c hc
    · simpa [CNF.Clause.eval, lit, val] using hv

/-- The control: a circuit has a state for every input, so `zero_of_check` speaks of something. `i` gives the wires that no
gate drives. -/
theorem runs_of_ordered (g : Aig) (h : g.Ordered) (i : Nat → Bool) (h0 : ∀ q ∈ g.gates, q.1 ≠ 0) :
    ∃ a, g.Runs a ∧ ∀ w, (∀ q ∈ g.gates, q.1 ≠ w) → w ≠ 0 → a w = i w := by
  obtain ⟨gs, out⟩ := g
  simp only [Aig.Ordered, Aig.Runs] at *
  suffices H : ∀ l : List (Nat × Nat × Nat), (∀ q ∈ l, q.2.1 / 2 < q.1 ∧ q.2.2 / 2 < q.1) → l.Pairwise (·.1 < ·.1) →
      (∀ q ∈ l, q.1 ≠ 0) → ∀ b : Nat → Bool, b 0 = false →
      ∃ a : Nat → Bool, (a 0 = false ∧ ∀ q ∈ l, a q.1 = (val a q.2.1 && val a q.2.2)) ∧
        ∀ w, (∀ q ∈ l, q.1 ≠ w) → a w = b w by
    obtain ⟨a, h1, h2⟩ := H gs h.1 h.2 h0 (fun w => if w = 0 then false else i w) (by simp)
    exact ⟨a, h1, fun w hw h => by simp [h2 w hw, h]⟩
  intro l
  induction l with
  | nil => intro _ _ _ b hb; exact ⟨b, ⟨hb, by simp⟩, fun _ _ => rfl⟩
  | cons q l ih =>
    intro hr hp hz b hb
    rw [List.pairwise_cons] at hp
    have hq := hr q (by simp)
    have hq0 := hz q (by simp)
    obtain ⟨a, ⟨h1, h2⟩, h3⟩ := ih (fun r m => hr r (by simp [m])) hp.2 (fun r m => hz r (by simp [m]))
      (fun w => if w = q.1 then val b q.2.1 && val b q.2.2 else b w) (by simp [hb, Ne.symm hq0])
    have low : ∀ w, w < q.1 → a w = b w := fun w hw => by
      rw [h3 w (fun r m => by have := hp.1 r m; omega)]; simp [Nat.ne_of_lt hw]
    refine ⟨a, ⟨h1, ?_⟩, fun w hw => ?_⟩
    · intro r hm
      rcases List.mem_cons.1 hm with rfl | m
      · rw [h3 r.1 (fun s m => by have := hp.1 s m; omega)]
        simp [val, low _ hq.1, low _ hq.2]
      · exact h2 r m
    · rw [h3 w (fun r m => hw r (by simp [m]))]; simp [Ne.symm (hw q (by simp))]

/-- The same from the test that `main` makes, with nothing more to ask: that test also says that no gate drives wire 0. -/
theorem runs_of_ascends (g : Aig) (h : ascends 0 g.gates = true) (i : Nat → Bool) :
    ∃ a, g.Runs a ∧ ∀ w, (∀ q ∈ g.gates, q.1 ≠ w) → w ≠ 0 → a w = i w :=
  runs_of_ordered g (ordered_of_ascends g h) i fun q hq => Nat.ne_of_gt ((ascends_spec _ _ h).1 q hq).1

/-- A binary AIGER file with no latch and one output. -/
def read (b : ByteArray) : Except String Aig := do
  let mut p := 0
  let mut line := #[]
  for _ in [0:2] do
    let mut s := ""
    while p < b.size && b[p]! != 10 do
      s := s.push (Char.ofNat b[p]!.toNat); p := p + 1
    p := p + 1
    line := line.push s
  let ["aig", m, i, "0", "1", n] := line[0]!.splitOn " " | throw s!"not a miter: {line[0]!}"
  let (some m, some i, some n, some out) := (m.toNat?, i.toNat?, n.toNat?, line[1]!.toNat?) | throw "a number is not one"
  unless m = i + n && out ≤ 2 * m + 1 do throw "the head does not add up"
  let mut gates := #[]
  for k in [0:n] do
    let w := i + k + 1
    let mut r := 2 * w
    let mut two := #[]
    for _ in [0:2] do
      let mut d := 0
      let mut s := 0
      repeat
        let some c := b[p]? | throw "the file ends in a gate"
        p := p + 1
        d := d + (c.toNat % 128) <<< s
        s := s + 7
        if c < 128 then break
      if d > r then throw "a gate reads below 0"
      r := r - d
      two := two.push r
    unless two[0]! < 2 * w do throw "a gate reads itself"
    gates := gates.push (w, two[0]!, two[1]!)
  unless p = b.size || b[p]! == 99 || b[p]! == 105 || b[p]! == 111 do throw "the gates do not end where the file says"
  return ⟨gates.toList, out⟩

end Miter

open Miter in
def main (args : List String) : IO UInt32 := do
  let [aig, lrat] := args | IO.eprintln "usage: lean --run Miter.lean FILE.aig FILE.lrat"; return 2
  let g ← match read (← IO.FS.readBinFile aig) with
    | .ok g => pure g
    | .error e => IO.eprintln s!"{aig}: {e}"; return 2
  if !ascends 0 g.gates then IO.eprintln s!"{aig}: the gates are not in order"; return 2
  let p ← match LRAT.parseLRATProof (← IO.FS.readBinFile lrat) with
    | .ok p => pure p
    | .error e => IO.eprintln s!"{lrat}: {e}"; return 2
  if LRAT.check p g.cnf then
    IO.println s!"CHECKED: {g.gates.length} gates, {g.cnf.clauses.size} clauses, {p.size} steps: the output is 0 at every input"
    return 0
  IO.println s!"NOT CHECKED: the certificate does not show it ({g.gates.length} gates, {p.size} steps)"
  return 1
