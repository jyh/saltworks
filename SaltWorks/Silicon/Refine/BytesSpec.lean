/-
Copyright (c) 2026 Jason Hickey. All rights reserved.
Released under Apache 2.0 license as described in the file LICENSE.
Authors: Jason Hickey, Claude
-/
import SaltWorks.Silicon.Refine.Flat
import SaltWorks.Tactic.AuditAxioms

/-!
# RV32I with its byte and half-word loads and stores: the specification

`Statement.lean` has 31 instructions of RV32I. The submitted chip has no `lb`, `lbu`, `lh`, `lhu`, `sb` and `sh`,
and that file puts them out of scope. A host can do them for the chip, as `LowHost.lean`'s host does `lw`, `sra`
and `srai`. This file says what a program with the six in it MEANS. It is the specification, with checks of
the specification, and speaks of no chip and no host.

`stepB` is one instruction: one of the six by `execP`, and any other by `stepM false`, which is plain RV32I.
So all of RV32I's base set is here but FENCE, ECALL and EBREAK.

The memory is `Flat.lean`'s: 4 GiB, in words. The six are said in BYTES, as the manual says them (volume I,
"Load and Store Instructions"): `byteOf m a` is the byte at the address `a`, and `setByte` changes that byte and
no other. Bytes stand in a word little-endian: `lw_is_four_bytes` and `sw_is_four_bytes`
say that the words of `stepM` and these bytes are one memory.

A store into the program is seen by the very next fetch. RV32I promises that only after a FENCE.I, so `runB` is one
of the runs that the manual allows for such a program, and not the only one.

**Out of scope** (`none`): a half-word at an odd address. The manual lets the machine around it choose there
between a trap and an answer, and there are no traps here. What is out of scope in `Statement.lean` stays so.
-/

namespace SaltWorks.Silicon.Refine.Bytes
open SaltWorks.Silicon.Refine
open SaltWorks.Silicon.Refine.Flat (Mem ix stepM same_byte)

/-! ## The six instructions -/

inductive Part where
  | lb | lh | lbu | lhu | sb | sh
  deriving DecidableEq, Repr

/-- One of them, decoded. `imm` is sign-extended. -/
structure PDec where
  op  : Part
  rd  : BitVec 5
  rs1 : BitVec 5
  rs2 : BitVec 5
  imm : W
  deriving DecidableEq, Repr

def decodeP (i : W) : Option PDec :=
  let f3 := i.extractLsb' 12 3
  let mk (op : Part) (imm : W) : Option PDec :=
    some ⟨op, i.extractLsb' 7 5, i.extractLsb' 15 5, i.extractLsb' 20 5, imm⟩
  if i.extractLsb' 0 7 = 0b0000011#7 then
    if f3 = 0#3 then mk .lb (immI i) else if f3 = 1#3 then mk .lh (immI i)
    else if f3 = 4#3 then mk .lbu (immI i) else if f3 = 5#3 then mk .lhu (immI i) else none
  else if i.extractLsb' 0 7 = 0b0100011#7 then
    if f3 = 0#3 then mk .sb (immS i) else if f3 = 1#3 then mk .sh (immS i) else none
  else none

/-! ## Bytes in a memory of words -/

/-- Byte `k` of a word; byte 0 is the lowest. -/
def lane (v : W) (k : BitVec 2) : BitVec 8 := v.extractLsb' (8 * k.toNat) 8

/-- The word with its byte `k` changed to `b`. -/
def setLane (v : W) (k : BitVec 2) (b : BitVec 8) : W :=
  (if k = 3 then b else lane v 3) ++ (if k = 2 then b else lane v 2)
    ++ (if k = 1 then b else lane v 1) ++ (if k = 0 then b else lane v 0)

