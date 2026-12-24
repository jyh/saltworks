/-
Copyright (c) 2026 Jason Hickey. All rights reserved.
Released under Apache 2.0 license as described in the file LICENSE.
Authors: Jason Hickey, Claude
-/
import SaltWorks.Silicon.Refine.LowHost
import SaltWorks.Silicon.Refine.BytesSpec
import SaltWorks.Tactic.AuditAxioms

/-!
# The six byte and half-word instructions, as a host with a memory of words does them

`BytesSpec.lean` says `lb`, `lbu`, `lh`, `lhu`, `sb` and `sh` in bytes. A host gets a word from its memory. `bring` is what a load puts into
`rd`, from the word at its address; `change` is what a store makes of that word. `execP_host`: that is what `BytesSpec.lean` says.
-/

namespace SaltWorks.Silicon.Refine.Low
open SaltWorks.Silicon.Refine
open SaltWorks.Silicon.Refine.Flat (Mem ix stepM)
open SaltWorks.Silicon.Refine.Bytes

/-! ## The host -/

/-- The half-word of a word at the address `a`. -/
def halfAt (v a : W) : BitVec 16 := if a.extractLsb' 1 1 = 1 then v.extractLsb' 16 16 else v.extractLsb' 0 16

/-- What a load of the six puts into `rd`, from the word `v` at the address `a`. -/
def bring (op : Part) (v a : W) : W :=
  match op with
  | .lb => (lane v (a.extractLsb' 0 2)).signExtend 32
  | .lbu => (lane v (a.extractLsb' 0 2)).setWidth 32
  | .lh => (halfAt v a).signExtend 32
  | _ => (halfAt v a).setWidth 32

/-- What `sb` and `sh` make of the word `v` at the address `a`; `x` is `rs2`. -/
def change (op : Part) (v a x : W) : W :=
  match op with
  | .sb => setLane v (a.extractLsb' 0 2) (lane x 0)
  | _ =>
    if a.extractLsb' 1 1 = 1 then (x.extractLsb' 0 16 ++ v.extractLsb' 0 16 : BitVec 32)
    else (v.extractLsb' 16 16 ++ x.extractLsb' 0 16 : BitVec 32)

/-! ## The six -/

/-- An even address is in lane 0 or in lane 2. -/
theorem even_lane {a : W} (al : a.extractLsb' 0 1 = 0) :
    (a.extractLsb' 0 2 = 0 ∧ a.extractLsb' 1 1 = 0) ∨ (a.extractLsb' 0 2 = 2 ∧ a.extractLsb' 1 1 = 1) := by
  have h := congrArg BitVec.toNat al
  simp only [BitVec.extractLsb'_toNat, Nat.shiftRight_zero, small] at h
  have c : a.toNat % 4 = 0 ∨ a.toNat % 4 = 2 := by omega
  rcases c with c | c
  · refine .inl ⟨?_, ?_⟩ <;> apply BitVec.eq_of_toNat_eq <;>
      simp only [BitVec.extractLsb'_toNat, Nat.shiftRight_eq_div_pow, small] <;> omega
  · refine .inr ⟨?_, ?_⟩ <;> apply BitVec.eq_of_toNat_eq <;>
      simp only [BitVec.extractLsb'_toNat, Nat.shiftRight_eq_div_pow, small, show (1 : BitVec 1).toNat = 1 from rfl] <;>
      omega

/-- Two lanes side by side. -/
theorem join (v : W) (n : Nat) :
    (v.extractLsb' (n + 8) 8 ++ v.extractLsb' n 8 : BitVec 16) = v.extractLsb' n 16 := by
  apply BitVec.eq_of_getLsbD_eq
  intro i hi
  rw [BitVec.getLsbD_append]
  simp only [BitVec.getLsbD_extractLsb']
  split
  · simp only [show i < 8 by omega, hi]
  · simp only [show i - 8 < 8 by omega, hi, show n + 8 + (i - 8) = n + i by omega]

theorem two_halves (b3 b2 b1 b0 : BitVec 8) :
    (b3 ++ b2 ++ b1 ++ b0 : BitVec 32) = ((b3 ++ b2 : BitVec 16) ++ (b1 ++ b0 : BitVec 16) : BitVec 32) := by
  apply BitVec.eq_of_getLsbD_eq
  intro i hi
  simp only [BitVec.getLsbD_append]
  repeat' split
  all_goals first | omega | rfl | (congr 1; omega)

theorem lane_half (v a : W) (al : a.extractLsb' 0 1 = 0) :
    (lane v (a.extractLsb' 0 2 + 1) ++ lane v (a.extractLsb' 0 2) : BitVec 16) = halfAt v a := by
  unfold halfAt
  rcases even_lane al with ⟨e, f⟩ | ⟨e, f⟩ <;> rw [e, f]
  · exact join v 0
  · exact join v 16

theorem change_half (v a x : W) (al : a.extractLsb' 0 1 = 0) :
    setLane (setLane v (a.extractLsb' 0 2) (lane x 0)) (a.extractLsb' 0 2 + 1) (lane x 1) = change .sh v a x := by
  unfold change
  dsimp only
  rcases even_lane al with ⟨e, f⟩ | ⟨e, f⟩ <;> rw [e, f, setLane] <;> simp only [lane_setLane]
  · exact (two_halves _ _ _ _).trans (congr (congrArg _ (join v 16)) (join x 0))
  · exact (two_halves _ _ _ _).trans (congr (congrArg _ (join x 0)) (join v 0))

/-- What `execP` does, in the host's words. -/
theorem execP_host {s s' : EState} {m m' : Mem} {d : PDec} (h : execP s m d = some (s', m')) :
    let a := s.arch.get d.rs1 + d.imm
    (((d.op = .sb ∨ d.op = .sh) ∧ s' = { s with arch := { s.arch with pc := s.arch.pc + 4 } }
        ∧ m' = m.write (ix a) (change d.op (m (ix a)) a (s.arch.get d.rs2)))
    ∨ (¬ (d.op = .sb ∨ d.op = .sh) ∧ m' = m
        ∧ s' = { s with arch := { s.arch.set d.rd (bring d.op (m (ix a)) a) with pc := s.arch.pc + 4 } })) := by
  obtain ⟨op, rd, r1, r2, im⟩ := d
  cases op
  case lb | lbu =>
    simp only [execP, Option.some.injEq, Prod.mk.injEq] at h
    obtain ⟨rfl, rfl⟩ := h
    exact .inr ⟨nofun, rfl, rfl⟩
  case lh | lhu =>
    simp only [execP] at h
    split at h
    · rename_i al
      simp only [Option.some.injEq, Prod.mk.injEq] at h
      obtain ⟨rfl, rfl⟩ := h
      refine .inr ⟨nofun, rfl, ?_⟩
      simp only [byteOf, (next_lane al).1, (next_lane al).2, lane_half _ _ al]
      rfl
    · exact absurd h (by simp)
  case sb =>
    simp only [execP, Option.some.injEq, Prod.mk.injEq] at h
    obtain ⟨rfl, rfl⟩ := h
    exact .inl ⟨.inl rfl, rfl, rfl⟩
  case sh =>
    simp only [execP] at h
    split at h
    · rename_i al
      simp only [Option.some.injEq, Prod.mk.injEq] at h
      obtain ⟨rfl, rfl⟩ := h
      refine .inl ⟨.inr rfl, rfl, ?_⟩
      rw [show setByte m (s.arch.get r1 + im) (lane (s.arch.get r2) 0)
          = m.write (ix (s.arch.get r1 + im)) (setLane (m (ix (s.arch.get r1 + im)))
              ((s.arch.get r1 + im).extractLsb' 0 2) (lane (s.arch.get r2) 0)) from rfl,
        setByte_write _ _ _ (next_lane al).1, (next_lane al).2, change_half _ _ _ al]
    · exact absurd h (by simp)

#audit_axioms halfAt bring change
#audit_axioms even_lane join two_halves lane_half change_half execP_host

end SaltWorks.Silicon.Refine.Low
