/-
Copyright (c) 2026 Jason Hickey. All rights reserved.
Released under Apache 2.0 license as described in the file LICENSE.
Authors: Jason Hickey, Claude
-/
import SaltWorks.Silicon.Refine.LowBytes
import SaltWorks.Tactic.AuditAxioms

/-!
# The instructions that the host works out itself, in its wires

The host of `HostPort.lean` does nine of RV32I's instructions for the submitted chip: `lw`, `sra`, `srai`, and the six of `BytesSpec.lean`.
Here are its modes, and its wires for such a word: `Mine`, `Shift`, `Store`, `loadOf`, `sraOf` and `immOf` are `own`, `shift`, `store`,
`load`, `sra` and `imm` of `rv32i_port.v`. The lemmas say that these wires do what the specification says:
* `mine_part`, `mine_own`, `mine_only`: which words the host takes for itself;
* `part_result`, `own_result`, `load_part`: the address, and what a load or a shift puts into `rd`;
* `merge_part`: what a store of a byte or a half-word writes, by the memory's four write bits (`merge`).
-/

namespace SaltWorks.Silicon.Refine.Low.Design
open SaltWorks.Silicon.Refine
open SaltWorks.Silicon.Refine.Sof (byteAt)
open SaltWorks.Silicon.Refine.Host (bytes_word four)
open SaltWorks.Silicon.Refine.Flat (Mem ix)
open SaltWorks.Silicon.Refine.Bytes

/-! ## The registers and the wires -/

abbrev LOOK : BitVec 4 := 0#4
abbrev AGAIN : BitVec 4 := 1#4
abbrev BACK : BitVec 4 := 2#4
abbrev GIVE : BitVec 4 := 3#4
abbrev DATA : BitVec 4 := 4#4
abbrev PUT : BitVec 4 := 5#4
abbrev PUTV : BitVec 4 := 6#4
abbrev POKE : BitVec 4 := 7#4
abbrev POKEV : BitVec 4 := 8#4
abbrev LAST : BitVec 4 := 9#4
abbrev PK1 : BitVec 4 := 10#4
abbrev PK1A : BitVec 4 := 11#4
abbrev PK1B : BitVec 4 := 12#4
abbrev PK2 : BitVec 4 := 13#4
abbrev PK2A : BitVec 4 := 14#4
abbrev PK2B : BitVec 4 := 15#4

abbrev WORD : BitVec 2 := 0#2
abbrev RESULT : BitVec 2 := 1#2
abbrev DONE : BitVec 2 := 2#2

/-- The registers of an earlier design, with a count `n` of rounds and no request. `merge_part` is said of its write wires;
`HostPort.lean` has registers of its own. -/
structure Regs where
  mode  : BitVec 4
  t     : BitVec 2
  job   : BitVec 2
  n     : BitVec 8
  fetch : BitVec 1
  a0    : BitVec 8
  a1    : BitVec 8
  a2    : BitVec 8
  x     : W
  d     : W