/-- The byte at the address `a`. -/
def byteOf (m : Mem) (a : W) : BitVec 8 := lane (m (ix a)) (a.extractLsb' 0 2)

/-- The memory with the byte at the address `a` changed to `b`. -/
def setByte (m : Mem) (a : W) (b : BitVec 8) : Mem := m.write (ix a) (setLane (m (ix a)) (a.extractLsb' 0 2) b)

/-! ## What they do -/

/-- One of the six, fetched at `s.arch.pc`. -/
def execP (s : EState) (m : Mem) (d : PDec) : Option (EState × Mem) :=
  let a := s.arch.get d.rs1 + d.imm
  let v := s.arch.get d.rs2
  let load (x : W) : Option (EState × Mem) :=
    some ({ s with arch := { s.arch.set d.rd x with pc := s.arch.pc + 4 } }, m)
  let store (m' : Mem) : Option (EState × Mem) := some ({ s with arch := { s.arch with pc := s.arch.pc + 4 } }, m')
  let even (r : Option (EState × Mem)) : Option (EState × Mem) := if a.extractLsb' 0 1 = 0 then r else none
  match d.op with
  | .lb  => load ((byteOf m a).signExtend 32)
  | .lbu => load ((byteOf m a).setWidth 32)
  | .lh  => even (load ((byteOf m (a + 1) ++ byteOf m a : BitVec 16).signExtend 32))
  | .lhu => even (load ((byteOf m (a + 1) ++ byteOf m a : BitVec 16).setWidth 32))
  | .sb  => store (setByte m a (lane v 0))
  | .sh  => even (store (setByte (setByte m a (lane v 0)) (a + 1) (lane v 1)))

/-- ⭐ **One instruction of RV32I**, with the memory `m`. `none` means out of scope. -/
def stepB (s : EState) (m : Mem) : Option (EState × Mem) :=
  match decodeP (m (ix s.arch.pc)) with
  | some d => execP s m d
  | none => (stepM false s m).map fun r => (r.1, r.2.1)

/-- `k` instructions from reset: `pc = 0`, any registers, any memory. -/
def runB (m0 : Mem) (r0 : BitVec 5 → W) : Nat → Option (EState × Mem)
  | 0 => some (EState.init r0, m0)
  | k + 1 => (runB m0 r0 k).bind fun r => stepB r.1 r.2

/-! ## Checks of the specification -/

/-- The six are new: `Statement.lean`'s decoder knows none of their words. -/
theorem decodeP_new {i : W} {d : PDec} (h : decodeP i = some d) : decode i = none := by
  unfold decodeP at h
  unfold decode
  dsimp only at h ⊢
  split at h
  · rename_i o
    rw [o]
    repeat' split at h
    all_goals first | (cases h; done) | (rename_i f; simp [f])
  · split at h
    · rename_i o
      rw [o]
      repeat' split at h
      all_goals first | (cases h; done) | (rename_i f; simp [f])
    · exact absurd h (by simp)

theorem lane_append (b3 b2 b1 b0 : BitVec 8) :
    lane (b3 ++ b2 ++ b1 ++ b0) 0 = b0 ∧ lane (b3 ++ b2 ++ b1 ++ b0) 1 = b1
      ∧ lane (b3 ++ b2 ++ b1 ++ b0) 2 = b2 ∧ lane (b3 ++ b2 ++ b1 ++ b0) 3 = b3 := by
  refine ⟨?_, ?_, ?_, ?_⟩ <;> apply BitVec.eq_of_getLsbD_eq <;> intro i hi
  · show (BitVec.extractLsb' 0 8 _).getLsbD i = _
    rw [BitVec.getLsbD_extractLsb', BitVec.getLsbD_append, if_pos (by omega)]
    simp [hi]
  · show (BitVec.extractLsb' 8 8 _).getLsbD i = _
    rw [BitVec.getLsbD_extractLsb', BitVec.getLsbD_append, if_neg (by omega), BitVec.getLsbD_append, if_pos (by omega)]
    simp [hi]
  · show (BitVec.extractLsb' 16 8 _).getLsbD i = _
    rw [BitVec.getLsbD_extractLsb', BitVec.getLsbD_append, if_neg (by omega), BitVec.getLsbD_append,
      if_neg (by omega), BitVec.getLsbD_append, if_pos (by omega), show 16 + i - 8 - 8 = i by omega]
    simp [hi]
  · show (BitVec.extractLsb' 24 8 _).getLsbD i = _
    rw [BitVec.getLsbD_extractLsb', BitVec.getLsbD_append, if_neg (by omega), BitVec.getLsbD_append,
      if_neg (by omega), BitVec.getLsbD_append, if_neg (by omega), show 24 + i - 8 - 8 - 8 = i by omega]
    simp [hi]

theorem lane_setLane (v : W) (k j : BitVec 2) (b : BitVec 8) :
    lane (setLane v k b) j = if j = k then b else lane v j := by
  have two : ∀ x : BitVec 2, x = 0 ∨ x = 1 ∨ x = 2 ∨ x = 3 := by decide
  rcases two j with rfl | rfl | rfl | rfl
  · refine (lane_append _ _ _ _).1.trans ?_
    rcases two k with rfl | rfl | rfl | rfl <;> rfl
  · refine (lane_append _ _ _ _).2.1.trans ?_
    rcases two k with rfl | rfl | rfl | rfl <;> rfl
  · refine (lane_append _ _ _ _).2.2.1.trans ?_
    rcases two k with rfl | rfl | rfl | rfl <;> rfl
  · refine (lane_append _ _ _ _).2.2.2.trans ?_
    rcases two k with rfl | rfl | rfl | rfl <;> rfl

/-- A byte that was stored is read back, and no other byte moves. -/
theorem byteOf_setByte (m : Mem) (a c : W) (b : BitVec 8) :
    byteOf (setByte m a b) c = if c = a then b else byteOf m c := by
  simp only [← same_byte a c]
  unfold byteOf setByte Flat.Mem.write
  by_cases h : ix c = ix a
  · rw [if_pos h, lane_setLane]
    by_cases k : c.extractLsb' 0 2 = a.extractLsb' 0 2
    · rw [if_pos k, if_pos ⟨h, k⟩]
    · rw [if_neg k, if_neg (fun q => k q.2), h]
  · rw [if_neg h, if_neg (fun q => h q.1)]

theorem small : (0 : BitVec 1).toNat = 0 ∧ (0 : BitVec 2).toNat = 0 ∧ (1 : BitVec 2).toNat = 1 ∧ (2 : BitVec 2).toNat = 2
    ∧ (3 : BitVec 2).toNat = 3 ∧ (1 : W).toNat = 1 ∧ (2 : W).toNat = 2 ∧ (3 : W).toNat = 3 := by decide

/-- The next address after an even one is in the same word, one lane up. -/
theorem next_lane {a : W} (al : a.extractLsb' 0 1 = 0) :
    ix (a + 1) = ix a ∧ (a + 1).extractLsb' 0 2 = a.extractLsb' 0 2 + 1 := by
  have h := congrArg BitVec.toNat al
  simp only [BitVec.extractLsb'_toNat, Nat.shiftRight_zero, small] at h
  constructor <;> apply BitVec.eq_of_toNat_eq <;>
    simp only [ix, BitVec.extractLsb'_toNat, BitVec.toNat_add, Nat.shiftRight_eq_div_pow, small] <;> omega

/-- And the four addresses from a multiple of 4 on are the four lanes of one word. -/
theorem near {a : W} (al : a.extractLsb' 0 2 = 0) :
    (ix (a + 1) = ix a ∧ (a + 1).extractLsb' 0 2 = 1) ∧ (ix (a + 2) = ix a ∧ (a + 2).extractLsb' 0 2 = 2)
      ∧ (ix (a + 3) = ix a ∧ (a + 3).extractLsb' 0 2 = 3) := by
  have h := congrArg BitVec.toNat al
  simp only [BitVec.extractLsb'_toNat, Nat.shiftRight_zero, small] at h
  refine ⟨⟨?_, ?_⟩, ⟨?_, ?_⟩, ?_, ?_⟩ <;> apply BitVec.eq_of_toNat_eq <;>
    simp only [ix, BitVec.extractLsb'_toNat, BitVec.toNat_add, Nat.shiftRight_eq_div_pow, small] <;> omega

theorem four_lanes (v : W) : (lane v 3 ++ lane v 2 ++ lane v 1 ++ lane v 0 : BitVec 32) = v := by
  show (v.extractLsb' 24 8 ++ v.extractLsb' 16 8 ++ v.extractLsb' 8 8 ++ v.extractLsb' 0 8 : BitVec 32) = v
  apply BitVec.eq_of_getLsbD_eq; intro i hi
  simp only [BitVec.getLsbD_extractLsb', BitVec.getLsbD_append]
  repeat' split
  all_goals first
    | omega
    | (simp only [show i - 8 - 8 - 8 < 8 by omega, decide_true, Bool.true_and]; congr 1; omega)
    | (simp only [show i - 8 - 8 < 8 by omega, decide_true, Bool.true_and]; congr 1; omega)
    | (simp only [show i - 8 < 8 by omega, decide_true, Bool.true_and]; congr 1; omega)
    | (simp only [show i < 8 by omega, decide_true, Bool.true_and]; congr 1; omega)

/-- ⭐ The word that `lw` reads is the four bytes at its address, the lowest first. -/
theorem lw_is_four_bytes (m : Mem) {a : W} (al : a.extractLsb' 0 2 = 0) :
    m (ix a) = (byteOf m (a + 3) ++ byteOf m (a + 2) ++ byteOf m (a + 1) ++ byteOf m a : BitVec 32) := by
  obtain ⟨⟨i1, l1⟩, ⟨i2, l2⟩, i3, l3⟩ := near al
  unfold byteOf
  rw [i1, l1, i2, l2, i3, l3, al]
  exact (four_lanes _).symm

theorem setByte_write (m : Mem) (i : BitVec 30) (u : W) {c : W} (h : ix c = i) (b : BitVec 8) :
    setByte (Flat.Mem.write m i u) c b = Flat.Mem.write m i (setLane u (c.extractLsb' 0 2) b) := by
  subst h
  funext j
  unfold setByte Flat.Mem.write
  by_cases k : j = ix c
  · simp only [if_pos k, if_true]
  · simp only [if_neg k]

/-- ⭐ And `sw` changes those four bytes to the word's. -/
theorem sw_is_four_bytes (m : Mem) {a : W} (al : a.extractLsb' 0 2 = 0) (v : W) :
    Flat.Mem.write m (ix a) v
      = setByte (setByte (setByte (setByte m a (lane v 0)) (a + 1) (lane v 1)) (a + 2) (lane v 2)) (a + 3) (lane v 3) := by
  obtain ⟨⟨i1, l1⟩, ⟨i2, l2⟩, i3, l3⟩ := near al
  rw [show setByte m a (lane v 0) = Flat.Mem.write m (ix a) (setLane (m (ix a)) (a.extractLsb' 0 2) (lane v 0)) from rfl,
    setByte_write _ _ _ i1, setByte_write _ _ _ i2, setByte_write _ _ _ i3, al, l1, l2, l3]
  refine congrArg _ (Eq.trans (four_lanes v).symm ?_)
  have e : ∀ (u : W) (b0 b1 b2 b3 : BitVec 8),
      setLane (setLane (setLane (setLane u 0 b0) 1 b1) 2 b2) 3 b3 = (b3 ++ b2 ++ b1 ++ b0 : BitVec 32) := by
    intro u b0 b1 b2 b3
    rw [setLane]
    simp only [lane_setLane]
    rfl
  exact (e _ _ _ _ _).symm

/-- `sb x2, 1(x1)`; `sh x2, 2(x1)`; `lb x3, 1(x1)`; `lbu x4, 1(x1)`; `lh x5, 2(x1)`; `lhu x6, 2(x1)`; `lw x7, 0(x1)`;
`lh x8, 1(x1)`; the word at 0x700 is 0x11223344. -/
def eight : Mem := fun i =>
  if i = 0#30 then 0x002080A3#32 else if i = 1#30 then 0x00209123#32 else if i = 2#30 then 0x00108183#32
  else if i = 3#30 then 0x0010C203#32 else if i = 4#30 then 0x00209283#32 else if i = 5#30 then 0x0020D303#32
  else if i = 6#30 then 0x0000A383#32 else if i = 7#30 then 0x00109403#32
  else if i = 0x1C0#30 then 0x11223344#32 else 0#32

def x1x2 : BitVec 5 → W := fun j => if j = 1 then 0x700#32 else if j = 2 then 0x0123FEDC#32 else 0#32

/-- The six run, with the signs that they should have; and the half-word at an odd address, the eighth, does not. -/
theorem eight_runs :
    (runB eight x1x2 7).map (fun r => (r.1.arch.pc, [3, 4, 5, 6, 7].map r.1.arch.get, r.2 0x1C0#30))
      = some (28#32, [0xFFFFFFDC#32, 0xDC#32, 0xFFFFFEDC#32, 0xFEDC#32, 0xFEDCDC44#32], 0xFEDCDC44#32)
  ∧ (runB eight x1x2 8).isNone := by
  decide +kernel

#audit_axioms decodeP lane setLane byteOf setByte execP stepB runB decodeP_new lane_append lane_setLane byteOf_setByte
#audit_axioms small next_lane near four_lanes lw_is_four_bytes setByte_write sw_is_four_bytes eight x1x2 eight_runs

end SaltWorks.Silicon.Refine.Bytes
