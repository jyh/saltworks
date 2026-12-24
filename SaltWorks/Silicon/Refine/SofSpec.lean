/-
Copyright (c) 2026 Jason Hickey. All rights reserved.
Released under Apache 2.0 license as described in the file LICENSE.
Authors: Jason Hickey, Claude
-/
import SaltWorks.Silicon.Refine.Mem
import SaltWorks.Silicon.Refine.Sof
import SaltWorks.Tactic.AuditAxioms

/-!
# The submitted chip and the instruction set, under any `sof`

`Main.lean` proves that the submitted chip refines RV32I with erratum E, pins and all, with `sof` low.
`Sof.lean` proves that under any `sof` the chip runs the words it reads, in order, each once, and that
`pc` and the registers are what the model's own core makes of them. This file says that what the core
makes of a word IS that instruction:

* `doWord_is_the_instruction`: for every word in the specification's scope, `doWord` gives the `pc`
  and the registers of `exec true`, the specification of `Statement.lean` that `Main.lean` uses.
* `any_sof_same_instructions`: so after any run from reset, with any `sof`, if the words that
  retired are in scope one after the other, `pc` and the registers are the specification's.

**What it does not say.**
* Nothing of the pins. `Main.lean` has them, for `sof` low.
* A load gets the word that stands in `rdata_r` when it retires. That it is the word of the load
  loop before (erratum E's `lw`) is proved in `Main.lean` for `sof` low, and is not said here.
* In scope is as in `Statement.lean`: 31 instructions, aligned addresses, aligned targets.
-/

namespace SaltWorks.Silicon.Refine.Sof

open SaltWorks.Silicon.Refine.Model

/-! ## The core at the clock in which a word retires -/

/-- In the last clock of a fetch, with `iw` at the pins and in `in_acc`. -/
def atFetch (a : Arch) (iw d : W) : St := ⟨a.pc, a.x, 3#2, 1#2, 0#1, 0#1, iw, 0#32, d⟩
/-- In the last clock of a load loop. -/
def atLoad (a : Arch) (iw d : W) : St := ⟨a.pc, a.x, 3#2, 2#2, 0#1, 0#1, 0#32, iw, d⟩
/-- In the last clock of a store's second loop. -/
def atStore (a : Arch) (iw d : W) : St := ⟨a.pc, a.x, 3#2, 3#2, 1#1, 0#1, 0#32, iw, d⟩

theorem word_of_parts (iw : W) :
    (iw.extractLsb' 24 8 ++ iw.extractLsb' 0 24).setWidth 32 = iw := by
  apply BitVec.eq_of_getLsbD_eq; intro i hi
  simp only [BitVec.getLsbD_setWidth, BitVec.getLsbD_append, BitVec.getLsbD_extractLsb']
  by_cases h2 : i < 24
  · simp [h2, hi]
  · simp [h2, hi, show i - 24 < 8 by omega, show 24 + (i - 24) = i by omega]

/-- Wherever `iw` retires in a clock with `sof` low, `pc` and the registers become `doWord`'s, with what
stood in `rdata_r`. -/
theorem doWord_at (σ : St) (b : BitVec 8) (iw : W)
    (ht : hi (retire.eval σ (clk 0#1 b)) = true) (hw : c_instr.eval σ (clk 0#1 b) = iw) :
    archOf (step σ (clk 0#1 b)) = doWord (archOf σ) (iw, σ.rdataR) := by
  have e := arch_step σ 0#1 b
  rw [if_pos ht, hw] at e
  exact e

theorem shown_at_fetch (a : Arch) (iw d : W) :
    c_instr.eval (atFetch a iw d) (clk 0#1 (iw.extractLsb' 24 8)) = iw := by
  have h : hi (wAvail 1#2 3#2) = true := by decide
  exact ((word_shown (atFetch a iw d) 0#1 (iw.extractLsb' 24 8)).trans (if_pos h)).trans
    (word_of_parts iw)

theorem shown_at_load (a : Arch) (iw d : W) : c_instr.eval (atLoad a iw d) (clk 0#1 0#8) = iw := by
  have h : ¬ hi (wAvail 2#2 3#2) = true := by decide
  exact (word_shown (atLoad a iw d) 0#1 0#8).trans (if_neg h)

theorem shown_at_store (a : Arch) (iw d : W) : c_instr.eval (atStore a iw d) (clk 0#1 0#8) = iw := by
  have h : ¬ hi (wAvail 3#2 3#2) = true := by decide
  exact (word_shown (atStore a iw d) 0#1 0#8).trans (if_neg h)

/-! ## Which words ask for memory -/

/-- An instruction in scope that is neither `lw` nor `sw` asks for nothing. -/
theorem plain_asks_nothing (iw : W) (dc : Dec) (hd : decode iw = some dc) (h1 : dc.op ≠ .lw)
    (h2 : dc.op ≠ .sw) : (memOf iw).req = false := by
  apply decide_eq_false
  rintro ⟨f, o | o⟩
  · have e : decode iw = some ⟨.lw, iw.extractLsb' 7 5, iw.extractLsb' 15 5, iw.extractLsb' 20 5,
        immI iw⟩ := by simp [decode, f, o]
    rw [e] at hd
    exact h1 (congrArg Dec.op (Option.some.inj hd)).symm
  · have e : decode iw = some ⟨.sw, iw.extractLsb' 7 5, iw.extractLsb' 15 5, iw.extractLsb' 20 5,
        immS iw⟩ := by simp [decode, f, o]
    rw [e] at hd
    exact h2 (congrArg Dec.op (Option.some.inj hd)).symm

/-- And it makes one loop, its fetch. -/
theorem plain_makes_one_loop (s s' : EState) (dc : Dec) (lw : W) (ls : List Loop)
    (h1 : dc.op ≠ .lw) (h2 : dc.op ≠ .sw) (hx : exec true s dc lw = some (s', ls)) :
    ls = [⟨.fetch, s.arch.pc⟩] := by
  obtain ⟨op, rd, rs1, rs2, imm⟩ := dc
  cases op <;> simp only [exec, jumpTo] at hx <;> (repeat' (split at hx)) <;>
    (try simp only [reduceCtorEq, Option.map_some, Option.map_none] at hx) <;>
    (try simp only [Option.some.injEq, Prod.mk.injEq] at hx) <;>
    (try obtain ⟨rfl, rfl⟩ := hx) <;>
    simp_all

/-! ## The instruction -/

/-- ⭐ **WHAT THE CORE DOES WITH A WORD IS THE INSTRUCTION,** for every word in scope: RV32I with
erratum E, `d` being what a load finds in `rdata_r`. -/
theorem doWord_is_the_instruction (a : Arch) (iw d lword : W) (dc : Dec) (s' : EState)
    (ls : List Loop) (hd : decode iw = some dc) (hx : exec true ⟨a, d⟩ dc lword = some (s', ls)) :
    doWord a (iw, d) = s'.arch := by
  by_cases h1 : dc.op = .lw
  · obtain ⟨o, f, rfl⟩ := decode_lw iw dc hd h1
    have m := load3 (atLoad a iw d) 0#8 iw rfl rfl rfl o f
    have t : hi (retire.eval (atLoad a iw d) (clk 0#1 0#8)) = true :=
      (by decide : ∀ q : BitVec 1, hi (wRetire 2#2 3#2 0#1 q) = true) _
    have e := doWord_at (atLoad a iw d) 0#8 iw t (shown_at_load a iw d)
    have g : archOf (step (atLoad a iw d) (clk 0#1 0#8))
        = ⟨a.pc + 4, (a.set (iw.extractLsb' 7 5) d).x⟩ := arch_ext m.1 m.2.1
    simp only [exec] at hx
    split at hx
    · simp only [reduceCtorEq] at hx
    · simp only [Option.some.injEq, Prod.mk.injEq] at hx
      obtain ⟨rfl, -⟩ := hx
      exact e.symm.trans g
  · by_cases h2 : dc.op = .sw
    · obtain ⟨o, f, rfl⟩ := decode_sw iw dc hd h2
      have m := store3d (atStore a iw d) 0#8 iw rfl rfl rfl rfl o f
      have t : hi (retire.eval (atStore a iw d) (clk 0#1 0#8)) = true :=
        (by decide : ∀ q : BitVec 1, hi (wRetire 3#2 3#2 1#1 q) = true) _
      have e := doWord_at (atStore a iw d) 0#8 iw t (shown_at_store a iw d)
      have g : archOf (step (atStore a iw d) (clk 0#1 0#8)) = ⟨a.pc + 4, a.x⟩ :=
        arch_ext m.1 m.2.1
      simp only [exec] at hx
      split at hx
      · simp only [reduceCtorEq] at hx
      · simp only [Option.some.injEq, Prod.mk.injEq] at hx
        obtain ⟨rfl, -⟩ := hx
        exact e.symm.trans g
    · have hl := plain_makes_one_loop ⟨a, d⟩ s' dc lword ls h1 h2 hx
      subst hl
      have w := shown_at_fetch a iw d
      have q : hi (dmem_req.eval (atFetch a iw d) (clk 0#1 (iw.extractLsb' 24 8))) = false := by
        rw [req_wire, w]; exact plain_asks_nothing iw dc hd h1 h2
      have t : hi (retire.eval (atFetch a iw d) (clk 0#1 (iw.extractLsb' 24 8))) = true :=
        (by decide : ∀ q : BitVec 1, hi q = false → hi (wRetire 1#2 3#2 0#1 q) = true) _ q
      have m := fetch3_nonmem (atFetch a iw d) (iw.extractLsb' 24 8) ⟨a, d⟩ s' dc lword rfl rfl rfl
        rfl (by rw [show c_instr.eval (atFetch a iw d) (Model.run (iw.extractLsb' 24 8)) = iw from w]
                exact hd) hx
      have e := doWord_at (atFetch a iw d) (iw.extractLsb' 24 8) iw t w
      have g : archOf (step (atFetch a iw d) (clk 0#1 (iw.extractLsb' 24 8)))
          = ⟨s'.arch.pc, s'.arch.x⟩ := arch_ext m.1 m.2.1
      exact e.symm.trans g

/-! ## Whole runs -/

/-- The specification on one word and what a load finds; `none` when the word is out of scope. The
host's word of the load loop goes only into `lastLoad`, which is dropped, so it is given as 0. -/
def specWord (a : Arch) (e : W × W) : Option Arch :=
  match decode e.1 with
  | none => none
  | some dc => match exec true ⟨a, e.2⟩ dc 0#32 with
    | none => none
    | some r => some r.1.arch

/-- The specification on a list of words, one after the other. -/
def specRun : Arch → List (W × W) → Option Arch
  | a, [] => some a
  | a, e :: l => match specWord a e with
    | none => none
    | some b => specRun b l

theorem specWord_is_doWord {a b : Arch} {e : W × W} (h : specWord a e = some b) :
    doWord a e = b := by
  obtain ⟨iw, d⟩ := e
  unfold specWord at h
  split at h
  · cases h
  · rename_i dc hd
    split at h
    · cases h
    · rename_i r hx
      obtain ⟨s', ls⟩ := r
      cases h
      exact doWord_is_the_instruction a iw d 0#32 dc s' ls hd hx

theorem specRun_is_doWord : ∀ (l : List (W × W)) (a b : Arch), specRun a l = some b →
    l.foldl doWord a = b
  | [], _, _, h => Option.some.inj h
  | e :: l, a, b, h => by
    unfold specRun at h
    split at h
    · cases h
    · rename_i c hc
      show l.foldl doWord (doWord a e) = b
      rw [specWord_is_doWord hc]
      exact specRun_is_doWord l c b h

/-- ⭐⭐ **THE SUBMITTED CHIP EXECUTES THE INSTRUCTIONS IT READS, IN ORDER, EACH ONCE, WHATEVER `sof`
DOES.** After any run from reset, with any register file: the words read are the words that retired
and then at most one in flight; and if those that retired are in scope one after the other, `pc` and
the registers are what RV32I with erratum E makes of them, each load taking the word that stood in
`rdata_r`. -/
theorem any_sof_same_instructions (r0 : BitVec 5 → W) (l : List (BitVec 1 × BitVec 8)) :
    ((logOf r0 l).read = (logOf r0 l).ran.map Prod.fst ++ inFlight (logOf r0 l))
  ∧ (∀ a : Arch, specRun ⟨0#32, r0⟩ (logOf r0 l).ran = some a → archOf (logOf r0 l).now = a) :=
  ⟨(the_chip_runs_what_it_read r0 l).1, fun a h =>
    (the_chip_runs_what_it_read r0 l).2.1.trans (specRun_is_doWord _ _ a h)⟩

/-- The scope is not empty: `addi x1, x0, 5`, `lw x2, 0(x0)` with 77 in `rdata_r`, `beq x1, x1, 16`;
and a byte load is out of it. -/
theorem three_words_in_scope :
    ((specRun ⟨0#32, fun _ => 0#32⟩ [(0x00500093#32, 0#32), (0x00002103#32, 77#32), (0x00108863#32, 0#32)]).map
        fun a => (a.pc, a.get 1, a.get 2)) = some (24#32, 5#32, 77#32)
  ∧ ((specRun ⟨0#32, fun _ => 0#32⟩ [(0x00000103#32, 0#32)]).map fun a => a.pc) = none := by
  decide +kernel

#audit_axioms atFetch atLoad atStore word_of_parts doWord_at shown_at_fetch shown_at_load shown_at_store
#audit_axioms plain_asks_nothing plain_makes_one_loop doWord_is_the_instruction
#audit_axioms specWord specRun specWord_is_doWord specRun_is_doWord any_sof_same_instructions
#audit_axioms three_words_in_scope

end SaltWorks.Silicon.Refine.Sof
