/-
Copyright (c) 2026 Jason Hickey. All rights reserved.
Released under Apache 2.0 license as described in the file LICENSE.
Authors: Jason Hickey, Claude

# ONE CLOCK OF THE BUS ADAPTER, AS A TABLE THAT TWO CHECKERS READ

`BusFSM.lean` transcribes `busadapt8.v` by hand, twice: `stepB` for master's file, `stepSubmitted`
for the one submitted for the chip. This file is what says that the transcriptions are RIGHT.

- **The kernel** checks that each table below is what the model computes, at every state and input.
- **`SaltWorks/Silicon/Sim/busclock/run_one_clock.sh`** reads the same numbers out of this file, puts
  the RTL into every one of those states, gives it one clock, and compares.

So a change of the model turns the build red, a change of the RTL turns the bench red, and a change of
these numbers turns both red. On 2026-12-22 this comparison found three states that can occur and at
which the model disagreed with both RTL files.

**How to read a number:** `32 * word + 8 * kind + 4 * beat + 2 * owed + retire`. `word` is what the pins
carry now (0 the instruction address, 1 the data address, 2 the store's data) and `retire` is the pin
now; `kind` (0 idle, 1 fetch, 2 load, 3 store), `beat` and `owed` are the state after the clock.
**A row** is a state, named at its end. **Its sixteen columns** are `sof`, `loopEnd`, `req`, `we`, each
low before high, `we` fastest.

**What it does not say.** `req` and `we` are inputs here, as they are for the adapter; which instruction
they decode is not in it. The three phases before the last are one case in the model; the bench drives
all three. It does not look at `in_acc`, `instr_r` or `rdata_r`, the adapter's data registers.
-/
import SaltWorks.HDL.BusFSM

namespace SaltWorks.HDL.BusClockTable

open SaltWorks.HDL.BusFSM

def bit (b : Bool) : Nat := if b then 1 else 0

def kindCode : Kind → Nat
  | .idle => 0
  | .fetch => 1
  | .load => 2
  | .store => 3

def wordCode : OutWord → Nat
  | .imemAddr => 0
  | .dmemAddr => 1
  | .dmemWdata => 2

/-- One clock of `stepBR r`, with the two outputs that the model speaks of, as one number. -/
def clockCode (r : BusState → Bool → Bool) (s : BusStateB) (c : Ctrl) (req we : Bool) : Nat :=
  let t := stepBR r s c req we
  32 * wordCode (outWord (proj s)) + 8 * kindCode t.kind + 4 * bit t.beat + 2 * bit t.fetchOwed
    + bit (c.loopEnd && r (proj s) req)

def clockTable (r : BusState → Bool → Bool) : List Nat :=
  allStatesB.flatMap fun s =>
    [false, true].flatMap fun sof => [false, true].flatMap fun loopEnd =>
      [false, true].flatMap fun req => [false, true].map fun we => clockCode r s ⟨sof, loopEnd⟩ req we

-- The two markers are what the bench looks for. Keep them, and keep only numbers between them.

-- TABLE master SaltWorks/Silicon/RTL/busadapt8.v
def masterTable : List Nat :=
  [
    32, 32, 32, 32, 41, 41, 41, 41, 40, 40, 48, 56, 41, 41, 49, 57,  -- idle
    34, 34, 34, 34, 43, 43, 43, 43, 42, 42, 42, 42, 43, 43, 43, 43,  -- idle owed
    36, 36, 36, 36, 41, 41, 41, 41, 40, 40, 48, 56, 41, 41, 49, 57,  -- idle beat
    38, 38, 38, 38, 43, 43, 43, 43, 42, 42, 42, 42, 43, 43, 43, 43,  -- idle beat owed
     8,  8,  8,  8,  9,  9, 16, 24,  8,  8, 16, 24,  9,  9, 16, 24,  -- fetch
    10, 10, 10, 10,  9,  9, 16, 24, 10, 10, 10, 10,  9,  9, 16, 24,  -- fetch owed
    12, 12, 12, 12,  9,  9, 16, 24,  8,  8, 16, 24,  9,  9, 16, 24,  -- fetch beat
    14, 14, 14, 14,  9,  9, 16, 24, 10, 10, 10, 10,  9,  9, 16, 24,  -- fetch beat owed
    48, 48, 48, 48, 52, 52, 52, 52, 40, 40, 48, 56, 40, 40, 48, 56,  -- load
    50, 50, 50, 50, 54, 54, 54, 54, 42, 42, 42, 42, 42, 42, 42, 42,  -- load owed
    52, 52, 52, 52, 43, 43, 43, 43, 40, 40, 48, 56, 43, 43, 43, 43,  -- load beat
    54, 54, 54, 54, 43, 43, 43, 43, 42, 42, 42, 42, 43, 43, 43, 43,  -- load beat owed
    56, 56, 56, 56, 60, 60, 60, 60, 40, 40, 48, 56, 40, 40, 48, 56,  -- store
    58, 58, 58, 58, 62, 62, 62, 62, 42, 42, 42, 42, 42, 42, 42, 42,  -- store owed
    92, 92, 92, 92, 75, 75, 75, 75, 72, 72, 80, 88, 75, 75, 75, 75,  -- store beat
    94, 94, 94, 94, 75, 75, 75, 75, 74, 74, 74, 74, 75, 75, 75, 75  -- store beat owed
  ]
-- END TABLE master

theorem master_table_is_the_model : clockTable retire = masterTable := by decide +kernel

-- TABLE submitted SaltWorks/Silicon/Fabricated/01e19f7/src/busadapt8.v
def submittedTable : List Nat :=
  [
    32, 32, 32, 32, 41, 41, 41, 41, 40, 40, 48, 56, 41, 41, 49, 57,  -- idle
    34, 34, 34, 34, 43, 43, 43, 43, 42, 42, 42, 42, 43, 43, 43, 43,  -- idle owed
    36, 36, 36, 36, 41, 41, 41, 41, 40, 40, 48, 56, 41, 41, 49, 57,  -- idle beat
    38, 38, 38, 38, 43, 43, 43, 43, 42, 42, 42, 42, 43, 43, 43, 43,  -- idle beat owed
     8,  8,  8,  8,  9,  9, 16, 24,  8,  8, 16, 24,  9,  9, 16, 24,  -- fetch
    10, 10, 10, 10,  9,  9, 16, 24, 10, 10, 10, 10,  9,  9, 16, 24,  -- fetch owed
    12, 12, 12, 12,  9,  9, 16, 24,  8,  8, 16, 24,  9,  9, 16, 24,  -- fetch beat
    14, 14, 14, 14,  9,  9, 16, 24, 10, 10, 10, 10,  9,  9, 16, 24,  -- fetch beat owed
    48, 48, 48, 48, 43, 43, 43, 43, 40, 40, 48, 56, 43, 43, 43, 43,  -- load
    50, 50, 50, 50, 43, 43, 43, 43, 42, 42, 42, 42, 43, 43, 43, 43,  -- load owed
    52, 52, 52, 52, 43, 43, 43, 43, 40, 40, 48, 56, 43, 43, 43, 43,  -- load beat
    54, 54, 54, 54, 43, 43, 43, 43, 42, 42, 42, 42, 43, 43, 43, 43,  -- load beat owed
    56, 56, 56, 56, 60, 60, 60, 60, 40, 40, 48, 56, 40, 40, 48, 56,  -- store
    58, 58, 58, 58, 62, 62, 62, 62, 42, 42, 42, 42, 42, 42, 42, 42,  -- store owed
    92, 92, 92, 92, 75, 75, 75, 75, 72, 72, 80, 88, 75, 75, 75, 75,  -- store beat
    94, 94, 94, 94, 75, 75, 75, 75, 74, 74, 74, 74, 75, 75, 75, 75  -- store beat owed
  ]
-- END TABLE submitted

theorem submitted_table_is_the_model : clockTable retireSubmitted = submittedTable := by decide +kernel

/-- Not one table twice: they differ in 16 places, all of them at the end of a load's address loop. -/
theorem the_two_tables_differ : (masterTable.zip submittedTable).countP (fun p => p.1 != p.2) = 16 := by
  decide +kernel

#audit_axioms bit kindCode wordCode clockCode clockTable masterTable submittedTable
#audit_axioms master_table_is_the_model submitted_table_is_the_model the_two_tables_differ

end SaltWorks.HDL.BusClockTable
