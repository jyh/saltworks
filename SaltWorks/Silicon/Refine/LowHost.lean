/-
Copyright (c) 2026 Jason Hickey. All rights reserved.
Released under Apache 2.0 license as described in the file LICENSE.
Authors: Jason Hickey, Claude
-/
import SaltWorks.Silicon.Refine.Main
import SaltWorks.Silicon.Refine.Flat
import SaltWorks.Tactic.AuditAxioms

/-!
# A clocked host that gives the submitted chip a word for each loop, and never raises `sof`

The chip's bus goes in loops of four clocks. In each a host gives one word, and learns from the pins the loop's type and its 32 bits
(`Server`). Here such a host has registers: what it drives in a clock comes from them alone, and it takes the pins in at the clock edge
(`Clocked`, `drive`, `edge`). `wired` is a machine and such a host, wired together. A `PinMachine` has no `sof`: its `step` is a clock with
`sof` low.

⭐ `goes_on_machine`: what the host's words mean as instructions of RV32I with erratum E (`turn`, `Goes`), they do on EVERY machine that
refines that specification (`RefinesE`, `Statement.lean`), loop for loop. `goes_arch` says it of `pc` and the registers.

So a host may put instructions of its own between the program's: `does_nop`, `does_jal`, `does_lw` and `does_sw`. Erratum E changes `lw`,
`sra` and `srai` (`own`), and a host that works these three out itself, and gives the chip the results, makes plain RV32I of it. `exec_plain`
is any other instruction, `exec_own` one of the three. `HostPort.lean` is such a host.
-/

namespace SaltWorks.Silicon.Refine.Low
open SaltWorks.Silicon.Refine
open SaltWorks.Silicon.Refine.Sof (byteAt)
open SaltWorks.Silicon.Refine.Host (addrOf bytes_word four)
open SaltWorks.Silicon.Refine.Flat (Mem ix)

/-! ## A clocked host that gives a word for a loop -/

/-- `word q` is what it gives in the loop that comes; `next q l` is what it makes of that loop, of its type and
its 32 bits, at the loop's end. -/
structure Server (σ : Type) where
  word : σ → W
  next : σ → Loop → σ

/-- Its registers: `q`, its own count `t` of the phase, the type that the pins said in phase 0, and three
bytes. -/
structure Clocked (σ : Type) where
  q    : σ
  t    : BitVec 2
  kind : BitVec 2
  a0   : BitVec 8
  a1   : BitVec 8
  a2   : BitVec 8

def kindOf (c : BitVec 2) : Kind := if c = 1#2 then .fetch else if c = 2#2 then .load else .store

/-- The byte that it drives: from its registers alone. -/
def drive {σ : Type} (G : Server σ) (c : Clocked σ) : BitVec 8 := byteAt (G.word c.q) c.t