/-- `own`: the words that this host does itself. -/
abbrev Mine (i : W) : Prop :=
  (i.extractLsb' 0 7 = 0x03#7 ∧ ¬ i.extractLsb' 12 2 = 3#2 ∧ ¬ i.extractLsb' 12 3 = 6#3)
  ∨ (i.extractLsb' 0 7 = 0x23#7 ∧ i.extractLsb' 13 2 = 0#2)
  ∨ ((i.extractLsb' 0 7 = 0x13#7 ∨ i.extractLsb' 0 7 = 0x33#7) ∧ i.extractLsb' 12 3 = 5#3 ∧ i.extractLsb' 25 7 = 0x20#7)

/-- `shift` and `store`: two bits of such a word tell the three kinds. -/
abbrev Shift (d : W) : Prop := d.extractLsb' 4 1 = 1#1
abbrev Store (d : W) : Prop := d.extractLsb' 5 1 = 1#1 ∧ ¬ Shift d

/-- `load`: the word of a load, by its lane. `q` is the memory's word at the address `x`. -/
def loadOf (d q x : W) : W :=
  let half : BitVec 16 := if x.extractLsb' 1 1 = 1#1 then q.extractLsb' 16 16 else q.extractLsb' 0 16
  let byt : BitVec 8 := if x.extractLsb' 0 1 = 1#1 then half.extractLsb' 8 8 else half.extractLsb' 0 8
  if d.extractLsb' 13 1 = 1#1 then q
  else if d.extractLsb' 12 1 = 1#1 then (if d.extractLsb' 14 1 = 1#1 then half.setWidth 32 else half.signExtend 32)
  else (if d.extractLsb' 14 1 = 1#1 then byt.setWidth 32 else byt.signExtend 32)

/-- `sra`: `by` is five bits of `rs2`, which stand in `a0`, or of the word. -/
def sraOf (d x : W) (a0 : BitVec 8) : W :=
  x.sshiftRight (if d.extractLsb' 5 1 = 1#1 then a0.extractLsb' 0 5 else d.extractLsb' 20 5).toNat

/-- `imm`, sign-extended. -/
def immOf (d : W) : W :=
  (d.extractLsb' 25 7 ++ (if Store d then d.extractLsb' 7 5 else d.extractLsb' 20 5) : BitVec 12).signExtend 32

/-- Its write bits: one for each byte. -/
def Regs.we (r : Regs) : BitVec 4 :=
  if r.mode = DATA ∧ r.t = 3#2 then 15#4
  else if r.mode = PK2B ∧ r.t = 3#2 ∧ Store r.d then
    if r.d.extractLsb' 12 1 = 1#1 then (if r.x.extractLsb' 1 1 = 1#1 then 12#4 else 3#4)
    else 1#4 <<< (r.x.extractLsb' 0 2).toNat
  else 0#4

/-- The word that it writes. `uo` is what the chip's pins say in this clock. -/
def Regs.wd (r : Regs) (uo : BitVec 8) : W :=
  if r.mode = DATA then uo ++ r.a2 ++ r.a1 ++ r.a0
  else if r.d.extractLsb' 12 1 = 1#1 then r.a1 ++ r.a0 ++ r.a1 ++ r.a0
  else r.a0 ++ r.a0 ++ r.a0 ++ r.a0

/-! ## The memory -/

/-- A write with one bit for each byte. -/
def merge (old new : W) (we : BitVec 4) : W :=
  (if we.extractLsb' 3 1 = 1#1 then new.extractLsb' 24 8 else old.extractLsb' 24 8)
  ++ (if we.extractLsb' 2 1 = 1#1 then new.extractLsb' 16 8 else old.extractLsb' 16 8)
  ++ (if we.extractLsb' 1 1 = 1#1 then new.extractLsb' 8 8 else old.extractLsb' 8 8)
  ++ (if we.extractLsb' 0 1 = 1#1 then new.extractLsb' 0 8 else old.extractLsb' 0 8)

/-! ## The words that this host does itself -/

theorem sub {k : Nat} (v : BitVec k) {a n b j : Nat} (h : b + j ≤ n) :
    (v.extractLsb' a n).extractLsb' b j = v.extractLsb' (a + b) j := by
  apply BitVec.eq_of_getLsbD_eq
  intro i hi
  simp only [BitVec.getLsbD_extractLsb', hi, decide_true, Bool.true_and, show b + i < n by omega, Nat.add_assoc]

theorem eight3 : ∀ f : BitVec 3, f = 0 ∨ f = 1 ∨ f = 2 ∨ f = 3 ∨ f = 4 ∨ f = 5 ∨ f = 6 ∨ f = 7 := by decide

/-- The bits that the design looks at, from the opcode and `funct3`. -/
theorem bits (i : W) :
    i.extractLsb' 4 1 = (i.extractLsb' 0 7).extractLsb' 4 1 ∧ i.extractLsb' 5 1 = (i.extractLsb' 0 7).extractLsb' 5 1
  ∧ i.extractLsb' 12 1 = (i.extractLsb' 12 3).extractLsb' 0 1 ∧ i.extractLsb' 13 1 = (i.extractLsb' 12 3).extractLsb' 1 1
  ∧ i.extractLsb' 14 1 = (i.extractLsb' 12 3).extractLsb' 2 1 ∧ i.extractLsb' 12 2 = (i.extractLsb' 12 3).extractLsb' 0 2
  ∧ i.extractLsb' 13 2 = (i.extractLsb' 12 3).extractLsb' 1 2 :=
  ⟨(sub i (n := 7) (b := 4) (j := 1) (by decide)).symm, (sub i (n := 7) (b := 5) (j := 1) (by decide)).symm,
    (sub i (n := 3) (b := 0) (j := 1) (by decide)).symm, (sub i (n := 3) (b := 1) (j := 1) (by decide)).symm,
    (sub i (n := 3) (b := 2) (j := 1) (by decide)).symm, (sub i (n := 3) (b := 0) (j := 2) (by decide)).symm,
    (sub i (n := 3) (b := 1) (j := 2) (by decide)).symm⟩

/-- `funct3` of the six. -/
def Part.f3 : Part → BitVec 3
  | .lb => 0 | .lh => 1 | .lbu => 4 | .lhu => 5 | .sb => 0 | .sh => 1

/-- One of the six, field for field. -/
theorem part_fields {i : W} {p : PDec} (h : decodeP i = some p) :
    p.rd = i.extractLsb' 7 5 ∧ p.rs1 = i.extractLsb' 15 5 ∧ p.rs2 = i.extractLsb' 20 5
  ∧ i.extractLsb' 12 3 = Part.f3 p.op
  ∧ (((p.op = .sb ∨ p.op = .sh) ∧ i.extractLsb' 0 7 = 0x23#7 ∧ p.imm = immS i)
    ∨ (¬ (p.op = .sb ∨ p.op = .sh) ∧ i.extractLsb' 0 7 = 0x03#7 ∧ p.imm = immI i)) := by
  unfold decodeP at h
  dsimp only at h
  split at h
  · rename_i o
    repeat' split at h
    all_goals first
      | (cases h; done)
      | (rename_i f; cases h; exact ⟨rfl, rfl, rfl, f, .inr ⟨nofun, o, rfl⟩⟩)
  · split at h
    · rename_i o
      repeat' split at h
      all_goals first
        | (cases h; done)
        | (rename_i f; cases h; exact ⟨rfl, rfl, rfl, f, .inl ⟨by simp, o, rfl⟩⟩)
    · exact absurd h (by simp)

theorem either {α : Type} {c : Prop} [Decidable c] {a b : Option α} {x : α} :
    (if c then a else b) = some x ↔ (c ∧ a = some x) ∨ (¬ c ∧ b = some x) := by
  by_cases h : c <;> simp [h]

/-- `lw`, `sra` and `srai`, field for field. -/
theorem own_fields {i : W} {d : Dec} (h : decode i = some d) (o : own false d = true) :
    d.rd = i.extractLsb' 7 5 ∧ d.rs1 = i.extractLsb' 15 5 ∧ d.rs2 = i.extractLsb' 20 5
  ∧ ((d.op = .lw ∧ i.extractLsb' 0 7 = 0x03#7 ∧ i.extractLsb' 12 3 = 2#3 ∧ d.imm = immI i)
    ∨ (d.op = .sra ∧ i.extractLsb' 0 7 = 0x33#7 ∧ i.extractLsb' 12 3 = 5#3 ∧ i.extractLsb' 25 7 = 0x20#7)
    ∨ (d.op = .srai ∧ i.extractLsb' 0 7 = 0x13#7 ∧ i.extractLsb' 12 3 = 5#3 ∧ i.extractLsb' 25 7 = 0x20#7
        ∧ d.imm = immI i)) := by
  have E := eight3 (i.extractLsb' 12 3)
  unfold decode at h
  dsimp only at h
  simp only [either, Option.some.injEq, reduceCtorEq, and_false, false_or, or_false, and_or_left] at h
  repeat' (obtain h | h := h)
  all_goals (repeat' (obtain ⟨_, h⟩ := h))
  all_goals first
    | exact absurd o Bool.false_ne_true
    | (refine ⟨rfl, rfl, rfl, ?_⟩; simp_all)

theorem of_store {i : W} (h : i.extractLsb' 0 7 = 0x23#7) : Store i ∧ ¬ Shift i := by
  have a : i.extractLsb' 4 1 = 0#1 := (bits i).1.trans (by rw [h]; decide)
  have b : i.extractLsb' 5 1 = 1#1 := (bits i).2.1.trans (by rw [h]; decide)
  unfold Store Shift; rw [a, b]; decide

theorem of_load {i : W} (h : i.extractLsb' 0 7 = 0x03#7) : ¬ Store i ∧ ¬ Shift i := by
  have a : i.extractLsb' 4 1 = 0#1 := (bits i).1.trans (by rw [h]; decide)
  have b : i.extractLsb' 5 1 = 0#1 := (bits i).2.1.trans (by rw [h]; decide)
  unfold Store Shift; rw [a, b]; decide

theorem of_shift {i : W} (h : i.extractLsb' 0 7 = 0x33#7 ∨ i.extractLsb' 0 7 = 0x13#7) : ¬ Store i ∧ Shift i := by
  have a : i.extractLsb' 4 1 = 1#1 := (bits i).1.trans (by rcases h with h | h <;> rw [h] <;> decide)
  unfold Store Shift; rw [a]; simp

theorem imm_store {i : W} (h : i.extractLsb' 0 7 = 0x23#7) : immOf i = immS i := by
  unfold immOf immS; rw [if_pos (of_store h).1]

theorem imm_load {i : W} (h : i.extractLsb' 0 7 = 0x03#7) : immOf i = immI i := by
  unfold immOf immI; rw [if_neg (of_load h).1]
  congr 1
  apply BitVec.eq_of_getLsbD_eq; intro j hj
  rw [BitVec.getLsbD_append]
  simp only [BitVec.getLsbD_extractLsb']
  split
  · simp only [show j < 5 by omega, hj]
  · simp only [show j - 5 < 7 by omega, hj, show 25 + (j - 5) = 20 + j by omega]

theorem four2 : ∀ x : BitVec 2, x = 0 ∨ x = 1 ∨ x = 2 ∨ x = 3 := by decide

theorem low_bits (x : W) : x.extractLsb' 0 1 = (x.extractLsb' 0 2).extractLsb' 0 1
    ∧ x.extractLsb' 1 1 = (x.extractLsb' 0 2).extractLsb' 1 1 :=
  ⟨(sub x (n := 2) (b := 0) (j := 1) (by decide)).symm, (sub x (n := 2) (b := 1) (j := 1) (by decide)).symm⟩

/-- Two selections by one address bit each are the byte in its lane. -/
theorem byte_lane (q x : W) :
    (if x.extractLsb' 0 1 = 1#1 then (halfAt q x).extractLsb' 8 8 else (halfAt q x).extractLsb' 0 8)
      = lane q (x.extractLsb' 0 2) := by
  obtain ⟨a, b⟩ := low_bits x
  unfold halfAt
  rw [a, b]
  rcases four2 (x.extractLsb' 0 2) with e | e | e | e <;> rw [e]
  · exact sub q (a := 0) (n := 16) (b := 0) (j := 8) (by decide)
  · exact sub q (a := 0) (n := 16) (b := 8) (j := 8) (by decide)
  · exact sub q (a := 16) (n := 16) (b := 0) (j := 8) (by decide)
  · exact sub q (a := 16) (n := 16) (b := 8) (j := 8) (by decide)

/-- What the design makes of the memory's word is what `bring` says. -/
theorem load_part {i : W} {p : PDec} (h : decodeP i = some p) (o : ¬ (p.op = .sb ∨ p.op = .sh)) (q x : W) :
    loadOf i q x = bring p.op q x := by
  obtain ⟨-, -, -, f, -⟩ := part_fields h
  obtain ⟨-, -, b12, b13, b14, -, -⟩ := bits i
  rw [f] at b12 b13 b14
  unfold loadOf
  dsimp only
  rw [show (if x.extractLsb' 1 1 = 1#1 then q.extractLsb' 16 16 else q.extractLsb' 0 16) = halfAt q x from rfl,
    byte_lane, b12, b13, b14]
  obtain ⟨op, rd, r1, r2, im⟩ := p
  cases op
  case sb => exact absurd (.inl rfl) o
  case sh => exact absurd (.inr rfl) o
  all_goals simp [Part.f3, bring]

theorem load_word {i : W} (h : i.extractLsb' 12 3 = 2#3) (q x : W) : loadOf i q x = q := by
  obtain ⟨-, -, -, b13, -⟩ := bits i
  rw [h] at b13
  unfold loadOf
  dsimp only
  rw [b13]
  rfl

theorem merge_all (old new : W) : merge old new 15#4 = new := four_lanes new

/-- The byte or the half-word that the memory takes, by its write bits, is what `change` says. -/
theorem merge_part {i : W} {p : PDec} (h : decodeP i = some p) (o : p.op = .sb ∨ p.op = .sh) (old v x : W) (a2 : BitVec 8)
    (job : BitVec 2) (n : BitVec 8) (fe : BitVec 1) :
    merge old (Regs.wd ⟨PK2B, 3#2, job, n, fe, v.extractLsb' 0 8, v.extractLsb' 8 8, a2, x, i⟩ (v.extractLsb' 24 8))
      (Regs.we ⟨PK2B, 3#2, job, n, fe, v.extractLsb' 0 8, v.extractLsb' 8 8, a2, x, i⟩) = change p.op old x v := by
  obtain ⟨-, -, -, f, g⟩ := part_fields h
  have st : Store i := by
    rcases g with ⟨-, g, -⟩ | ⟨n, -⟩
    · exact (of_store g).1
    · exact absurd o n
  obtain ⟨-, -, b12, -⟩ := bits i
  rw [f] at b12
  obtain ⟨-, lb⟩ := low_bits x
  have W : Regs.we ⟨PK2B, 3#2, job, n, fe, v.extractLsb' 0 8, v.extractLsb' 8 8, a2, x, i⟩
      = if (Part.f3 p.op).extractLsb' 0 1 = 1#1 then (if x.extractLsb' 1 1 = 1#1 then 12#4 else 3#4)
        else 1#4 <<< (x.extractLsb' 0 2).toNat := by
    show (if PK2B = DATA ∧ (3#2 : BitVec 2) = 3#2 then 15#4 else if PK2B = PK2B ∧ (3#2 : BitVec 2) = 3#2 ∧ Store i then
      (if i.extractLsb' 12 1 = 1#1 then _ else _) else 0#4) = _
    rw [if_neg (by decide), if_pos ⟨rfl, rfl, st⟩, b12]
  have D : Regs.wd ⟨PK2B, 3#2, job, n, fe, v.extractLsb' 0 8, v.extractLsb' 8 8, a2, x, i⟩ (v.extractLsb' 24 8)
      = if (Part.f3 p.op).extractLsb' 0 1 = 1#1 then lane v 1 ++ lane v 0 ++ lane v 1 ++ lane v 0
        else lane v 0 ++ lane v 0 ++ lane v 0 ++ lane v 0 := by
    show (if PK2B = DATA then _ else if i.extractLsb' 12 1 = 1#1 then _ else _) = _
    rw [if_neg (by decide), b12]
    rfl
  rw [W, D]
  clear W D
  have L : ∀ a b c d : BitVec 8, (a ++ b ++ c ++ d : BitVec 32).extractLsb' 0 8 = d ∧ (a ++ b ++ c ++ d : BitVec 32).extractLsb' 8 8 = c
      ∧ (a ++ b ++ c ++ d : BitVec 32).extractLsb' 16 8 = b ∧ (a ++ b ++ c ++ d : BitVec 32).extractLsb' 24 8 = a := lane_append
  obtain ⟨op, rd, r1, r2, im⟩ := p
  rcases o with o | o <;> obtain rfl : op = _ := o
  · show merge old (if (0#3).extractLsb' 0 1 = 1#1 then _ else _) (if (0#3).extractLsb' 0 1 = 1#1 then _ else _)
      = setLane old (x.extractLsb' 0 2) (lane v 0)
    rw [if_neg (by decide), if_neg (by decide)]
    unfold merge
    rw [(L _ _ _ _).1, (L _ _ _ _).2.1, (L _ _ _ _).2.2.1, (L _ _ _ _).2.2.2]
    rcases four2 (x.extractLsb' 0 2) with e | e | e | e <;> rw [e] <;> rfl
  · show merge old (if (1#3).extractLsb' 0 1 = 1#1 then _ else _) (if (1#3).extractLsb' 0 1 = 1#1 then _ else _)
      = if x.extractLsb' 1 1 = 1#1 then (v.extractLsb' 0 16 ++ old.extractLsb' 0 16 : BitVec 32)
        else (old.extractLsb' 16 16 ++ v.extractLsb' 0 16 : BitVec 32)
    rw [if_pos (by decide), if_pos (by decide)]
    unfold merge
    rw [(L _ _ _ _).1, (L _ _ _ _).2.1, (L _ _ _ _).2.2.1, (L _ _ _ _).2.2.2]
    split
    · exact (two_halves _ _ _ _).trans (congr (congrArg _ (join v 0)) (join old 0))
    · exact (two_halves _ _ _ _).trans (congr (congrArg _ (join old 16)) (join v 0))

theorem sext_low (v : BitVec 12) : (v.signExtend 32).extractLsb' 0 5 = v.extractLsb' 0 5 := by
  apply BitVec.eq_of_getLsbD_eq; intro j hj
  simp only [BitVec.getLsbD_extractLsb', BitVec.getLsbD_signExtend, hj, decide_true, Bool.true_and,
    show 0 + j < 32 by omega, show 0 + j < 12 by omega, if_true]

/-- Where `x` stands after the second peek has begun: the address of a load or of a store, or `rs1`. -/
def aim (d v1 : W) : W := if Shift d then v1 else v1 + immOf d

/-- The result of `lw`, `sra` and `srai`: the design's is `value`. -/
theorem own_result {i : W} {d : Dec} (h : decode i = some d) (o : own false d = true) (m : Mem) (v1 v2 : W) :
    (if Shift i then sraOf i (aim i v1) (v2.extractLsb' 0 8) else loadOf i (m (ix (aim i v1))) (aim i v1))
      = value m d v1 v2 ∧ ¬ Store i := by
  obtain ⟨-, -, -, g⟩ := own_fields h o
  unfold aim
  rcases g with ⟨op, o7, f3, im⟩ | ⟨op, o7, f3, f7⟩ | ⟨op, o7, f3, f7, im⟩
  · obtain ⟨a, b⟩ := of_load o7
    rw [if_neg b, if_neg b, load_word f3, imm_load o7, ← im]
    exact ⟨by unfold value; rw [op], a⟩
  · obtain ⟨a, b⟩ := of_shift (.inl o7)
    rw [if_pos b, if_pos b]
    refine ⟨?_, a⟩
    unfold value sraOf shamt
    rw [op, (bits i).2.1, o7, if_pos (by decide), sub v2 (by decide)]
  · obtain ⟨a, b⟩ := of_shift (.inr o7)
    rw [if_pos b, if_pos b]
    refine ⟨?_, a⟩
    unfold value sraOf shamt
    rw [op, (bits i).2.1, o7, if_neg (by decide), im]
    unfold immI
    rw [sext_low, sub i (by decide)]

/-- The same for the six. -/
theorem part_result {i : W} {p : PDec} (h : decodeP i = some p) (v1 : W) :
    ¬ Shift i ∧ aim i v1 = v1 + p.imm
  ∧ ((Store i ∧ (p.op = .sb ∨ p.op = .sh)) ∨ (¬ Store i ∧ ¬ (p.op = .sb ∨ p.op = .sh))) := by
  obtain ⟨-, -, -, -, g⟩ := part_fields h
  unfold aim
  rcases g with ⟨o, o7, im⟩ | ⟨o, o7, im⟩
  · obtain ⟨a, b⟩ := of_store o7
    exact ⟨b, by rw [if_neg b, imm_store o7, im], .inl ⟨a, o⟩⟩
  · obtain ⟨a, b⟩ := of_load o7
    exact ⟨b, by rw [if_neg b, imm_load o7, im], .inr ⟨a, o⟩⟩

/-- `Mine` is right: it knows the six and the three, and no other word. -/
theorem mine_part {i : W} {p : PDec} (h : decodeP i = some p) : Mine i := by
  obtain ⟨-, -, -, f, g⟩ := part_fields h
  obtain ⟨-, -, -, -, -, b2, b3⟩ := bits i
  rcases g with ⟨o, o7, -⟩ | ⟨o, o7, -⟩
  · refine .inr (.inl ⟨o7, ?_⟩)
    rw [b3, f]; rcases o with o | o <;> rw [o] <;> decide
  · refine .inl ⟨o7, ?_, ?_⟩
    · rw [b2, f]; cases p.op <;> decide
    · rw [f]; cases p.op <;> decide

theorem mine_own {i : W} {d : Dec} (h : decode i = some d) (o : own false d = true) : Mine i := by
  obtain ⟨-, -, -, g⟩ := own_fields h o
  obtain ⟨-, -, -, -, -, b2, b3⟩ := bits i
  rcases g with ⟨-, o7, f, -⟩ | ⟨-, o7, f, f7⟩ | ⟨-, o7, f, f7, -⟩
  · exact .inl ⟨o7, by rw [b2, f]; decide, by rw [f]; decide⟩
  · exact .inr (.inr ⟨.inr o7, f, f7⟩)
  · exact .inr (.inr ⟨.inl o7, f, f7⟩)

theorem mine_only {i : W} (h : Mine i) : (∃ p, decodeP i = some p) ∨ ∃ d, decode i = some d ∧ own false d = true := by
  obtain ⟨-, -, -, -, -, b2, b3⟩ := bits i
  rcases h with ⟨o7, n, n'⟩ | ⟨o7, z⟩ | ⟨o7, f, f7⟩
  · rw [b2] at n
    unfold decodeP decode
    rcases eight3 (i.extractLsb' 12 3) with e | e | e | e | e | e | e | e <;> rw [e] at n n' <;>
      first | exact absurd rfl n' | exact absurd (by decide) n | (simp [o7, e, own])
  · rw [b3] at z
    unfold decodeP decode
    rcases eight3 (i.extractLsb' 12 3) with e | e | e | e | e | e | e | e <;> rw [e] at z <;>
      first | exact absurd z (by decide) | (simp [o7, e, own])
  · right
    unfold decode
    rcases o7 with o7 | o7 <;> simp [o7, f, f7, own]

#audit_axioms LOOK AGAIN BACK GIVE DATA PUT PUTV POKE POKEV LAST PK1 PK1A PK1B PK2 PK2A PK2B WORD RESULT DONE Regs
#audit_axioms Mine Shift Store loadOf sraOf immOf Regs.we Regs.wd
#audit_axioms merge sub eight3 bits
#audit_axioms Part.f3 part_fields either own_fields of_store of_load of_shift imm_store imm_load four2 low_bits
#audit_axioms byte_lane load_part load_word merge_all merge_part sext_low aim own_result part_result mine_part
#audit_axioms mine_own mine_only

end SaltWorks.Silicon.Refine.Low.Design
