/-
Copyright (c) 2026 Jason Hickey. All rights reserved.
Released under Apache 2.0 license as described in the file LICENSE.
Authors: Jason Hickey, Claude

# WHAT `sof` DOES TO THE INSTRUCTIONS: NOTHING IS RUN TWICE, AND NOTHING IS LOST

`sof` can be high in any clock. `busadapt8.v` then sets its phase to 0 and chooses the loop's kind
from the decode of the instruction it holds. If that instruction has already retired, choosing from
it runs it a second time. `fetch_owed` is the repair.

`BusFSM.lean` has the bit and no instruction; `BusCycle.lean` has the decode and no bit. So neither
can say what the bit is FOR. This file has both, one clock at a time: the adapter's state of
`BusFSM` (`stepBR`, for master's adapter and for the submitted one), the phase, the decode of the
word in `instr_r`, and one thing the RTL does not have, `finished`: that word has retired.

**What is proved, for both adapters, from reset, for every run of `sof` and of words:**
1. `fetch_owed` is high exactly while the word held is a load or a store that has retired
   (`fetch_owed_is_exactly_a_finished_load_or_store`).
2. The instructions that retire are the instructions that were read, in order, each once, but for at
   most one still in flight (`what_retires_is_what_was_read`). An instruction is two bits here, whether
   it asks for a transaction and which, so two equal lists alone would not tell one load from the
   next. What makes it EACH ONCE is `every_clock_balances`: in every clock, from every state that
   occurs, what retires is the word in flight or the word read in that clock, and nothing else.

**(1) is not "exactly while the decode is stale".** After a plain instruction the word held is
finished too and the bit stays low (`a_finished_plain_instruction_leaves_the_bit_low`). That is
harmless: such a word asks for no transaction, so choosing from it gives a fetch.

**What it does not say.** An instruction counts here when it retires; what stands at the pins before
that is not in the model, nor are addresses, data, or a reset in mid-run. At the pins a loop can start
again. Nor does it say that a word in flight ever retires: with `sof` high in every clock no loop
ends. That the model is right
about the RTL is not proved here: `Sim/busclock/run_sof_clock.sh` drives both designs, core and
adapter, through the tables at the end.
-/
import SaltWorks.HDL.BusCycle

namespace SaltWorks.HDL.BusSof

open SaltWorks.HDL.BusFSM
open SaltWorks.HDL.BusCycle (Dec Phase rederive)

/-! ## The machine -/

abbrev RetireRule := BusState → Bool → Bool

/-- What the realign arm asks before it trusts the decode: rule, state, loop end, `req`. The RTL's
is `staleB`, `(fetch_owed || mem_retire_now) && !instr_avail`. It is a parameter so that the
controls below can take a term out of it. -/
abbrev Guard := RetireRule → BusStateB → Bool → Bool → Bool

/-- One clock of the adapter, with the guard as a parameter. -/
def stepWith (g : Guard) (r : RetireRule) (s : BusStateB) (c : Ctrl) (req we : Bool) : BusStateB :=
  if c.sof then
    { kind := if !g r s c.loopEnd req && req then (if we then .store else .load) else .fetch
    , beat := false, fetchOwed := owedB r s c.loopEnd req }
  else if c.loopEnd then nextBR r s req we
  else s

/-- With the RTL's guard it IS the adapter of `BusFSM.lean`, by definition. -/
theorem stepWith_staleB_is_the_adapter (r : RetireRule) (s : BusStateB) (c : Ctrl) (req we : Bool) :
    stepWith staleB r s c req we = stepBR r s c req we := rfl

/-- The adapter's registers, as far as `sof` is concerned, and `finished`. -/
structure Cyc where
  bus   : BusStateB
  phase : Phase
  /-- The decode of `instr_r`. -/
  held  : Dec
  /-- The word in `instr_r` has retired. **Not a register of the RTL:** it is history. At reset it
  is true, for there is nothing to run. -/
  finished : Bool
  deriving Repr, DecidableEq, Inhabited

/-- One clock's input: `sof`, and the decode of the word that the last four bytes make up. It
matters only in the last phase of a fetch. -/
structure In where
  sof  : Bool
  word : Dec
  deriving Repr, DecidableEq, Inhabited

def loopEnd (c : Cyc) : Bool := c.phase == Phase.p3

/-- `instr_avail`: the new word is there, in this clock. -/
def avail (c : Cyc) : Bool := instrAvailB c.bus (loopEnd c)

/-- `c_instr`, as a decode: the new word when it is there, else `instr_r`. It is also what `instr_r`
holds after the clock. -/
def shown (c : Cyc) (w : Dec) : Dec := if avail c then w else c.held

/-- The `retire` pin. `sof` is not in it. -/
def retires (r : RetireRule) (c : Cyc) (w : Dec) : Bool :=
  loopEnd c && r (proj c.bus) (shown c w).req

def clock (g : Guard) (r : RetireRule) (c : Cyc) (i : In) : Cyc :=
  { bus   := stepWith g r c.bus ⟨i.sof, loopEnd c⟩ (shown c i.word).req (shown c i.word).we
  , phase := if i.sof then Phase.p0 else c.phase.succ
  , held  := shown c i.word
  , finished := retires r c i.word || (!avail c && c.finished) }

/-- After reset: a fetch, `instr_r = 0`, whose decode asks for nothing. -/
def reset : Cyc := ⟨⟨.fetch, false, false⟩, Phase.p0, ⟨false, false⟩, true⟩

def run (g : Guard) (r : RetireRule) (c : Cyc) (l : List In) : Cyc := l.foldl (clock g r) c

/-! ## "For every state", as a computation with a proof that it covers every state

The kernel evaluates these; the lemmas turn the answer into a `∀`. They are written out because the
library's versions use `propext`, and nothing else in this file needs an axiom. -/

theorem ff_tt {p : Prop} (h : false = true) : p := absurd h (by decide)

theorem and_l : ∀ {a b : Bool}, (a && b) = true → a = true
  | true, _, _ => rfl
  | false, _, h => ff_tt h

theorem and_r : ∀ {a b : Bool}, (a && b) = true → b = true
  | true, _, h => h
  | false, _, h => ff_tt h

theorem imp_of : ∀ {a b : Bool}, (!a || b) = true → a = true → b = true
  | true, _, h, _ => h
  | false, _, _, h => ff_tt h

theorem app_assoc : ∀ a b c : List Dec, (a ++ b) ++ c = a ++ (b ++ c)
  | [], _, _ => rfl
  | x :: a, b, c => congrArg (List.cons x) (app_assoc a b c)

def eachBool (p : Bool → Bool) : Bool := p false && p true
def eachKind (p : Kind → Bool) : Bool := p .idle && (p .fetch && (p .load && p .store))
def eachPhase (p : Phase → Bool) : Bool :=
  p Phase.p0 && (p Phase.p1 && (p Phase.p2 && p Phase.p3))
def eachDec (p : Dec → Bool) : Bool := eachBool fun q => eachBool fun w => p ⟨q, w⟩

/-- All 512 states. -/
def eachCyc (p : Cyc → Bool) : Bool :=
  eachKind fun k => eachBool fun b => eachBool fun o => eachPhase fun ph => eachDec fun h =>
    eachBool fun d => p ⟨⟨k, b, o⟩, ph, h, d⟩

/-- All 8 inputs. -/
def eachIn (p : In → Bool) : Bool := eachBool fun s => eachDec fun w => p ⟨s, w⟩

theorem eachBool_all {p : Bool → Bool} (h : eachBool p = true) : ∀ b, p b = true
  | false => and_l h
  | true => and_r h

theorem eachKind_all {p : Kind → Bool} (h : eachKind p = true) : ∀ k, p k = true
  | .idle => and_l h
  | .fetch => and_l (and_r h)
  | .load => and_l (and_r (and_r h))
  | .store => and_r (and_r (and_r h))

theorem eachPhase_all {p : Phase → Bool} (h : eachPhase p = true) : ∀ f, p f = true
  | .p0 => and_l h
  | .p1 => and_l (and_r h)
  | .p2 => and_l (and_r (and_r h))
  | .p3 => and_r (and_r (and_r h))

theorem eachDec_all {p : Dec → Bool} (h : eachDec p = true) : ∀ d, p d = true
  | ⟨q, w⟩ => eachBool_all (eachBool_all h q) w

theorem eachCyc_all {p : Cyc → Bool} (h : eachCyc p = true) : ∀ c, p c = true
  | ⟨⟨k, b, o⟩, ph, d, n⟩ =>
    eachBool_all (eachDec_all (eachPhase_all (eachBool_all (eachBool_all (eachKind_all h k) b) o) ph) d) n

theorem eachIn_all {p : In → Bool} (h : eachIn p = true) : ∀ i, p i = true
  | ⟨s, w⟩ => eachDec_all (eachBool_all h s) w

/-! ## The states that occur -/

/-- **WHAT EVERY REACHED STATE LOOKS LIKE.** The loop is a fetch if the word held is finished, and
that word's own transaction if it is not; the bit is high exactly when a finished word asks for a
transaction; there is a data beat only while a word is unfinished; and an unfinished word is a load
or a store, for a plain one retires in the clock in which it is read. -/
def occurs (c : Cyc) : Bool :=
  (c.bus.kind == (if c.finished then Kind.fetch else rederive c.held))
    && (c.bus.fetchOwed == (c.finished && c.held.req))
    && (!c.bus.beat || !c.finished)
    && (c.finished || c.held.req)

/-- Every clock, from every state that occurs and under every input, ends in one that occurs. -/
def kept (g : Guard) (r : RetireRule) : Bool :=
  eachCyc fun c => eachIn fun i => !occurs c || occurs (clock g r c i)

theorem occurs_at_reset_and_is_kept :
    occurs reset = true ∧ kept staleB retire = true ∧ kept staleB retireSubmitted = true := by
  decide +kernel

theorem occurs_run {g : Guard} {r : RetireRule} (h : kept g r = true) :
    ∀ (l : List In) (c : Cyc), occurs c = true → occurs (run g r c l) = true
  | [], _, hc => hc
  | i :: l, c, hc => occurs_run h l (clock g r c i) (imp_of (eachIn_all (eachCyc_all h c) i) hc)

def allCyc : List Cyc :=
  [Kind.idle, .fetch, .load, .store].flatMap fun k => [false, true].flatMap fun b =>
    [false, true].flatMap fun o => [Phase.p0, .p1, .p2, .p3].flatMap fun ph =>
      BusCycle.allDec.flatMap fun h => [false, true].map fun d => ⟨⟨k, b, o⟩, ph, h, d⟩

/-- An input as a digit: `4 * sof + 2 * req + we`. -/
def inOf (n : Nat) : In := ⟨n / 4 == 1, ⟨n / 2 % 2 == 1, n % 2 == 1⟩⟩

/-- The states of a run from reset, the first one included. -/
def visited (r : RetireRule) : Cyc → List Nat → List Cyc
  | c, [] => [c]
  | c, n :: l => c :: visited r (clock staleB r c (inOf n)) l

/-- **`occurs` IS NOT TOO WIDE:** 32 of the 512 states satisfy it, and one run of 31 clocks from
reset goes through all of them on master's adapter. On the submitted one a run of 27 clocks goes
through 28; the other four are a load's data loop, which it does not have. That NO run reaches those
four is not stated here. -/
theorem every_state_that_occurs_is_reached :
    (allCyc.filter occurs).length = 32
  ∧ ((allCyc.filter occurs).filter fun c => !(visited retire reset
      [0,0,0,1, 0,0,0,2, 0,0,0,0, 0,0,0,0, 0,0,0,3, 0,0,0,0, 0,0,0,0, 0,0,0]).contains c) = []
  ∧ ((allCyc.filter occurs).filter fun c => !(visited retireSubmitted reset
      [0,0,0,1, 0,0,0,2, 0,0,0,0, 0,0,0,3, 0,0,0,0, 0,0,0,0, 0,0,0]).contains c).map (·.bus)
        = List.replicate 4 (⟨.load, true, false⟩ : BusStateB) := by
  decide +kernel

/-! ## What the bit means -/

theorem eq_of_beq_bool : ∀ {a b : Bool}, (a == b) = true → a = b
  | true, true, _ => rfl
  | false, false, _ => rfl
  | true, false, h => ff_tt h
  | false, true, h => ff_tt h

theorem owed_of_occurs {c : Cyc} (h : occurs c = true) :
    c.bus.fetchOwed = (c.finished && c.held.req) :=
  eq_of_beq_bool (and_r (and_l (and_l h)))

/-- ⭐ **`fetch_owed` IS HIGH EXACTLY WHILE THE WORD HELD IS A LOAD OR A STORE THAT HAS RETIRED,**
after every run from reset, on master's adapter and on the submitted one. -/
theorem fetch_owed_is_exactly_a_finished_load_or_store (l : List In) :
    ((run staleB retire reset l).bus.fetchOwed
      = ((run staleB retire reset l).finished && (run staleB retire reset l).held.req))
  ∧ ((run staleB retireSubmitted reset l).bus.fetchOwed
      = ((run staleB retireSubmitted reset l).finished && (run staleB retireSubmitted reset l).held.req)) :=
  ⟨owed_of_occurs (occurs_run occurs_at_reset_and_is_kept.2.1 l _ occurs_at_reset_and_is_kept.1),
   owed_of_occurs (occurs_run occurs_at_reset_and_is_kept.2.2 l _ occurs_at_reset_and_is_kept.1)⟩

/-- ⛔ **AND NOT "WHILE THE DECODE IS STALE":** one loop after reset a plain instruction has been read
and has retired, and the bit is low. The second part is the control, a store: high. -/
theorem a_finished_plain_instruction_leaves_the_bit_low :
    ((fun c : Cyc => (c.finished, c.held, c.bus.fetchOwed))
      (run staleB retire reset (List.replicate 4 ⟨false, ⟨false, false⟩⟩))
        = (true, (⟨false, false⟩ : Dec), false))
  ∧ ((fun c : Cyc => (c.finished, c.held, c.bus.fetchOwed))
      (run staleB retire reset (List.replicate 12 ⟨false, ⟨true, true⟩⟩))
        = (true, (⟨true, true⟩ : Dec), true)) := by
  decide +kernel

/-- **THE GUARD IS THE REGISTER'S NEXT VALUE:** `stale_decode` in a clock is what `fetch_owed` is after
it, at all sixteen states. So the guard asks the same question one clock early, and that is why the
retiring clock needs its own term: the register is not high yet. -/
theorem the_guard_is_the_registers_next_value :
    (allStatesB.all fun s => [false, true].all fun e => [false, true].all fun req =>
      staleB retire s e req == owedB retire s e req) = true
  ∧ (allStatesB.all fun s => [false, true].all fun e => [false, true].all fun req =>
      staleB retireSubmitted s e req == owedB retireSubmitted s e req) = true := by
  decide +kernel

/-! ## What the bit is for -/

/-- The word that is held and has not retired. -/
def inFlight (c : Cyc) : List Dec := if c.finished then [] else [c.held]

def readNow (c : Cyc) (i : In) : List Dec := if avail c then [i.word] else []

def retiredNow (r : RetireRule) (c : Cyc) (i : In) : List Dec :=
  if retires r c i.word then [shown c i.word] else []

/-- A run that writes down each word it reads and each word that retires. -/
structure Log where
  now     : Cyc
  read    : List Dec
  retired : List Dec

def logStep (g : Guard) (r : RetireRule) (t : Log) (i : In) : Log :=
  { now := clock g r t.now i
  , read := t.read ++ readNow t.now i
  , retired := t.retired ++ retiredNow r t.now i }

def logOf (g : Guard) (r : RetireRule) (l : List In) : Log := l.foldl (logStep g r) ⟨reset, [], []⟩

/-- The log watches the run and does not change it. -/
theorem log_now (g : Guard) (r : RetireRule) :
    ∀ (l : List In) (t : Log), (l.foldl (logStep g r) t).now = run g r t.now l
  | [], _ => rfl
  | i :: l, t => log_now g r l (logStep g r t i)

/-- One clock's share of the law: what was in flight and what is read now, is what retires now and
what is in flight after. -/
def balances (g : Guard) (r : RetireRule) : Bool :=
  eachCyc fun c => eachIn fun i => !occurs c ||
    decide (inFlight c ++ readNow c i = retiredNow r c i ++ inFlight (clock g r c i))

theorem every_clock_balances :
    balances staleB retire = true ∧ balances staleB retireSubmitted = true := by
  decide +kernel

theorem law_run {g : Guard} {r : RetireRule} (hk : kept g r = true) (hb : balances g r = true) :
    ∀ (l : List In) (t : Log), occurs t.now = true → t.read = t.retired ++ inFlight t.now →
      (l.foldl (logStep g r) t).read
        = (l.foldl (logStep g r) t).retired ++ inFlight (l.foldl (logStep g r) t).now
  | [], _, _, h => h
  | i :: l, t, ho, h =>
    law_run hk hb l (logStep g r t i) (imp_of (eachIn_all (eachCyc_all hk t.now) i) ho) (by
      have e := of_decide_eq_true (imp_of (eachIn_all (eachCyc_all hb t.now) i) ho)
      show t.read ++ readNow t.now i
        = (t.retired ++ retiredNow r t.now i) ++ inFlight (clock g r t.now i)
      rw [h, app_assoc, e, app_assoc])

/-- ⭐⭐ **THE INSTRUCTIONS THAT RETIRE ARE THE INSTRUCTIONS THAT WERE READ, IN ORDER, EACH ONCE,** but
for at most one that is still in flight: after every run from reset, whatever `sof` does in it, on
master's adapter and on the submitted one. The lists hold decodes, two bits a word; that no word
retires twice in place of another is `every_clock_balances`, clock by clock. -/
theorem what_retires_is_what_was_read (l : List In) :
    ((logOf staleB retire l).read
      = (logOf staleB retire l).retired ++ inFlight (logOf staleB retire l).now)
  ∧ ((logOf staleB retireSubmitted l).read
      = (logOf staleB retireSubmitted l).retired ++ inFlight (logOf staleB retireSubmitted l).now) :=
  ⟨law_run occurs_at_reset_and_is_kept.2.1 every_clock_balances.1 l _
     occurs_at_reset_and_is_kept.1 rfl,
   law_run occurs_at_reset_and_is_kept.2.2 every_clock_balances.2 l _
     occurs_at_reset_and_is_kept.1 rfl⟩

/-! ## The controls: each term of the guard is needed for that law -/

/-- The realign arm before `fetch_owed`: it always trusts the decode. -/
def noGuard : Guard := fun _ _ _ _ => false
/-- The first version of the repair, without `mem_retire_now`. -/
def noRetireTerm : Guard := fun _ s e _ => s.fetchOwed && !instrAvailB s e
/-- Without `fetch_owed`: only the clock in which a load or a store retires is guarded. -/
def noOwedTerm : Guard := fun r s e req => memRetireB r s e req && !instrAvailB s e
/-- Without `!instr_avail`: the owed fetch is held in its last phase too. -/
def noPhaseTerm : Guard := fun r s e req => s.fetchOwed || memRetireB r s e req
/-- It never trusts the decode: `sof` always starts a fetch. -/
def neverTrust : Guard := fun _ _ _ _ => true

/-- A load is read; `n` clocks later `sof` comes, with `w` as the word at the pins; then two plain
loops. -/
def pulse (n : Nat) (w : Dec) : List In :=
  List.replicate 4 ⟨false, ⟨true, false⟩⟩ ++ List.replicate n ⟨false, ⟨false, false⟩⟩
    ++ [⟨true, w⟩] ++ List.replicate 8 ⟨false, ⟨false, false⟩⟩

def lawful (g : Guard) (r : RetireRule) (l : List In) : Bool :=
  decide ((logOf g r l).read = (logOf g r l).retired ++ inFlight (logOf g r l).now)

/-- ⛔ **EACH WRONG GUARD BREAKS THE LAW ON A RUN FROM RESET, AND THE RTL'S KEEPS IT ON ALL FOUR.**
Columns: `sof` one clock after the load retires · in the clock in which it retires · in the last
phase of the owed fetch, where a store is being read · in the load's first loop.
Rows: no guard (the finished load runs again) · no `mem_retire_now` (the same, at the retiring edge) ·
no `fetch_owed` (the same, one clock later) · no `!instr_avail` (the store is lost) · never trust the
decode (the load or the store is lost) · the RTL's. Master's load retires 8 clocks after it is read,
the submitted one's 4. -/
theorem each_term_of_the_guard_is_needed :
    ([noGuard, noRetireTerm, noOwedTerm, noPhaseTerm, neverTrust, staleB].map fun g =>
      [pulse 8 ⟨false, false⟩, pulse 7 ⟨false, false⟩, pulse 11 ⟨true, true⟩, pulse 0 ⟨false, false⟩].map
        (lawful g retire))
      = [ [false, false, true,  true]
        , [true,  false, true,  true]
        , [false, true,  true,  true]
        , [true,  true,  false, true]
        , [true,  true,  false, false]
        , [true,  true,  true,  true] ]
  ∧ ([noGuard, noRetireTerm, noOwedTerm, noPhaseTerm, neverTrust, staleB].map fun g =>
      [pulse 4 ⟨false, false⟩, pulse 3 ⟨false, false⟩, pulse 7 ⟨true, true⟩, pulse 0 ⟨false, false⟩].map
        (lawful g retireSubmitted))
      = [ [false, false, true,  true]
        , [true,  false, true,  true]
        , [false, true,  true,  true]
        , [true,  true,  false, true]
        , [true,  true,  false, false]
        , [true,  true,  true,  true] ] := by
  decide +kernel

/-! ## One clock of the core and the adapter together, as a table that the bench reads too

The kernel checks that the table is what `clock staleB` computes; `Sim/busclock/run_sof_clock.sh`
puts the whole design (`plane32bus`) into each state and compares. **A number** is `kind + 4 * beat +
8 * owed + 16 * phase + 64 * held + 256 * retire`: `kind` as in `BusClockTable.lean`, `held` 0 a plain
word, 1 a load, 2 a store; all of them after the clock, but `retire`, the pin in it. **A row** is a
state of the bus, named at its end. **Its eighteen columns:** the word held (plain, load, store), `sof`
(low, high), the word that arrives (plain, load, store), the last fastest. -/

def heldCode (d : Dec) : Nat := if d.req then (if d.we then 2 else 1) else 0
def phaseCode : Phase → Nat
  | .p0 => 0
  | .p1 => 1
  | .p2 => 2
  | .p3 => 3
def kindNo : Kind → Nat
  | .idle => 0
  | .fetch => 1
  | .load => 2
  | .store => 3
def bitNo (b : Bool) : Nat := if b then 1 else 0

def sofCode (r : RetireRule) (c : Cyc) (i : In) : Nat :=
  let n := clock staleB r c i
  kindNo n.bus.kind + 4 * bitNo n.bus.beat + 8 * bitNo n.bus.fetchOwed + 16 * phaseCode n.phase
    + 64 * heldCode n.held + 256 * bitNo (retires r c i.word)

/-- The three decodes that the core can make: `dmem_we` never without `dmem_req`. -/
def coreDecs : List Dec := [⟨false, false⟩, ⟨true, false⟩, ⟨true, true⟩]

def sofTable (r : RetireRule) : List Nat :=
  [(⟨.fetch, false, false⟩ : BusStateB), ⟨.fetch, false, true⟩, ⟨.load, false, false⟩,
   ⟨.load, true, false⟩, ⟨.store, false, false⟩, ⟨.store, true, false⟩].flatMap fun s =>
    [Phase.p0, .p1, .p2, .p3].flatMap fun p => coreDecs.flatMap fun h =>
      [false, true].flatMap fun sof => coreDecs.map fun w => sofCode r ⟨s, p, h, false⟩ ⟨sof, w⟩

-- The markers are what the bench looks for. Keep them, and keep only numbers between them.

-- SOFTABLE master SaltWorks/Silicon/RTL
def masterSof : List Nat :=
  [
     17,  17,  17,   1,   1,   1,  81,  81,  81,  66,  66,  66, 145, 145, 145, 131, 131, 131,  -- fetch, phase 0
     33,  33,  33,   1,   1,   1,  97,  97,  97,  66,  66,  66, 161, 161, 161, 131, 131, 131,  -- fetch, phase 1
     49,  49,  49,   1,   1,   1, 113, 113, 113,  66,  66,  66, 177, 177, 177, 131, 131, 131,  -- fetch, phase 2
    257,  66, 131, 257,  66, 131, 257,  66, 131, 257,  66, 131, 257,  66, 131, 257,  66, 131,  -- fetch, phase 3
     25,  25,  25,   9,   9,   9,  89,  89,  89,  73,  73,  73, 153, 153, 153, 137, 137, 137,  -- fetch owed, phase 0
     41,  41,  41,   9,   9,   9, 105, 105, 105,  73,  73,  73, 169, 169, 169, 137, 137, 137,  -- fetch owed, phase 1
     57,  57,  57,   9,   9,   9, 121, 121, 121,  73,  73,  73, 185, 185, 185, 137, 137, 137,  -- fetch owed, phase 2
    257,  66, 131, 257,  66, 131, 257,  66, 131, 257,  66, 131, 257,  66, 131, 257,  66, 131,  -- fetch owed, phase 3
     18,  18,  18,   1,   1,   1,  82,  82,  82,  66,  66,  66, 146, 146, 146, 131, 131, 131,  -- load, phase 0
     34,  34,  34,   1,   1,   1,  98,  98,  98,  66,  66,  66, 162, 162, 162, 131, 131, 131,  -- load, phase 1
     50,  50,  50,   1,   1,   1, 114, 114, 114,  66,  66,  66, 178, 178, 178, 131, 131, 131,  -- load, phase 2
      6,   6,   6,   1,   1,   1,  70,  70,  70,  66,  66,  66, 134, 134, 134, 131, 131, 131,  -- load, phase 3
     22,  22,  22,   1,   1,   1,  86,  86,  86,  66,  66,  66, 150, 150, 150, 131, 131, 131,  -- load beat, phase 0
     38,  38,  38,   1,   1,   1, 102, 102, 102,  66,  66,  66, 166, 166, 166, 131, 131, 131,  -- load beat, phase 1
     54,  54,  54,   1,   1,   1, 118, 118, 118,  66,  66,  66, 182, 182, 182, 131, 131, 131,  -- load beat, phase 2
    265, 265, 265, 265, 265, 265, 329, 329, 329, 329, 329, 329, 393, 393, 393, 393, 393, 393,  -- load beat, phase 3
     19,  19,  19,   1,   1,   1,  83,  83,  83,  66,  66,  66, 147, 147, 147, 131, 131, 131,  -- store, phase 0
     35,  35,  35,   1,   1,   1,  99,  99,  99,  66,  66,  66, 163, 163, 163, 131, 131, 131,  -- store, phase 1
     51,  51,  51,   1,   1,   1, 115, 115, 115,  66,  66,  66, 179, 179, 179, 131, 131, 131,  -- store, phase 2
      7,   7,   7,   1,   1,   1,  71,  71,  71,  66,  66,  66, 135, 135, 135, 131, 131, 131,  -- store, phase 3
     23,  23,  23,   1,   1,   1,  87,  87,  87,  66,  66,  66, 151, 151, 151, 131, 131, 131,  -- store beat, phase 0
     39,  39,  39,   1,   1,   1, 103, 103, 103,  66,  66,  66, 167, 167, 167, 131, 131, 131,  -- store beat, phase 1
     55,  55,  55,   1,   1,   1, 119, 119, 119,  66,  66,  66, 183, 183, 183, 131, 131, 131,  -- store beat, phase 2
    265, 265, 265, 265, 265, 265, 329, 329, 329, 329, 329, 329, 393, 393, 393, 393, 393, 393  -- store beat, phase 3
  ]
-- END SOFTABLE master

theorem master_sof_table_is_the_model : sofTable retire = masterSof := by decide +kernel

-- SOFTABLE submitted SaltWorks/Silicon/Fabricated/01e19f7/src
def submittedSof : List Nat :=
  [
     17,  17,  17,   1,   1,   1,  81,  81,  81,  66,  66,  66, 145, 145, 145, 131, 131, 131,  -- fetch, phase 0
     33,  33,  33,   1,   1,   1,  97,  97,  97,  66,  66,  66, 161, 161, 161, 131, 131, 131,  -- fetch, phase 1
     49,  49,  49,   1,   1,   1, 113, 113, 113,  66,  66,  66, 177, 177, 177, 131, 131, 131,  -- fetch, phase 2
    257,  66, 131, 257,  66, 131, 257,  66, 131, 257,  66, 131, 257,  66, 131, 257,  66, 131,  -- fetch, phase 3
     25,  25,  25,   9,   9,   9,  89,  89,  89,  73,  73,  73, 153, 153, 153, 137, 137, 137,  -- fetch owed, phase 0
     41,  41,  41,   9,   9,   9, 105, 105, 105,  73,  73,  73, 169, 169, 169, 137, 137, 137,  -- fetch owed, phase 1
     57,  57,  57,   9,   9,   9, 121, 121, 121,  73,  73,  73, 185, 185, 185, 137, 137, 137,  -- fetch owed, phase 2
    257,  66, 131, 257,  66, 131, 257,  66, 131, 257,  66, 131, 257,  66, 131, 257,  66, 131,  -- fetch owed, phase 3
     18,  18,  18,   1,   1,   1,  82,  82,  82,  66,  66,  66, 146, 146, 146, 131, 131, 131,  -- load, phase 0
     34,  34,  34,   1,   1,   1,  98,  98,  98,  66,  66,  66, 162, 162, 162, 131, 131, 131,  -- load, phase 1
     50,  50,  50,   1,   1,   1, 114, 114, 114,  66,  66,  66, 178, 178, 178, 131, 131, 131,  -- load, phase 2
    265, 265, 265, 265, 265, 265, 329, 329, 329, 329, 329, 329, 393, 393, 393, 393, 393, 393,  -- load, phase 3
     22,  22,  22,   1,   1,   1,  86,  86,  86,  66,  66,  66, 150, 150, 150, 131, 131, 131,  -- load beat, phase 0
     38,  38,  38,   1,   1,   1, 102, 102, 102,  66,  66,  66, 166, 166, 166, 131, 131, 131,  -- load beat, phase 1
     54,  54,  54,   1,   1,   1, 118, 118, 118,  66,  66,  66, 182, 182, 182, 131, 131, 131,  -- load beat, phase 2
    265, 265, 265, 265, 265, 265, 329, 329, 329, 329, 329, 329, 393, 393, 393, 393, 393, 393,  -- load beat, phase 3
     19,  19,  19,   1,   1,   1,  83,  83,  83,  66,  66,  66, 147, 147, 147, 131, 131, 131,  -- store, phase 0
     35,  35,  35,   1,   1,   1,  99,  99,  99,  66,  66,  66, 163, 163, 163, 131, 131, 131,  -- store, phase 1
     51,  51,  51,   1,   1,   1, 115, 115, 115,  66,  66,  66, 179, 179, 179, 131, 131, 131,  -- store, phase 2
      7,   7,   7,   1,   1,   1,  71,  71,  71,  66,  66,  66, 135, 135, 135, 131, 131, 131,  -- store, phase 3
     23,  23,  23,   1,   1,   1,  87,  87,  87,  66,  66,  66, 151, 151, 151, 131, 131, 131,  -- store beat, phase 0
     39,  39,  39,   1,   1,   1, 103, 103, 103,  66,  66,  66, 167, 167, 167, 131, 131, 131,  -- store beat, phase 1
     55,  55,  55,   1,   1,   1, 119, 119, 119,  66,  66,  66, 183, 183, 183, 131, 131, 131,  -- store beat, phase 2
    265, 265, 265, 265, 265, 265, 329, 329, 329, 329, 329, 329, 393, 393, 393, 393, 393, 393  -- store beat, phase 3
  ]
-- END SOFTABLE submitted

theorem submitted_sof_table_is_the_model : sofTable retireSubmitted = submittedSof := by decide +kernel

#audit_axioms stepWith stepWith_staleB_is_the_adapter loopEnd avail shown retires clock reset run
#audit_axioms ff_tt and_l and_r imp_of app_assoc eachBool_all eachKind_all eachPhase_all eachDec_all eachCyc_all eachIn_all
#audit_axioms occurs kept occurs_at_reset_and_is_kept occurs_run
#audit_axioms visited every_state_that_occurs_is_reached
#audit_axioms eq_of_beq_bool owed_of_occurs fetch_owed_is_exactly_a_finished_load_or_store
#audit_axioms a_finished_plain_instruction_leaves_the_bit_low the_guard_is_the_registers_next_value
#audit_axioms log_now balances every_clock_balances law_run what_retires_is_what_was_read
#audit_axioms lawful each_term_of_the_guard_is_needed
#audit_axioms sofCode sofTable masterSof submittedSof master_sof_table_is_the_model submitted_sof_table_is_the_model

end SaltWorks.HDL.BusSof