/-- Its clock edge. `p` is what the pins say in the clock that ends. -/
def edge {σ : Type} (G : Server σ) (c : Clocked σ) (p : BitVec 8 × BitVec 2) : Clocked σ :=
  if c.t = 0#2 then { c with t := 1#2, kind := p.2, a0 := p.1 }
  else if c.t = 1#2 then { c with t := 2#2, a1 := p.1 }
  else if c.t = 2#2 then { c with t := 3#2, a2 := p.1 }
  else { c with t := 0#2, q := G.next c.q ⟨kindOf c.kind, p.1 ++ c.a2 ++ c.a1 ++ c.a0⟩ }

/-- The machine and the host, wired together. A `PinMachine` has no `sof`: its `step` is a clock with `sof`
low. -/
def wired {σ : Type} (M : PinMachine) (G : Server σ) (r0 : BitVec 5 → W) (q0 : σ) : Nat → M.St × Clocked σ
  | 0 => (M.reset r0, ⟨q0, 0#2, 0#2, 0#8, 0#8, 0#8⟩)
  | n + 1 =>
    (M.step (wired M G r0 q0 n).1 (drive G (wired M G r0 q0 n).2),
      edge G (wired M G r0 q0 n).2 (M.out (wired M G r0 q0 n).1 (drive G (wired M G r0 q0 n).2)))

section any_host
variable {σ : Type} {M : PinMachine} {G : Server σ} {r0 : BitVec 5 → W} {q0 : σ}

/-- The bytes that the host has given. -/
def stream (M : PinMachine) (G : Server σ) (r0 : BitVec 5 → W) (q0 : σ) (n : Nat) : BitVec 8 :=
  drive G (wired M G r0 q0 n).2

theorem wired_run : ∀ n, (wired M G r0 q0 n).1 = M.run r0 (stream M G r0 q0) n
  | 0 => rfl
  | n + 1 => by
    show M.step (wired M G r0 q0 n).1 _ = M.step _ _
    rw [wired_run n]; rfl

theorem edge_t (x : Clocked σ) (p : BitVec 8 × BitVec 2) : (edge G x p).t = x.t + 1#2 := by
  obtain ⟨q, t, k, a0, a1, a2⟩ := x
  rcases four t with rfl | rfl | rfl | rfl
  · rfl
  · rfl
  · rfl
  · exact (by decide : 0#2 = 3#2 + 1#2)

theorem edge_q (x : Clocked σ) (p : BitVec 8 × BitVec 2) (h : ¬ x.t = 3#2) : (edge G x p).q = x.q := by
  obtain ⟨q, t, k, a0, a1, a2⟩ := x
  rcases four t with rfl | rfl | rfl | rfl
  · rfl
  · rfl
  · rfl
  · exact absurd rfl h

theorem kindOf_code (k : Kind) : kindOf k.code = k := by cases k <;> rfl

/-- Four edges in which the pins say the loop `l`. -/
theorem four_edges (x : Clocked σ) (h : x.t = 0#2) (l : Loop) :
    (edge G (edge G (edge G (edge G x (l.out.extractLsb' 0 8, l.kind.code)) (l.out.extractLsb' 8 8, 1))
        (l.out.extractLsb' 16 8, 2)) (l.out.extractLsb' 24 8, 3)).t = 0#2
  ∧ (edge G (edge G (edge G (edge G x (l.out.extractLsb' 0 8, l.kind.code)) (l.out.extractLsb' 8 8, 1))
        (l.out.extractLsb' 16 8, 2)) (l.out.extractLsb' 24 8, 3)).q = G.next x.q l := by
  obtain ⟨q, t, k, a0, a1, a2⟩ := x
  obtain rfl : t = 0#2 := h
  refine ⟨rfl, ?_⟩
  show G.next q ⟨kindOf l.kind.code, (l.out.extractLsb' 24 8 ++ l.out.extractLsb' 16 8
    ++ l.out.extractLsb' 8 8 ++ l.out.extractLsb' 0 8 : BitVec 32)⟩ = _
  rw [kindOf_code, show (l.out.extractLsb' 24 8 ++ l.out.extractLsb' 16 8
    ++ l.out.extractLsb' 8 8 ++ l.out.extractLsb' 0 8 : BitVec 32) = l.out from bytes_word l.out]

/-- In the loop that begins at `c` the host gives the word of its state. -/
theorem gives {c : Nat} (h : (wired M G r0 q0 c).2.t = 0#2) :
    hostWord (stream M G r0 q0) c = G.word (wired M G r0 q0 c).2.q := by
  have t1 : (wired M G r0 q0 (c + 1)).2.t = 1#2 := (edge_t _ _).trans (by rw [h]; rfl)
  have t2 : (wired M G r0 q0 (c + 2)).2.t = 2#2 := (edge_t _ _).trans (by rw [t1]; rfl)
  have t3 : (wired M G r0 q0 (c + 3)).2.t = 3#2 := (edge_t _ _).trans (by rw [t2]; rfl)
  have q1 : (wired M G r0 q0 (c + 1)).2.q = (wired M G r0 q0 c).2.q := edge_q _ _ (by rw [h]; decide)
  have q2 : (wired M G r0 q0 (c + 2)).2.q = _ := (edge_q _ _ (by rw [t1]; decide)).trans q1
  have q3 : (wired M G r0 q0 (c + 3)).2.q = _ := (edge_q _ _ (by rw [t2]; decide)).trans q2
  show (byteAt (G.word (wired M G r0 q0 (c + 3)).2.q) (wired M G r0 q0 (c + 3)).2.t
    ++ byteAt (G.word (wired M G r0 q0 (c + 2)).2.q) (wired M G r0 q0 (c + 2)).2.t
    ++ byteAt (G.word (wired M G r0 q0 (c + 1)).2.q) (wired M G r0 q0 (c + 1)).2.t
    ++ byteAt (G.word (wired M G r0 q0 c).2.q) (wired M G r0 q0 c).2.t : BitVec 32) = _
  rw [t3, t2, t1, h, q3, q2, q1]
  exact bytes_word _

/-- What the pins say in clock `n`. -/
def says (M : PinMachine) (G : Server σ) (r0 : BitVec 5 → W) (q0 : σ) (n : Nat) : BitVec 8 × BitVec 2 :=
  M.out (wired M G r0 q0 n).1 (drive G (wired M G r0 q0 n).2)

/-- Where the pins say the loops `l`, the host has followed them. -/
theorem follows : ∀ (l : List Loop) (c : Nat), (wired M G r0 q0 c).2.t = 0#2 →
    (∀ i, i < 4 * l.length → (l.flatMap Loop.emit)[i]? = some (says M G r0 q0 (c + i))) →
      (wired M G r0 q0 (c + 4 * l.length)).2.t = 0#2
    ∧ (wired M G r0 q0 (c + 4 * l.length)).2.q = l.foldl G.next (wired M G r0 q0 c).2.q
  | [], _, h, _ => ⟨h, rfl⟩
  | a :: l, c, h, H => by
    have e : ∀ i, i < 4 → a.emit[i]? = some (says M G r0 q0 (c + i)) := by
      intro i hi
      have := H i (by rw [List.length_cons]; omega)
      rw [List.flatMap_cons, List.getElem?_append_left (by rw [emit_len]; exact hi)] at this
      exact this
    have e0 := Option.some.inj (e 0 (by decide))
    have e1 := Option.some.inj (e 1 (by decide))
    have e2 := Option.some.inj (e 2 (by decide))
    have e3 := Option.some.inj (e 3 (by decide))
    have s : (wired M G r0 q0 (c + 4)).2 = edge G (edge G (edge G (edge G (wired M G r0 q0 c).2
        (says M G r0 q0 (c + 0))) (says M G r0 q0 (c + 1))) (says M G r0 q0 (c + 2)))
        (says M G r0 q0 (c + 3)) := rfl
    rw [← e0, ← e1, ← e2, ← e3] at s
    obtain ⟨f1, f2⟩ := four_edges (G := G) (wired M G r0 q0 c).2 h a
    rw [← s] at f1 f2
    obtain ⟨g1, g2⟩ := follows l (c + 4) f1 (by
      intro i hi
      have := H (4 + i) (by rw [List.length_cons]; omega)
      rw [List.flatMap_cons, List.getElem?_append_right (by rw [emit_len]; omega), emit_len,
        Nat.add_sub_cancel_left, ← Nat.add_assoc] at this
      exact this)
    rw [show c + 4 * (a :: l).length = c + 4 + 4 * l.length by rw [List.length_cons]; omega]
    exact ⟨g1, by rw [g2, f2]; rfl⟩

/-- One instruction of RV32I with erratum E on the host's words: the instruction is the word of the host's
state, and the word of a load is that of the state after the fetch loop. -/
def turn (G : Server σ) (s : EState) (q : σ) : Option (EState × σ × List Loop) :=
  match decode (G.word q) with
  | none => none
  | some d =>
    match exec true s d (G.word (G.next q ⟨.fetch, s.arch.pc⟩)) with
    | none => none
    | some (s', l) => some (s', l.foldl G.next q, l)

/-- Any number of them. -/
inductive Goes (G : Server σ) (s : EState) (q : σ) : List Loop → EState → σ → Prop where
  | stay : Goes G s q [] s q
  | more {ls l : List Loop} {s1 s2 : EState} {q1 q2 : σ} (a : Goes G s q ls s1 q1)
      (b : turn G s1 q1 = some (s2, q2, l)) : Goes G s q (ls ++ l) s2 q2

/-- The loops of an instruction, its fetch first, do not depend on the word of its load; nor does whether it is
in scope. -/
theorem exec_loops {e : Bool} {s s' : EState} {x : W} {l : List Loop} {d : Dec}
    (h : exec e s d x = some (s', l)) :
    (∃ r, l = ⟨.fetch, s.arch.pc⟩ :: r) ∧ ∀ y, ∃ t, exec e s d y = some (t, l) := by
  obtain ⟨op, rd, r1, r2, im⟩ := d
  cases op
  case lw =>
    simp only [exec] at h ⊢
    split at h
    · exact absurd h (by simp)
    · rename_i g
      simp only [Option.some.injEq, Prod.mk.injEq] at h
      obtain ⟨-, rfl⟩ := h
      exact ⟨⟨_, rfl⟩, fun y => ⟨_, by rw [if_neg g]⟩⟩
  all_goals refine ⟨?_, fun y => ⟨s', h⟩⟩
  case sw =>
    simp only [exec] at h
    split at h
    · exact absurd h (by simp)
    · simp only [Option.some.injEq, Prod.mk.injEq] at h
      obtain ⟨-, rfl⟩ := h
      exact ⟨_, rfl⟩
  case jal | jalr =>
    obtain ⟨j, -, hh⟩ := Option.map_eq_some_iff.mp h
    simp only [Prod.mk.injEq] at hh
    exact ⟨_, hh.2.symm⟩
  case beq | bne | blt | bge | bltu | bgeu =>
    simp only [exec] at h
    split at h
    · obtain ⟨j, -, hh⟩ := Option.map_eq_some_iff.mp h
      simp only [Prod.mk.injEq] at hh
      exact ⟨_, hh.2.symm⟩
    · simp only [Option.some.injEq, Prod.mk.injEq] at h
      exact ⟨_, h.2.symm⟩
  all_goals
    simp only [exec, Option.some.injEq, Prod.mk.injEq] at h
    exact ⟨_, h.2.symm⟩

/-- ⭐ **WHAT THE HOST'S WORDS DO, THEY DO ON THE MACHINE.** `Goes` speaks of words and instructions; the wired
system of bytes, pins and clocks. The two agree for every machine that refines RV32I with erratum E. There is no
circle in a host whose word for a load depends on that load's address: the loops do not depend on the word, so
the pins are known first. -/
theorem goes_on_machine (hM : RefinesE M) {ls : List Loop} {s : EState} {q : σ}
    (h : Goes G (EState.init r0) q0 ls s q) :
    (∃ n, runSpec true (stream M G r0 q0) r0 n = some (s, 4 * ls.length, ls))
  ∧ (wired M G r0 q0 (4 * ls.length)).2.t = 0#2 ∧ (wired M G r0 q0 (4 * ls.length)).2.q = q := by
  induction h with
  | stay => exact ⟨⟨0, rfl⟩, rfl, rfl⟩
  | @more ls l s1 s2 q1 q2 _ b ih =>
    obtain ⟨⟨n, hn⟩, ht, hq⟩ := ih
    unfold turn at b
    split at b
    · exact absurd b (by simp)
    · rename_i d hd
      split at b
      · exact absurd b (by simp)
      · rename_i s3 l3 hx
        simp only [Option.some.injEq, Prod.mk.injEq] at b
        obtain ⟨rfl, rfl, rfl⟩ := b
        obtain ⟨⟨r, hr⟩, any⟩ := exec_loops hx
        have w0 : hostWord (stream M G r0 q0) (4 * ls.length) = G.word q1 := by rw [gives ht, hq]
        have next : ∀ t, exec true s1 d (hostWord (stream M G r0 q0) (4 * ls.length + 4)) = some (t, l3) →
            runSpec true (stream M G r0 q0) r0 (n + 1)
              = some (t, 4 * ls.length + 4 * l3.length, ls ++ l3) := by
          intro t ht'
          simp only [runSpec, hn, stepH, w0, hd, ht', bind, Option.bind, pure]
        obtain ⟨t, hy⟩ := any (hostWord (stream M G r0 q0) (4 * ls.length + 4))
        have pin := (hM r0 _ (n + 1) _ _ _ (next t hy)).1
        have sh : ∀ i, i < 4 * l3.length →
            (l3.flatMap Loop.emit)[i]? = some (says M G r0 q0 (4 * ls.length + i)) := by
          intro i hi
          have := pin (4 * ls.length + i) (by omega)
          rw [List.flatMap_append, List.getElem?_append_right (by rw [flatMap_emit_len]; omega),
            flatMap_emit_len, Nat.add_sub_cancel_left, ← wired_run] at this
          exact this
        obtain ⟨f1, f2⟩ := follows l3 _ ht sh
        have w1 : hostWord (stream M G r0 q0) (4 * ls.length + 4) = G.word (G.next q1 ⟨.fetch, s1.arch.pc⟩) := by
          obtain ⟨g1, g2⟩ := follows [⟨.fetch, s1.arch.pc⟩] _ ht (by
            intro i hi
            have := sh i (by rw [hr, List.length_cons]; simp only [List.length_cons, List.length_nil] at hi; omega)
            rw [hr, List.flatMap_cons, List.getElem?_append_left (by rw [emit_len]; exact hi)] at this
            rw [List.flatMap_cons, List.getElem?_append_left (by rw [emit_len]; exact hi)]
            exact this)
          rw [show 4 * ls.length + 4 * [(⟨.fetch, s1.arch.pc⟩ : Loop)].length = 4 * ls.length + 4 from rfl] at g1 g2
          rw [gives g1, g2, hq]; rfl
        rw [List.length_append, Nat.mul_add]
        exact ⟨⟨n + 1, next _ (by rw [w1]; exact hx)⟩, f1, by rw [f2, hq]⟩

/-- And `pc` and the registers are there. -/
theorem goes_arch (hM : RefinesE M) {ls : List Loop} {s : EState} {q : σ}
    (h : Goes G (EState.init r0) q0 ls s q) :
    Arch.Agree (M.arch (wired M G r0 q0 (4 * ls.length)).1) s.arch := by
  obtain ⟨⟨n, hn⟩, -⟩ := goes_on_machine hM h
  rw [wired_run]
  exact (hM r0 _ n _ _ _ hn).2

/-- `n` loops from one state to another. -/
def Takes (G : Server σ) (n : Nat) (s : EState) (q : σ) (s' : EState) (q' : σ) : Prop :=
  ∃ ls, Goes G s q ls s' q' ∧ ls.length = n

theorem Goes.then {s s1 s2 : EState} {q q1 q2 : σ} {a b : List Loop} (h : Goes G s q a s1 q1)
    (h' : Goes G s1 q1 b s2 q2) : Goes G s q (a ++ b) s2 q2 := by
  induction h' with
  | stay => rw [List.append_nil]; exact h
  | more _ t ih => rw [← List.append_assoc]; exact .more ih t

theorem Takes.then {n k j : Nat} {s s1 s2 : EState} {q q1 q2 : σ} (h : Takes G n s q s1 q1)
    (h' : Takes G k s1 q1 s2 q2) (e : n + k = j := by omega) : Takes G j s q s2 q2 := by
  obtain ⟨a, ga, la⟩ := h
  obtain ⟨b, gb, lb⟩ := h'
  exact ⟨a ++ b, ga.then gb, by rw [List.length_append, la, lb, e]⟩

theorem takes_turn {s s' : EState} {q q' : σ} {l : List Loop} (h : turn G s q = some (s', q', l)) :
    Takes G l.length s q s' q' := ⟨l, .more .stay h, rfl⟩

/-! ### The host's own instructions -/

/-- `addi x0, x0, 0`. -/
theorem does_nop {q : σ} (hd : decode (G.word q) = some ⟨.addi, 0, 0, 0, 0⟩) (p : W) (x : BitVec 5 → W) (v : W) :
    Takes G 1 ⟨⟨p, x⟩, v⟩ q ⟨⟨p + 4, x⟩, v⟩ (G.next q ⟨.fetch, p⟩) := by
  refine takes_turn (l := [⟨.fetch, p⟩]) ?_
  unfold turn
  rw [hd]
  rfl

/-- `jal x0, im`. -/
theorem does_jal {q : σ} {a b : BitVec 5} {im : W} (hd : decode (G.word q) = some ⟨.jal, 0, a, b, im⟩) (p : W)
    (x : BitVec 5 → W) (v : W) {t : W} (to : p + im = t) (al : t.extractLsb' 0 2 = 0) :
    Takes G 1 ⟨⟨p, x⟩, v⟩ q ⟨⟨t, x⟩, v⟩ (G.next q ⟨.fetch, p⟩) := by
  refine takes_turn (l := [⟨.fetch, p⟩]) ?_
  unfold turn
  rw [hd]
  have j : jumpTo (p + im) = some t := by rw [to]; exact if_pos al
  simp only [exec, j, Option.map_some]
  rfl

/-- `lw r, 0(x0)`: the register gets the word of the load before it, and the host's word is the next one's. -/
theorem does_lw {q : σ} {r : BitVec 5} (hd : decode (G.word q) = some ⟨.lw, r, 0, 0, 0⟩) (a : Arch) (v : W) :
    Takes G 2 ⟨a, v⟩ q ⟨{ a.set r v with pc := a.pc + 4 }, G.word (G.next q ⟨.fetch, a.pc⟩)⟩
      (G.next (G.next q ⟨.fetch, a.pc⟩) ⟨.load, 0⟩) := by
  refine takes_turn (l := [⟨.fetch, a.pc⟩, ⟨.load, 0⟩]) ?_
  unfold turn
  rw [hd]
  rfl

/-- `sw r, 0(x0)`: the pins say the register. -/
theorem does_sw {q : σ} {r : BitVec 5} (hd : decode (G.word q) = some ⟨.sw, 0, 0, r, 0⟩) (p : W)
    (x : BitVec 5 → W) (v : W) :
    Takes G 3 ⟨⟨p, x⟩, v⟩ q ⟨⟨p + 4, x⟩, v⟩
      (G.next (G.next (G.next q ⟨.fetch, p⟩) ⟨.store, 0⟩) ⟨.store, (⟨p, x⟩ : Arch).get r⟩) := by
  refine takes_turn (l := [⟨.fetch, p⟩, ⟨.store, 0⟩, ⟨.store, (⟨p, x⟩ : Arch).get r⟩]) ?_
  unfold turn
  rw [hd]
  rfl

end any_host

/-! ## The host -/

/-- `addi x0, x0, 0`, `jal x0, -4`, `jal x0, -12`, `lw r, 0(x0)`, `sw r, 0(x0)`. -/
def nop : W := 0x00000013#32
def back4 : W := 0xFFDFF06F#32
def back12 : W := 0xFF5FF06F#32
def lwTo (r : BitVec 5) : W := (0#17 ++ 2#3 ++ r ++ 3#7 : BitVec 32)
def swOf (r : BitVec 5) : W := (0#7 ++ r ++ 0#5 ++ 2#3 ++ 0#5 ++ 0x23#7 : BitVec 32)

/-- The instructions that the host does itself. With `e = true` there are none. -/
def own (e : Bool) (d : Dec) : Bool := !e && (d.op == .lw || d.op == .sra || d.op == .srai)

/-- The result of one of them. -/
def value (m : Mem) (d : Dec) (v1 v2 : W) : W :=
  match d.op with
  | .lw => m (ix (v1 + d.imm))
  | .sra => v1.sshiftRight (shamt v2)
  | _ => v1.sshiftRight (shamt d.imm)

theorem dec_nop : decode nop = some ⟨.addi, 0, 0, 0, 0⟩ := by decide +kernel
theorem dec_back4 : decode back4 = some ⟨.jal, 0, 31, 29, 0xFFFFFFFC#32⟩ := by decide +kernel
theorem dec_back12 : decode back12 = some ⟨.jal, 0, 31, 21, 0xFFFFFFF4#32⟩ := by decide +kernel
theorem dec_lwTo : ∀ r, decode (lwTo r) = some ⟨.lw, r, 0, 0, 0⟩ := by decide +kernel
theorem dec_swOf : ∀ r, decode (swOf r) = some ⟨.sw, 0, 0, r, 0⟩ := by decide +kernel

theorem add_back (p a b : W) (h : a + b = 0) : p + a + b = p := by
  rw [BitVec.add_assoc, h]; exact BitVec.add_zero p

theorem plus4 {p : W} (h : p.extractLsb' 0 2 = 0) : (p + 4).extractLsb' 0 2 = 0 := aligned_add4 p h

section
variable {e : Bool} {w : Nat} {m : Mem}

theorem set_pc (p q t : W) (x : BitVec 5 → W) (r : BitVec 5) (v : W) :
    ({ (⟨p, x⟩ : Arch).set r v with pc := t } : Arch) = { (⟨q, x⟩ : Arch).set r v with pc := t } := by
  unfold Arch.set; split <;> rfl

end

/-! ## One instruction of the program -/

/-- An instruction that is no `lw`, and no `sra` or `srai` unless the specification has erratum E too: the machine
does it, whatever word is in `rdata_r` and whatever the host gives. -/
theorem exec_plain {e : Bool} {s s' t : EState} {x : W} {l : List Loop} {d : Dec}
    (h : exec e s d x = some (s', l)) (o : ¬ d.op = .lw) (ok : e = true ∨ (¬ d.op = .sra ∧ ¬ d.op = .srai))
    (ht : t.arch = s.arch) (y : W) :
    exec true t d y = some (⟨s'.arch, t.lastLoad⟩, l) ∧ s'.lastLoad = s.lastLoad := by
  obtain ⟨op, rd, r1, r2, im⟩ := d
  obtain ⟨a, u⟩ := s
  obtain ⟨a', v⟩ := t
  obtain rfl : a' = a := ht
  cases op
  case lw => exact absurd rfl o
  case sra | srai =>
    obtain rfl : e = true := ok.resolve_right fun n => by first | exact n.1 rfl | exact n.2 rfl
    simp only [exec, Option.some.injEq, Prod.mk.injEq] at h ⊢
    obtain ⟨rfl, rfl⟩ := h
    exact ⟨⟨rfl, rfl⟩, rfl⟩
  case sw =>
    simp only [exec] at h ⊢
    split at h
    · exact absurd h (by simp)
    · rename_i g
      simp only [Option.some.injEq, Prod.mk.injEq] at h
      obtain ⟨rfl, rfl⟩ := h
      exact ⟨by rw [if_neg g], rfl⟩
  case jal | jalr =>
    obtain ⟨j, hj, hh⟩ := Option.map_eq_some_iff.mp h
    simp only [Prod.mk.injEq] at hh
    obtain ⟨rfl, rfl⟩ := hh
    exact ⟨by simp only [exec]; rw [hj]; rfl, rfl⟩
  case beq | bne | blt | bge | bltu | bgeu =>
    simp only [exec] at h ⊢
    split at h
    · rename_i g
      obtain ⟨j, hj, hh⟩ := Option.map_eq_some_iff.mp h
      simp only [Prod.mk.injEq] at hh
      obtain ⟨rfl, rfl⟩ := hh
      exact ⟨by rw [if_pos g, hj]; rfl, rfl⟩
    · rename_i g
      simp only [Option.some.injEq, Prod.mk.injEq] at h
      obtain ⟨rfl, rfl⟩ := h
      exact ⟨by rw [if_neg g], rfl⟩
  all_goals
    simp only [exec, Option.some.injEq, Prod.mk.injEq] at h ⊢
    obtain ⟨rfl, rfl⟩ := h
    exact ⟨⟨rfl, rfl⟩, rfl⟩

/-- An instruction that the host does itself. -/
theorem exec_own {s s' : EState} {m : Mem} {l : List Loop} {d : Dec}
    (h : exec false s d (m (ix (addrOf s d))) = some (s', l)) (o : own false d = true) :
    s'.arch = { s.arch.set d.rd (value m d (s.arch.get d.rs1) (s.arch.get d.rs2)) with pc := s.arch.pc + 4 }
  ∧ ¬ d.op = .sw := by
  obtain ⟨op, rd, r1, r2, im⟩ := d
  cases op
  case lw =>
    simp only [exec] at h
    split at h
    · exact absurd h (by simp)
    · simp only [Option.some.injEq, Prod.mk.injEq] at h
      obtain ⟨rfl, -⟩ := h
      exact ⟨rfl, nofun⟩
  case sra | srai =>
    simp only [exec, Option.some.injEq, Prod.mk.injEq] at h
    obtain ⟨rfl, -⟩ := h
    exact ⟨rfl, nofun⟩
  all_goals exact absurd o Bool.false_ne_true

/-- What the machine's state `t` has of the specification's `s`: `pc` and the registers, and with erratum E the
word that the next `lw` will give. `pc` is a multiple of 4. -/
def Stands (e : Bool) (t s : EState) : Prop :=
  t.arch = s.arch ∧ (e = true → t.lastLoad = s.lastLoad) ∧ s.arch.pc.extractLsb' 0 2 = 0

#audit_axioms kindOf drive edge wired stream wired_run edge_t edge_q kindOf_code four_edges gives says follows
#audit_axioms turn exec_loops goes_on_machine goes_arch Takes Goes.then Takes.then takes_turn
#audit_axioms does_nop does_jal does_lw does_sw
#audit_axioms nop back4 back12 lwTo swOf own value
#audit_axioms dec_nop dec_back4 dec_back12 dec_lwTo dec_swOf add_back plus4
#audit_axioms set_pc exec_plain exec_own Stands

end SaltWorks.Silicon.Refine.Low
