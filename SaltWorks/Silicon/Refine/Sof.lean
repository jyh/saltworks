/-
Copyright (c) 2026 Jason Hickey. All rights reserved.
Released under Apache 2.0 license as described in the file LICENSE.
Authors: Jason Hickey, Claude
-/
import SaltWorks.Silicon.Refine.Model
import SaltWorks.HDL.BusSof
import SaltWorks.Tactic.AuditAxioms

/-!
# The submitted chip under any `sof`: it runs the instructions it reads, in order, each once

`Main.lean` proves what the chip does with `sof` low. `HDL/BusSof.lean` proves, for every `sof`, that
no instruction runs twice and none is lost, on a small machine that knows of an instruction only
whether it asks for a transaction. This file joins the two: the machine here is `Model.lean`'s `step`,
core and adapter bit for bit, which a SAT run proves equal to the RTL that was submitted
(`Formal/refine_link/run_link.sh`: every state, every input, `sof` among them).

1. `one_clock`: one clock of the chip, from any state and with any `sof` and any byte, is one clock
   of `BusSof.clock`, for the submitted adapter's retire rule.
2. `the_chip_runs_what_it_read`: from reset, with any register file, for every run of `sof` and of
   bytes: the 32-bit words that retire are the words that were read, in order, each once, but for at
   most one still in flight; and `pc` and the registers are what those words make, one after the other.

**What it does not say.**
* A word is "read" in the last clock of a fetch, when the adapter has its four bytes. Which address
  stood at the pins for them is not said here, nor what stands at the pins at any time.
* Of a load it says which word was in `rdata_r` when it retired, and not where that word came from.
* "What those words make" is `doWord`, the model's own core. That it is the instruction is
  `SofSpec.lean`.
* Nothing says that a word in flight ever retires: with `sof` high in every clock no loop ends.
* Of two equal words the lists cannot say which of them retired; `word_balance` can, clock by clock.
* `rst_n` is high in every clock after the reset edge.
-/

namespace SaltWorks.Silicon.Refine.Sof

open SaltWorks.Silicon.Refine.Model
open SaltWorks.HDL.BusFSM (BusStateB staleB retireSubmitted)
open SaltWorks.HDL.BusSof (Cyc clock avail shown retires occurs)

/-! ## The chip's state, as the small machine sees it -/

