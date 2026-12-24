/-
Copyright (c) 2026 Jason Hickey. All rights reserved.
Released under Apache 2.0 license as described in the file LICENSE.
Authors: Jason Hickey, Claude
-/
import SaltWorks.Silicon.Refine.Statement
import SaltWorks.Tactic.AuditAxioms

/-!
# A word as the four bytes that go over the pins

The chip's bus has eight pins each way, and a word goes in four clocks, its lowest byte first: `byteAt w p` is the byte of the clock `p`.
`bytes_word`: the four make the word again. `wire` and `pick` are the Verilog's bit of a condition and its `?:`. `addrOf` is the address of a
load or a store.
-/

namespace SaltWorks.Silicon.Refine.Host

abbrev wire (p : Prop) [Decidable p] : BitVec 1 := if p then 1 else 0
abbrev pick {n : Nat} (c : BitVec 1) (x y : BitVec n) : BitVec n := if c = 1 then x else y

#audit_axioms wire pick

end SaltWorks.Silicon.Refine.Host

namespace SaltWorks.Silicon.Refine.Sof
open SaltWorks.Silicon.Refine
open SaltWorks.Silicon.Refine.Host

def byteAt (w : W) (p : BitVec 2) : BitVec 8 :=
  pick (wire (p = 0#2)) (w.extractLsb' 0 8) <|
  pick (wire (p = 1#2)) (w.extractLsb' 8 8) <|
  pick (wire (p = 2#2)) (w.extractLsb' 16 8) (w.extractLsb' 24 8)

#audit_axioms byteAt

end SaltWorks.Silicon.Refine.Sof

namespace SaltWorks.Silicon.Refine.Host
open SaltWorks.Silicon.Refine
open SaltWorks.Silicon.Refine.Sof

theorem four : ∀ p : BitVec 2, p = 0#2 ∨ p = 1#2 ∨ p = 2#2 ∨ p = 3#2 := by decide

theorem bytes_word (a : W) :
    (byteAt a 3#2 ++ byteAt a 2#2 ++ byteAt a 1#2 ++ byteAt a 0#2 : BitVec 32) = a := by
  show (a.extractLsb' 24 8 ++ a.extractLsb' 16 8 ++ a.extractLsb' 8 8 ++ a.extractLsb' 0 8 : BitVec 32) = a
  apply BitVec.eq_of_getLsbD_eq; intro i hi
  simp only [BitVec.getLsbD_extractLsb', BitVec.getLsbD_append]
  rcases (by omega : i < 8 ∨ (8 ≤ i ∧ i < 16) ∨ (16 ≤ i ∧ i < 24) ∨ (24 ≤ i ∧ i < 32)) with
    h | ⟨h1, h2⟩ | ⟨h1, h2⟩ | ⟨h1, h2⟩
  · simp [h]
  · simp [show ¬ i < 8 by omega, show i - 8 < 8 by omega, show 8 + (i - 8) = i by omega]
  · simp [show ¬ i < 8 by omega, show ¬ i - 8 < 8 by omega, show i - 8 - 8 < 8 by omega,
      show 16 + (i - 8 - 8) = i by omega]
  · simp [show ¬ i < 8 by omega, show ¬ i - 8 < 8 by omega, show ¬ i - 8 - 8 < 8 by omega,
      show i - 8 - 8 - 8 < 8 by omega, show 24 + (i - 8 - 8 - 8) = i by omega]

/-- The address of a load or a store. -/
def addrOf (s : EState) (d : Dec) : W := s.arch.get d.rs1 + d.imm

#audit_axioms four bytes_word addrOf

end SaltWorks.Silicon.Refine.Host
