/-
Copyright (c) 2026 Jason Hickey. All rights reserved.
Released under Apache 2.0 license as described in the file LICENSE.
Authors: Jason Hickey, Claude
-/
import SaltWorks.Silicon.Refine.PinBytes
import SaltWorks.Tactic.AuditAxioms

/-!
# The specification with a memory of 4 GiB

`stepM` is one instruction with a memory: `exec` of `Statement.lean`, and a store writes. With `e = false` it is plain RV32I, as far as that
file goes: without FENCE, ECALL and EBREAK, and without the six instructions that `BytesSpec.lean` adds. The memory is the whole address
space, in words, and no two addresses are one: `same_byte`. This file speaks of no chip and no host.
-/

namespace SaltWorks.Silicon.Refine.Flat
open SaltWorks.Silicon.Refine
open SaltWorks.Silicon.Refine.Host (addrOf)

/-- 4 GiB, in words. -/
abbrev Mem := BitVec 30 → W

/-- The word that an address stands for: bits 31 to 2. -/
def ix (a : W) : BitVec 30 := a.extractLsb' 2 30

def Mem.write (m : Mem) (i : BitVec 30) (v : W) : Mem := fun j => if j = i then v else m j

/-- One instruction, its word and the word of a load from the memory `m`: `exec` of `Statement.lean`,
and a store writes. `none` means out of scope. -/
def stepM (e : Bool) (s : EState) (m : Mem) : Option (EState × Mem × List Loop) :=
  match decode (m (ix s.arch.pc)) with
  | none => none
  | some d =>
    match exec e s d (m (ix (s.arch.get d.rs1 + d.imm))) with
    | none => none
    | some (s', ls) =>
      some (s', if d.op = .sw then m.write (ix (s.arch.get d.rs1 + d.imm)) (s.arch.get d.rs2) else m, ls)

/-- No two addresses are one: the word and the place in it say all 32 bits. -/
theorem same_byte (a c : W) : (ix c = ix a ∧ c.extractLsb' 0 2 = a.extractLsb' 0 2) ↔ c = a := by
  constructor
  · intro ⟨h, k⟩
    have h := congrArg BitVec.toNat h
    have k := congrArg BitVec.toNat k
    simp only [ix, BitVec.extractLsb'_toNat, Nat.shiftRight_zero, Nat.shiftRight_eq_div_pow] at h k
    have := a.isLt
    have := c.isLt
    apply BitVec.eq_of_toNat_eq
    omega
  · intro h
    subst h
    exact ⟨rfl, rfl⟩

#audit_axioms ix Mem.write stepM same_byte

end SaltWorks.Silicon.Refine.Flat