/-- The wire is high. -/
def hi (b : BitVec 1) : Bool := decide (b = 1#1)

def kindOf (v : BitVec 2) : HDL.BusFSM.Kind :=
  if v = 1#2 then .fetch else if v = 2#2 then .load else if v = 3#2 then .store else .idle

def phaseOf (v : BitVec 2) : HDL.BusCycle.Phase :=
  if v = 0#2 then .p0 else if v = 1#2 then .p1 else if v = 2#2 then .p2 else .p3

/-- What the adapter learns of an instruction word: `req`, it is `lw` or `sw`; `we`, it is `sw`. -/
def memOf (iw : W) : HDL.BusCycle.Dec :=
  { req := decide (iw.extractLsb' 12 3 = 2#3 ∧ (iw.extractLsb' 0 7 = 3#7 ∨ iw.extractLsb' 0 7 = 35#7))
  , we := decide (iw.extractLsb' 12 3 = 2#3 ∧ iw.extractLsb' 0 7 = 35#7) }

/-- One cycle's inputs, `rst_n` high. -/
abbrev clk (s : BitVec 1) (b : BitVec 8) : In := ⟨1#1, s, b⟩

/-- The byte at the pins and the three before it. In the last clock of a fetch it is the word read. -/
def wordIn (σ : St) (b : BitVec 8) : W := (b ++ σ.inAcc.extractLsb' 0 24).setWidth 32

/-- `fin` is history and not a flop: the word in `instr_r` has retired. -/
def abst (σ : St) (fin : Bool) : Cyc :=
  { bus := ⟨kindOf σ.kind, hi σ.storeBeat, hi σ.fetchOwed⟩
  , phase := phaseOf σ.phase
  , held := memOf σ.instrR
  , finished := fin }

def seen (σ : St) (s : BitVec 1) (b : BitVec 8) : HDL.BusSof.In := ⟨hi s, memOf (wordIn σ b)⟩

def finNext (σ : St) (s : BitVec 1) (b : BitVec 8) (fin : Bool) : Bool :=
  hi (retire.eval σ (clk s b)) || (!hi (instr_avail.eval σ (clk s b)) && fin)

/-! ## The adapter's control, as functions of the few bits it reads

`q` and `w` are the core's two decode wires. These repeat `Model.lean`'s expressions; that they are
the same is `rfl`, in the lemmas after them, so nothing here is a second transcription to trust. -/

abbrev wire (p : Prop) [Decidable p] : BitVec 1 := if p then 1 else 0
abbrev pick {n : Nat} (c : BitVec 1) (x y : BitVec n) : BitVec n := if c = 1 then x else y

def wAvail (k p : BitVec 2) : BitVec 1 := wire (k = 1#2) &&& wire (p = 3#2)

def wRetire (k p : BitVec 2) (b q : BitVec 1) : BitVec 1 :=
  wire (p = 3#2) &&&
    pick (wire (k = 1#2)) (~~~q) (pick (wire (k = 2#2)) 1#1 (pick (wire (k = 3#2)) b 1#1))

def wMemRetire (k p : BitVec 2) (b q : BitVec 1) : BitVec 1 :=
  (wire (p = 3#2) &&& wRetire k p b q) &&& (wire (k = 3#2) ||| wire (k = 2#2))

def wStale (k p : BitVec 2) (b o q : BitVec 1) : BitVec 1 :=
  (o ||| wMemRetire k p b q) &&& (~~~(wAvail k p))

def wPhase (p : BitVec 2) (s : BitVec 1) : BitVec 2 := pick (~~~1#1) 0#2 (pick s 0#2 (p + 1#2))

def wOwed (k p : BitVec 2) (b o q : BitVec 1) : BitVec 1 :=
  pick (~~~1#1) 0#1 (pick (wAvail k p) 0#1 (pick (wMemRetire k p b q) 1#1 o))

def wKind (k p : BitVec 2) (b o s q w : BitVec 1) : BitVec 2 :=
  pick (~~~1#1) 1#2 (pick s (pick ((~~~(wStale k p b o q)) &&& q) (pick w 3#2 2#2) 1#2)
    (pick (wire (p = 3#2)) (pick (wRetire k p b q) 1#2 (pick (wire (k = 1#2)) (pick w 3#2 2#2) k)) k))

def wBeat (k p : BitVec 2) (b s q : BitVec 1) : BitVec 1 :=
  pick (~~~1#1) 0#1 (pick s 0#1
    (pick (wire (p = 3#2)) (pick (wRetire k p b q) 0#1 (pick (wire (k = 1#2)) 0#1 1#1)) b))

theorem avail_wire (σ : St) (s : BitVec 1) (b : BitVec 8) :
    instr_avail.eval σ (clk s b) = wAvail σ.kind σ.phase := rfl

theorem retire_wire (σ : St) (s : BitVec 1) (b : BitVec 8) :
    retire.eval σ (clk s b)
      = wRetire σ.kind σ.phase σ.storeBeat (dmem_req.eval σ (clk s b)) := rfl

theorem phase_flop (σ : St) (s : BitVec 1) (b : BitVec 8) :
    n_phase.eval σ (clk s b) = wPhase σ.phase s := rfl

theorem owed_flop (σ : St) (s : BitVec 1) (b : BitVec 8) :
    n_fetchOwed.eval σ (clk s b)
      = wOwed σ.kind σ.phase σ.storeBeat σ.fetchOwed (dmem_req.eval σ (clk s b)) := rfl

theorem kind_flop (σ : St) (s : BitVec 1) (b : BitVec 8) :
    n_kind.eval σ (clk s b)
      = wKind σ.kind σ.phase σ.storeBeat σ.fetchOwed s (dmem_req.eval σ (clk s b))
          (dmem_we.eval σ (clk s b)) := rfl

theorem beat_flop (σ : St) (s : BitVec 1) (b : BitVec 8) :
    n_storeBeat.eval σ (clk s b)
      = wBeat σ.kind σ.phase σ.storeBeat s (dmem_req.eval σ (clk s b)) := rfl

/-- **THE FINITE HEART:** at all 512 settings of those nine bits, the chip's control does what the
adapter of `BusFSM.lean` does. -/
theorem wires_are_the_adapter : ∀ (k p : BitVec 2) (b o s q w : BitVec 1),
    (⟨kindOf (wKind k p b o s q w), hi (wBeat k p b s q), hi (wOwed k p b o q)⟩ : BusStateB)
        = HDL.BusFSM.stepBR retireSubmitted ⟨kindOf k, hi b, hi o⟩
            ⟨hi s, phaseOf p == HDL.BusCycle.Phase.p3⟩ (hi q) (hi w)
    ∧ phaseOf (wPhase p s) = (if hi s then HDL.BusCycle.Phase.p0 else (phaseOf p).succ)
    ∧ hi (wAvail k p)
        = HDL.BusFSM.instrAvailB ⟨kindOf k, hi b, hi o⟩ (phaseOf p == HDL.BusCycle.Phase.p3)
    ∧ hi (wRetire k p b q)
        = ((phaseOf p == HDL.BusCycle.Phase.p3) && retireSubmitted ⟨kindOf k, hi b⟩ (hi q)) := by
  decide +kernel

/-! ## The word that the core sees -/

theorem hi_ite {α β : Type} (f : α → β) (a : BitVec 1) (x y : α) :
    f (if a = 1#1 then x else y) = if hi a then f x else f y := by
  by_cases h : a = 1#1
  · have h' : hi a = true := decide_eq_true h
    rw [if_pos h, if_pos h']
  · have h' : ¬ hi a = true := fun e => h (of_decide_eq_true e)
    rw [if_neg h, if_neg h']

theorem not_reset : ¬ ((~~~1#1 : BitVec 1) = 1) := by decide

/-- `c_instr`: the word that has just come in, in the last clock of a fetch; else `instr_r`. -/
theorem word_shown (σ : St) (s : BitVec 1) (b : BitVec 8) :
    c_instr.eval σ (clk s b)
      = if hi (instr_avail.eval σ (clk s b)) then wordIn σ b else σ.instrR := by
  have h : c_instr.eval σ (clk s b)
      = if instr_avail.eval σ (clk s b) = 1#1 then wordIn σ b else σ.instrR := rfl
  exact h.trans (hi_ite (fun v => v) (instr_avail.eval σ (clk s b)) (wordIn σ b) σ.instrR)

/-- And that is what `instr_r` holds after the clock. -/
theorem word_kept (σ : St) (s : BitVec 1) (b : BitVec 8) :
    n_instrR.eval σ (clk s b) = c_instr.eval σ (clk s b) := by
  have h : ∀ k p : BitVec 2, (wire (p = 3#2) &&& wire (k = 1#2)) = wAvail k p := by decide
  show (if (~~~1#1 : BitVec 1) = 1 then 0#32 else
      if (wire (σ.phase = 3#2) &&& wire (σ.kind = 1#2)) = 1 then wordIn σ b else σ.instrR)
    = if wAvail σ.kind σ.phase = 1 then wordIn σ b else σ.instrR
  rw [if_neg not_reset, h]

theorem req_wire (σ : St) (x : In) :
    hi (dmem_req.eval σ x) = (memOf (c_instr.eval σ x)).req := by
  have h : ∀ (f : BitVec 3) (op : BitVec 7),
      hi ((wire (op = 3#7) &&& wire (f = 2#3)) ||| (wire (op = 35#7) &&& wire (f = 2#3)))
        = decide (f = 2#3 ∧ (op = 3#7 ∨ op = 35#7)) := by decide +kernel
  exact h ((c_instr.eval σ x).extractLsb' 12 3) ((c_instr.eval σ x).extractLsb' 0 7)

theorem we_wire (σ : St) (x : In) :
    hi (dmem_we.eval σ x) = (memOf (c_instr.eval σ x)).we := by
  have h : ∀ (f : BitVec 3) (op : BitVec 7),
      hi (wire (op = 35#7) &&& wire (f = 2#3)) = decide (f = 2#3 ∧ op = 35#7) := by decide +kernel
  exact h ((c_instr.eval σ x).extractLsb' 12 3) ((c_instr.eval σ x).extractLsb' 0 7)

/-! ## One clock -/

theorem avail_is (σ : St) (s : BitVec 1) (b : BitVec 8) (fin : Bool) :
    hi (instr_avail.eval σ (clk s b)) = avail (abst σ fin) :=
  (wires_are_the_adapter σ.kind σ.phase σ.storeBeat σ.fetchOwed 0#1 0#1 0#1).2.2.1

theorem shown_is (σ : St) (s : BitVec 1) (b : BitVec 8) (fin : Bool) :
    memOf (c_instr.eval σ (clk s b)) = shown (abst σ fin) (memOf (wordIn σ b)) := by
  rw [word_shown σ s b, avail_is σ s b fin]
  show memOf (if avail (abst σ fin) = true then wordIn σ b else σ.instrR)
    = if avail (abst σ fin) = true then memOf (wordIn σ b) else memOf σ.instrR
  cases avail (abst σ fin) <;> rfl

theorem retire_is (σ : St) (s : BitVec 1) (b : BitVec 8) (fin : Bool) :
    hi (retire.eval σ (clk s b)) = retires retireSubmitted (abst σ fin) (memOf (wordIn σ b)) := by
  have h := (wires_are_the_adapter σ.kind σ.phase σ.storeBeat σ.fetchOwed 0#1
    (dmem_req.eval σ (clk s b)) 0#1).2.2.2
  rw [req_wire σ (clk s b), shown_is σ s b fin] at h
  exact h

theorem cyc_ext : ∀ {a b : Cyc}, a.bus = b.bus → a.phase = b.phase → a.held = b.held →
    a.finished = b.finished → a = b
  | ⟨_, _, _, _⟩, ⟨_, _, _, _⟩, rfl, rfl, rfl, rfl => rfl

/-- ⭐ **ONE CLOCK OF THE CHIP IS ONE CLOCK OF THE SMALL MACHINE,** from every state, reached or not,
with every `sof` and every byte. -/
theorem one_clock (σ : St) (s : BitVec 1) (b : BitVec 8) (fin : Bool) :
    abst (step σ (clk s b)) (finNext σ s b fin)
      = clock staleB retireSubmitted (abst σ fin) (seen σ s b) := by
  have h := wires_are_the_adapter σ.kind σ.phase σ.storeBeat σ.fetchOwed s
    (dmem_req.eval σ (clk s b)) (dmem_we.eval σ (clk s b))
  have h1 := h.1
  rw [req_wire σ (clk s b), we_wire σ (clk s b), shown_is σ s b fin] at h1
  rw [← kind_flop σ s b, ← beat_flop σ s b, ← owed_flop σ s b] at h1
  have h2 := h.2.1
  rw [← phase_flop σ s b] at h2
  have L1 : (abst (step σ (clk s b)) (finNext σ s b fin)).bus
      = ⟨kindOf (n_kind.eval σ (clk s b)), hi (n_storeBeat.eval σ (clk s b)),
          hi (n_fetchOwed.eval σ (clk s b))⟩ := rfl
  have R1 : (clock staleB retireSubmitted (abst σ fin) (seen σ s b)).bus
      = HDL.BusFSM.stepBR retireSubmitted ⟨kindOf σ.kind, hi σ.storeBeat, hi σ.fetchOwed⟩
          ⟨hi s, phaseOf σ.phase == HDL.BusCycle.Phase.p3⟩
          (shown (abst σ fin) (memOf (wordIn σ b))).req
          (shown (abst σ fin) (memOf (wordIn σ b))).we := rfl
  have L2 : (abst (step σ (clk s b)) (finNext σ s b fin)).phase
      = phaseOf (n_phase.eval σ (clk s b)) := rfl
  have R2 : (clock staleB retireSubmitted (abst σ fin) (seen σ s b)).phase
      = (if hi s then HDL.BusCycle.Phase.p0 else (phaseOf σ.phase).succ) := rfl
  apply cyc_ext
  · exact L1.trans (h1.trans R1.symm)
  · exact L2.trans (h2.trans R2.symm)
  · exact (congrArg memOf (word_kept σ s b)).trans (shown_is σ s b fin)
  · show (hi (retire.eval σ (clk s b)) || (!hi (instr_avail.eval σ (clk s b)) && fin))
      = (retires retireSubmitted (abst σ fin) (memOf (wordIn σ b)) || (!avail (abst σ fin) && fin))
    rw [retire_is σ s b fin, avail_is σ s b fin]

theorem occurs_next {σ : St} {fin : Bool} (h : occurs (abst σ fin) = true) (s : BitVec 1)
    (b : BitVec 8) : occurs (abst (step σ (clk s b)) (finNext σ s b fin)) = true := by
  rw [one_clock]
  exact HDL.BusSof.imp_of (HDL.BusSof.eachIn_all
    (HDL.BusSof.eachCyc_all HDL.BusSof.occurs_at_reset_and_is_kept.2.2 (abst σ fin)) (seen σ s b)) h

/-! ## The words -/

/-- In every state that occurs: when a new word is there, the word before it has retired; and a word
that retires from `instr_r` had not retired before. -/
theorem no_second_time : (HDL.BusSof.eachCyc fun c => HDL.BusSof.eachIn fun i =>
    !occurs c || ((!avail c || c.finished)
      && (avail c || (!retires retireSubmitted c i.word || !c.finished)))) = true := by
  decide +kernel

theorem balance (w ir : W) : ∀ (A R fin : Bool),
    ((!A || fin) && (A || (!R || !fin))) = true →
      (if fin then [] else [ir]) ++ (if A then [w] else [])
        = (if R then [if A then w else ir] else [])
          ++ (if (R || (!A && fin)) then [] else [if A then w else ir])
  | true, true, true, _ => rfl
  | true, true, false, h => absurd h (by decide)
  | true, false, true, _ => rfl
  | true, false, false, h => absurd h (by decide)
  | false, true, true, h => absurd h (by decide)
  | false, true, false, _ => rfl
  | false, false, true, _ => rfl
  | false, false, false, _ => rfl

/-- One clock, from a state that occurs: what was in flight and what is read now, is what retires now
and what is in flight after. -/
theorem word_balance (σ : St) (fin : Bool) (s : BitVec 1) (b : BitVec 8)
    (ho : occurs (abst σ fin) = true) :
    (if fin then [] else [σ.instrR])
        ++ (if hi (instr_avail.eval σ (clk s b)) then [wordIn σ b] else [])
      = (if hi (retire.eval σ (clk s b)) then [c_instr.eval σ (clk s b)] else [])
        ++ (if finNext σ s b fin then [] else [n_instrR.eval σ (clk s b)]) := by
  have f : ((!avail (abst σ fin) || fin) && (avail (abst σ fin)
      || (!retires retireSubmitted (abst σ fin) (memOf (wordIn σ b)) || !fin))) = true :=
    HDL.BusSof.imp_of (HDL.BusSof.eachIn_all
      (HDL.BusSof.eachCyc_all no_second_time (abst σ fin)) (seen σ s b)) ho
  rw [← avail_is σ s b fin, ← retire_is σ s b fin] at f
  rw [word_kept σ s b, word_shown σ s b]
  exact balance (wordIn σ b) σ.instrR _ _ _ f

/-! ## What a word does to `pc` and the registers -/

def archOf (σ : St) : Arch := ⟨σ.pc, σ.regs⟩

/-- `iw` is in `instr_r` and `d` in `rdata_r`. The bus has kind 0, which is no loop, in phase 3: there
every word retires, a load and a store too. -/
def atRest (a : Arch) (iw d : W) : St := ⟨a.pc, a.x, 3#2, 0#2, 0#1, 0#1, 0#32, iw, d⟩

/-- **WHAT THE CORE DOES WITH ONE WORD:** `e.1` retires, with `e.2` in `rdata_r`. -/
def doWord (a : Arch) (e : W × W) : Arch := archOf (step (atRest a e.1 e.2) (clk 0#1 0#8))

theorem shown_at_rest (a : Arch) (iw d : W) : c_instr.eval (atRest a iw d) (clk 0#1 0#8) = iw := by
  have h : ¬ hi (wAvail 0#2 3#2) = true := by decide
  exact (word_shown (atRest a iw d) 0#1 0#8).trans (if_neg h)

theorem retires_at_rest (a : Arch) (iw d : W) :
    retire.eval (atRest a iw d) (clk 0#1 0#8) = 1#1 :=
  (by decide : ∀ q : BitVec 1, wRetire 0#2 3#2 0#1 q = 1#1) (dmem_req.eval (atRest a iw d) (clk 0#1 0#8))

/-- An expression of `Model.lean` that looks at the state through the word shown, `pc`, the registers
and `rdata_r`, and through nothing else. -/
inductive Reads : {n : Nat} → Ex n → Prop where
  | word : Reads c_instr
  | lit {n : Nat} (v : BitVec n) : Reads (.lit v)
  | pc : Reads (.sig .pc)
  | rdata : Reads (.sig .rdataR)
  | rf {i : Ex 5} : Reads i → Reads (.rf i)
  | add {n : Nat} {a b : Ex n} : Reads a → Reads b → Reads (.add a b)
  | sub {n : Nat} {a b : Ex n} : Reads a → Reads b → Reads (.sub a b)
  | band {n : Nat} {a b : Ex n} : Reads a → Reads b → Reads (.band a b)
  | bor {n : Nat} {a b : Ex n} : Reads a → Reads b → Reads (.bor a b)
  | bxor {n : Nat} {a b : Ex n} : Reads a → Reads b → Reads (.bxor a b)
  | eq {n : Nat} {a b : Ex n} : Reads a → Reads b → Reads (.eq a b)
  | ult {n : Nat} {a b : Ex n} : Reads a → Reads b → Reads (.ult a b)
  | slt {n : Nat} {a b : Ex n} : Reads a → Reads b → Reads (.slt a b)
  | shl {n : Nat} {a : Ex n} {b : Ex 5} : Reads a → Reads b → Reads (.shl a b)
  | lshr {n : Nat} {a : Ex n} {b : Ex 5} : Reads a → Reads b → Reads (.lshr a b)
  | ashr {n : Nat} {a : Ex n} {b : Ex 5} : Reads a → Reads b → Reads (.ashr a b)
  | bnot {n : Nat} {a : Ex n} : Reads a → Reads (.bnot a)
  | mux {n : Nat} {c : Ex 1} {a b : Ex n} : Reads c → Reads a → Reads b → Reads (.mux c a b)
  | ext {n : Nat} {a : Ex n} (lo len : Nat) : Reads a → Reads (.ext a lo len)
  | cat {m n : Nat} {a : Ex m} {b : Ex n} : Reads a → Reads b → Reads (.cat a b)
  | zext {m : Nat} {a : Ex m} (n : Nat) : Reads a → Reads (.zext a n)
  | sext {m : Nat} {a : Ex m} (n : Nat) : Reads a → Reads (.sext a n)

theorem both {α β γ : Type} (f : α → β → γ) {a a' : α} {b b' : β} (h : a = a') (g : b = b') :
    f a b = f a' b' := by rw [h, g]

/-- Two states that agree on those four give such an expression one value. -/
theorem reads_same {σ σ' : St} {x x' : In} (hc : c_instr.eval σ x = c_instr.eval σ' x')
    (hp : σ.pc = σ'.pc) (hr : σ.regs = σ'.regs) (hd : σ.rdataR = σ'.rdataR) {n : Nat} {e : Ex n}
    (h : Reads e) : e.eval σ x = e.eval σ' x' := by
  induction h with
  | word => exact hc
  | lit v => rfl
  | pc => exact hp
  | rdata => exact hd
  | rf _ g => exact both (fun (r : BitVec 5 → W) i => r i) hr g
  | add _ _ g h => exact both (fun u v => u + v) g h
  | sub _ _ g h => exact both (fun u v => u - v) g h
  | band _ _ g h => exact both (fun u v => u &&& v) g h
  | bor _ _ g h => exact both (fun u v => u ||| v) g h
  | bxor _ _ g h => exact both (fun u v => u ^^^ v) g h
  | eq _ _ g h => exact both (fun u v => if u = v then (1 : BitVec 1) else 0) g h
  | ult _ _ g h => exact both (fun u v => if u.ult v then (1 : BitVec 1) else 0) g h
  | slt _ _ g h => exact both (fun u v => if u.slt v then (1 : BitVec 1) else 0) g h
  | shl _ _ g h => exact both (fun u v => u <<< v.toNat) g h
  | lshr _ _ g h => exact both (fun u v => u >>> v.toNat) g h
  | ashr _ _ g h => exact both (fun u v => u.sshiftRight v.toNat) g h
  | bnot _ g => exact congrArg (fun u => ~~~u) g
  | mux _ _ _ g h i =>
    exact both (fun f v => f v) (both (fun (c : BitVec 1) u v => if c = 1 then u else v) g h) i
  | ext lo len _ g => exact congrArg (fun u => u.extractLsb' lo len) g
  | cat _ _ g h => exact both (fun u v => u ++ v) g h
  | zext n _ g => exact congrArg (fun u => u.setWidth n) g
  | sext n _ g => exact congrArg (fun u => u.signExtend n) g

/-- Walk the expression, stopping at the word. -/
macro "walk" : tactic => `(tactic| repeat' first
  | exact Reads.word | exact Reads.lit _ | exact Reads.pc | exact Reads.rdata
  | apply Reads.mux | apply Reads.eq | apply Reads.band | apply Reads.bor | apply Reads.ext
  | apply Reads.zext | apply Reads.sext | apply Reads.cat | apply Reads.bnot | apply Reads.rf
  | apply Reads.add | apply Reads.sub | apply Reads.bxor | apply Reads.shl | apply Reads.lshr
  | apply Reads.slt | apply Reads.ult)

theorem reads_pc_next : Reads pc_next := by walk
theorem reads_rd : Reads rd := by walk
theorem reads_reg_we : Reads reg_we := by walk
theorem reads_wb_val : Reads wb_val := by walk

theorem arch_next (σ : St) (x : In) : archOf (step σ x) = ⟨n_pc.eval σ x, fun j =>
    if rf_we.eval σ x = 1 ∧ j = rd.eval σ x then wb_val.eval σ x else σ.regs j⟩ := rfl

theorem pc_flop (σ : St) (s : BitVec 1) (b : BitVec 8) :
    n_pc.eval σ (clk s b)
      = if retire.eval σ (clk s b) = 1#1 then pc_next.eval σ (clk s b) else σ.pc := by
  show (if (~~~1#1 : BitVec 1) = 1 then 0#32 else
    if retire.eval σ (clk s b) = 1#1 then pc_next.eval σ (clk s b) else σ.pc) = _
  exact if_neg not_reset

theorem write_wire (σ : St) (x : In) : rf_we.eval σ x
    = ((retire.eval σ x &&& reg_we.eval σ x) &&& (~~~(wire (rd.eval σ x = 0#5)))) := rfl

theorem arch_ext : ∀ {p q : W} {f g : BitVec 5 → W}, p = q → f = g → (⟨p, f⟩ : Arch) = ⟨q, g⟩
  | _, _, _, _, rfl, rfl => rfl

theorem arch_same (σ σ' : St) (s s' : BitVec 1) (b b' : BitVec 8)
    (hc : c_instr.eval σ (clk s b) = c_instr.eval σ' (clk s' b'))
    (hp : σ.pc = σ'.pc) (hr : σ.regs = σ'.regs) (hd : σ.rdataR = σ'.rdataR)
    (ht : retire.eval σ (clk s b) = retire.eval σ' (clk s' b')) :
    archOf (step σ (clk s b)) = archOf (step σ' (clk s' b')) := by
  have c1 := reads_same hc hp hr hd reads_pc_next
  have c2 := reads_same hc hp hr hd reads_rd
  have c3 := reads_same hc hp hr hd reads_reg_we
  have c4 := reads_same hc hp hr hd reads_wb_val
  have e1 : n_pc.eval σ (clk s b) = n_pc.eval σ' (clk s' b') := by
    rw [pc_flop σ s b, pc_flop σ' s' b', ht, c1, hp]
  have e2 : rf_we.eval σ (clk s b) = rf_we.eval σ' (clk s' b') := by
    rw [write_wire σ, write_wire σ', ht, c3, c2]
  rw [arch_next σ, arch_next σ', e1, e2, c2, c4, hr]

/-- ⭐ **`pc` AND THE REGISTERS MOVE WHEN A WORD RETIRES, BY THAT WORD, AND AT NO OTHER TIME.** -/
theorem arch_step (σ : St) (s : BitVec 1) (b : BitVec 8) :
    archOf (step σ (clk s b))
      = if hi (retire.eval σ (clk s b))
        then doWord (archOf σ) (c_instr.eval σ (clk s b), σ.rdataR) else archOf σ := by
  by_cases h : retire.eval σ (clk s b) = 1#1
  · have h' : hi (retire.eval σ (clk s b)) = true := decide_eq_true h
    rw [if_pos h']
    exact arch_same σ (atRest (archOf σ) (c_instr.eval σ (clk s b)) σ.rdataR) s 0#1 b 0#8
      (shown_at_rest _ _ _).symm rfl rfl rfl (h.trans (retires_at_rest _ _ _).symm)
  · have h' : ¬ hi (retire.eval σ (clk s b)) = true := fun e => h (of_decide_eq_true e)
    have r0 : retire.eval σ (clk s b) = 0#1 :=
      (by decide : ∀ v : BitVec 1, ¬ v = 1#1 → v = 0#1) _ h
    have z : rf_we.eval σ (clk s b) = 0#1 := by
      rw [write_wire σ, r0]
      exact (by decide : ∀ u v : BitVec 1, ((0#1 &&& u) &&& v) = 0#1) _ _
    rw [if_neg h']
    exact (arch_next σ (clk s b)).trans (arch_ext ((pc_flop σ s b).trans (if_neg h))
      (funext fun j => if_neg fun e => absurd (z.symm.trans e.1) (by decide)))

/-! ## Whole runs -/

/-- A run that writes down each word it reads, and each word that retires with what stood in
`rdata_r` then. -/
structure Log where
  now  : St
  fin  : Bool
  read : List W
  ran  : List (W × W)

def logStep (t : Log) (i : BitVec 1 × BitVec 8) : Log :=
  { now := step t.now (clk i.1 i.2)
  , fin := finNext t.now i.1 i.2 t.fin
  , read := t.read ++ (if hi (instr_avail.eval t.now (clk i.1 i.2)) then [wordIn t.now i.2] else [])
  , ran := t.ran ++ (if hi (retire.eval t.now (clk i.1 i.2))
      then [(c_instr.eval t.now (clk i.1 i.2), t.now.rdataR)] else []) }

/-- From the state that the reset edge leaves, with register file `r0`. An input is `sof` and a byte. -/
def logOf (r0 : BitVec 5 → W) (l : List (BitVec 1 × BitVec 8)) : Log :=
  l.foldl logStep ⟨core32bus.reset r0, true, [], []⟩

/-- The word that has been read and has not retired. -/
def inFlight (t : Log) : List W := if t.fin then [] else [t.now.instrR]

/-- The log watches the chip and does not change it. -/
theorem log_now : ∀ (l : List (BitVec 1 × BitVec 8)) (t : Log),
    (l.foldl logStep t).now = l.foldl (fun σ i => step σ (clk i.1 i.2)) t.now
  | [], _ => rfl
  | i :: l, t => log_now l (logStep t i)

theorem map_ite (c : Bool) (e : W × W) :
    (if c then [e] else []).map Prod.fst = if c then [e.1] else [] := by cases c <;> rfl

theorem log_balance (t : Log) (i : BitVec 1 × BitVec 8) (ho : occurs (abst t.now t.fin) = true)
    (h : t.read = t.ran.map Prod.fst ++ inFlight t) :
    (logStep t i).read = (logStep t i).ran.map Prod.fst ++ inFlight (logStep t i) := by
  have e := word_balance t.now t.fin i.1 i.2 ho
  show t.read ++ (if hi (instr_avail.eval t.now (clk i.1 i.2)) then [wordIn t.now i.2] else [])
    = (t.ran ++ (if hi (retire.eval t.now (clk i.1 i.2))
          then [(c_instr.eval t.now (clk i.1 i.2), t.now.rdataR)] else [])).map Prod.fst
      ++ (if finNext t.now i.1 i.2 t.fin then [] else [n_instrR.eval t.now (clk i.1 i.2)])
  rw [List.map_append, map_ite, h, List.append_assoc, List.append_assoc]
  exact congrArg (fun r => t.ran.map Prod.fst ++ r) e

theorem words_run : ∀ (l : List (BitVec 1 × BitVec 8)) (t : Log),
    occurs (abst t.now t.fin) = true → t.read = t.ran.map Prod.fst ++ inFlight t →
      (l.foldl logStep t).read
        = (l.foldl logStep t).ran.map Prod.fst ++ inFlight (l.foldl logStep t)
  | [], _, _, h => h
  | i :: l, t, ho, h => words_run l (logStep t i) (occurs_next ho i.1 i.2) (log_balance t i ho h)

theorem arch_run (a : Arch) : ∀ (l : List (BitVec 1 × BitVec 8)) (t : Log),
    archOf t.now = t.ran.foldl doWord a →
      archOf (l.foldl logStep t).now = (l.foldl logStep t).ran.foldl doWord a
  | [], _, h => h
  | i :: l, t, h => arch_run a l (logStep t i) (by
      show archOf (step t.now (clk i.1 i.2))
        = (t.ran ++ (if hi (retire.eval t.now (clk i.1 i.2))
            then [(c_instr.eval t.now (clk i.1 i.2), t.now.rdataR)] else [])).foldl doWord a
      rw [arch_step t.now i.1 i.2, List.foldl_append, ← h]
      cases hi (retire.eval t.now (clk i.1 i.2)) <;> rfl)

theorem occurs_at_reset (r0 : BitVec 5 → W) : occurs (abst (core32bus.reset r0) true) = true := by
  have h : occurs ⟨⟨kindOf 1#2, hi 0#1, hi 0#1⟩, phaseOf 0#2, memOf 0#32, true⟩ = true := by
    decide +kernel
  exact h

/-- ⭐⭐ **THE SUBMITTED CHIP RUNS WHAT IT READ, IN ORDER, EACH WORD ONCE, WHATEVER `sof` DOES.** After
any run from reset, with any register file:
1. the words read are the words that retired, in the same order, and then at most one in flight;
2. `pc` and the registers are what the retired words make of `pc = 0` and that register file;
3. the run is the chip's own. -/
theorem the_chip_runs_what_it_read (r0 : BitVec 5 → W) (l : List (BitVec 1 × BitVec 8)) :
    ((logOf r0 l).read = (logOf r0 l).ran.map Prod.fst ++ inFlight (logOf r0 l))
  ∧ (archOf (logOf r0 l).now = (logOf r0 l).ran.foldl doWord ⟨0#32, r0⟩)
  ∧ ((logOf r0 l).now
      = l.foldl (fun σ i => step σ (clk i.1 i.2)) (core32bus.reset r0)) :=
  ⟨words_run l ⟨core32bus.reset r0, true, [], []⟩ (occurs_at_reset r0) rfl,
   arch_run ⟨0#32, r0⟩ l ⟨core32bus.reset r0, true, [], []⟩ rfl,
   log_now l ⟨core32bus.reset r0, true, [], []⟩⟩

/-! ## Controls -/

/-- ⛔ **WITHOUT THE BIT THE LOAD'S LOOP COMES AGAIN.** `lw x0, 0(x0)` has retired and is still in `instr_r`; the
fetch of the next word is at its first clock, and `sof` comes. With `fetch_owed` high the next loop is
a fetch; with it low it is the load. -/
theorem the_bit_decides :
    (fun owed => n_kind.eval ⟨4#32, fun _ => 0#32, 0#2, 1#2, 0#1, owed, 0#32, 0x2003#32, 0#32⟩
      (clk 1#1 0#8)) 1#1 = 1#2
  ∧ (fun owed => n_kind.eval ⟨4#32, fun _ => 0#32, 0#2, 1#2, 0#1, owed, 0#32, 0x2003#32, 0#32⟩
      (clk 1#1 0#8)) 0#1 = 2#2 := by
  decide +kernel

/-- `doWord` does something: `addi x1, x0, 5`, then `lw x2, 0(x0)` with 77 in `rdata_r`, then
`beq x1, x1, 16`. -/
theorem three_words :
    (fun a : Arch => (a.pc, a.get 1, a.get 2))
      ([(0x00500093#32, 0#32), (0x00002103#32, 77#32), (0x00108863#32, 0#32)].foldl doWord
        ⟨0#32, fun _ => 0#32⟩) = (24#32, 5#32, 77#32) := by
  decide +kernel

#audit_axioms hi kindOf phaseOf memOf wordIn abst seen finNext
#audit_axioms avail_wire retire_wire phase_flop owed_flop kind_flop beat_flop wires_are_the_adapter
#audit_axioms hi_ite word_shown word_kept req_wire we_wire avail_is shown_is retire_is cyc_ext one_clock
#audit_axioms occurs_next no_second_time balance word_balance
#audit_axioms shown_at_rest retires_at_rest both reads_same reads_pc_next reads_rd reads_reg_we reads_wb_val arch_next pc_flop write_wire arch_same arch_step
#audit_axioms log_now log_balance words_run arch_run occurs_at_reset the_chip_runs_what_it_read
#audit_axioms the_bit_decides three_words
#audit_axioms clk wire pick wAvail wRetire wMemRetire wStale wPhase wOwed wKind wBeat not_reset
#audit_axioms archOf atRest doWord Reads arch_ext Log logStep logOf inFlight map_ite

end SaltWorks.Silicon.Refine.Sof
