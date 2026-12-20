/-
  The composed core sorts: the statement with its step count pinned, and with no hypothesis left.

  WHAT THIS FILE PROVES. `core_sorts_every_input`: for every eight words `v`, the composed core `CorePlace.core`, started from the
  entry state that holds `v` and fed the sort program by `nextRom`, has the sorted permutation of `v` in its eight data registers at
  some cycle `K ≤ 120` and at every later cycle. It has no hypothesis. `core_sorts_pinned` is the form for any word source, and
  `sorts_of_C4_pinned` the form for any circuit that satisfies C4.

  WHY IT IS NEEDED. Seven earlier statements have the shape
      ∃ K, K ≤ 120 ∧ ∀ N, K ≤ N → FeedsProgram batcherSort ws s K → SortsTo …
  (`cycles_sort`, `sorts_of_C4`, `sorts_of_fieldwise` in `Stack/Program.lean`; `cycles_sort_scoped`, `core_sorts` and their clock forms
  in `HDL/CoreSorts.lean`). `K` is chosen by the statement and only `K ≤ 120` is said of it. `FeedsProgram … 0` asks that word 0 is
  refused by the decoder and `FeedsProgram … 1` that word 0 is an encoded instruction, so at least one of them is false for every
  stream, and choosing that `K` satisfies the statement whatever its conclusion says (`any_conclusion`; each of the seven has its
  receipt below, its own statement proved with no hypothesis used). Their proofs do build the
  halting count; the statements do not export it. They are true, and nothing here says a proof is wrong. Cite this file's forms.

  Exporting the halt alone would not do: `runFor` stays halted, so `K = 120` would satisfy it, and there the stream contract fails
  whenever the program stops earlier (`halt_alone_is_still_free`). The count has to be the FIRST halt (`HaltsFirstAt`).

  THE LIMIT IS THE ONE IN `CoreSorts.lean`: the object is `CorePlace.core`, the Lean-composed circuit. It is not `core32.v`, and no
  theorem relates the two. The model sorts; the die is not proved to.
-/
import SaltWorks.HDL.CoreSorts

namespace SaltWorks.HDL.CoreSortsPinned

open SaltWorks.ISA SaltWorks.Stack SaltWorks.Stack.Program
open SaltWorks.HDL.StallShape SaltWorks.HDL.MemFreeScope SaltWorks.HDL.R9BPositiveHalf
open SaltWorks.HDL.CorePlace SaltWorks.HDL.CoreSorts

/-! ### The seven earlier statements hold whatever they conclude -/

/-- The stream contract fails at count 0 or at count 1, for every program, stream and state. -/
theorem feeds_fails_at_zero_or_one (code : List Instr) (ws : Nat → Word) (s : St) :
    ¬ FeedsProgram code ws s 0 ∨ ¬ FeedsProgram code ws s 1 := by
  by_cases h : decode (ws 0) = none
  · right; rintro ⟨h1, _⟩
    obtain ⟨i, _, hi⟩ := h1 0 (by omega)
    rw [hi, decode_encode] at h; cases h
  · left; rintro ⟨_, h2⟩; exact h (h2 0 (Nat.le_refl 0))

/-- The earlier shape, with any guard `G` and any conclusion `C`. -/
theorem any_conclusion (code : List Instr) (ws : Nat → Word) (s : St) (G : Nat → Nat → Prop) (C : Nat → Prop) :
    ∃ K, K ≤ 120 ∧ ∀ N, G K N → FeedsProgram code ws s K → C N := by
  rcases feeds_fails_at_zero_or_one code ws s with h | h
  · exact ⟨0, by omega, fun _ _ hf => absurd hf h⟩
  · exact ⟨1, by omega, fun _ _ hf => absurd hf h⟩

/-- Receipt: `sorts_of_C4`, its own statement, with `C4 c`, `EntryLoaded` and `MemFree` unused. -/
theorem sorts_of_C4_free : type_of% @sorts_of_C4 := by
  intro c _ nextW pad ins v _ _
  exact any_conclusion _ _ _ (fun K N => K ≤ N)
    (fun N => SortsTo (List.ofFn v) (dataRegs.map (SaltWorks.HDL.decQ (cycles (cycOfCirc c nextW pad) N ins)).get))

/-- Receipt: `core_sorts`, its own statement, with `EntryLoaded` and `MemFree` unused. -/
theorem core_sorts_free : type_of% @core_sorts := by
  intro nextW pad ins v _ _
  exact any_conclusion _ _ _ (fun K N => K ≤ stepsIn (fun _ => false) (cycOfCirc core nextW pad) ins N)
    (fun N => SortsTo (List.ofFn v) (dataRegs.map (SaltWorks.HDL.decQ (cycles (cycOfCirc core nextW pad) N ins)).get))

/-! Receipts for the other five earlier statements, in the same form as the two above: each is the earlier statement itself, with
`any_conclusion` and no hypothesis used. They come from a non-author read of saltworks #167. -/

/-- Receipt: `cycles_sort` (`Stack/Program.lean`). -/
theorem cycles_sort_free : type_of% @cycles_sort := by
  intro cyc wordAt _ ins v _ _
  exact any_conclusion _ _ _ (fun K N => K ≤ N) (fun N => SortsTo (List.ofFn v) (dataRegs.map (SaltWorks.HDL.decQ (cycles cyc N ins)).get))

/-- Receipt: `sorts_of_fieldwise` (`Stack/Program.lean`). -/
theorem sorts_of_fieldwise_free : type_of% @sorts_of_fieldwise := by
  intro c _ _ _ nextW pad ins v _ _
  exact any_conclusion _ _ _ (fun K N => K ≤ N)
    (fun N => SortsTo (List.ofFn v) (dataRegs.map (SaltWorks.HDL.decQ (cycles (cycOfCirc c nextW pad) N ins)).get))

/-- Receipt: `cycles_sort_scoped` (`HDL/CoreSorts.lean`). -/
theorem cycles_sort_scoped_free : type_of% @cycles_sort_scoped := by
  intro cyc wordAt _ ins v _ _
  exact any_conclusion _ _ _ (fun K N => K ≤ stepsIn (fun _ => false) cyc ins N)
    (fun N => SortsTo (List.ofFn v) (dataRegs.map (SaltWorks.HDL.decQ (cycles cyc N ins)).get))

/-- Receipt: `cycles_sort_scoped_clocks` (`HDL/CoreSorts.lean`). -/
theorem cycles_sort_scoped_clocks_free : type_of% @cycles_sort_scoped_clocks := by
  intro cyc wordAt _ ins v _ _
  exact any_conclusion _ _ _ (fun K N => K ≤ N) (fun N => SortsTo (List.ofFn v) (dataRegs.map (SaltWorks.HDL.decQ (cycles cyc N ins)).get))

/-- Receipt: `core_sorts_clocks` (`HDL/CoreSorts.lean`). -/
theorem core_sorts_clocks_free : type_of% @core_sorts_clocks := by
  intro nextW pad ins v _ _
  exact any_conclusion _ _ _ (fun K N => K ≤ N)
    (fun N => SortsTo (List.ofFn v) (dataRegs.map (SaltWorks.HDL.decQ (cycles (cycOfCirc core nextW pad) N ins)).get))

/-! ### The count, pinned -/

/-- `K` is the first count at which the program has halted: a fetch succeeds at every earlier count and fails at `K`. -/
def HaltsFirstAt (code : List Instr) (s : St) (K : Nat) : Prop :=
  (∀ k, k < K → ∃ i, fetch code (runFor k code s).pc = some i) ∧ fetch code (runFor K code s).pc = none

/-- There is at most one such count, so a statement that exports it leaves its prover no choice. -/
theorem haltsFirstAt_unique {code : List Instr} {s : St} {K L : Nat}
    (hK : HaltsFirstAt code s K) (hL : HaltsFirstAt code s L) : K = L := by
  rcases Nat.lt_trichotomy K L with h | h | h
  · obtain ⟨i, hi⟩ := hL.1 K h; rw [hK.2] at hi; cases hi
  · exact h
  · obtain ⟨i, hi⟩ := hK.1 L h; rw [hL.2] at hi; cases hi

/-- `exists_halting_count` at the first halt. -/
theorem exists_first_halt (s : St) (hpc : s.pc = 0) :
    ∃ K, K ≤ 120 ∧ HaltsFirstAt batcherSort s K ∧
      ∀ i : Fin 8, (runFor K batcherSort s).get (dataReg i) = runNetW batcher8 (fun j => s.get (dataReg j)) i := by
  classical
  obtain ⟨K, hK, hh, hr⟩ := exists_halting_count s hpc
  have hex : ∃ k, fetch batcherSort (runFor k batcherSort s).pc = none := ⟨K, hh⟩
  have hle : Nat.find hex ≤ K := Nat.find_le hh
  refine ⟨Nat.find hex, hle.trans hK, ⟨fun k hk => ?_, Nat.find_spec hex⟩, fun i => ?_⟩
  · exact Option.ne_none_iff_exists'.mp (Nat.find_min hex hk)
  · rw [← hr i, runFor_eq_of_halted (Nat.find_spec hex) hle]

/-- Control: exporting the halt without `first` leaves the earlier defect, whenever the program halts before 120. -/
theorem halt_alone_is_still_free {s : St} {K : Nat} (hK : HaltsFirstAt batcherSort s K) (hlt : K < 120)
    (ws : Nat → Word) (C : Nat → Prop) :
    ∃ L, L ≤ 120 ∧ fetch batcherSort (runFor L batcherSort s).pc = none ∧
      ∀ N, L ≤ N → FeedsProgram batcherSort ws s L → C N := by
  refine ⟨120, Nat.le_refl _, ?_, fun N _ hf => ?_⟩
  · rw [runFor_eq_of_halted hK.2 (Nat.le_of_lt hlt)]; exact hK.2
  · obtain ⟨i, hi, _⟩ := hf.1 K hlt; rw [hK.2] at hi; cases hi

/-! ### The pinned theorems -/

/-- The shared step: a trajectory that realises the ISA run of the words it is shown sorts, at the pinned count. -/
theorem sorts_pinned_of_realised {cyc : SaltWorks.HDL.Env → SaltWorks.HDL.Env} {wordAt : SaltWorks.HDL.Env → Word}
    {ins : SaltWorks.HDL.Env} {v : Fin 8 → Word} (hentry : EntryLoaded ins v)
    (hreal : ∀ N, SaltWorks.HDL.decQ (cycles cyc N ins)
      = runWords (fun k => wordAt (cycles cyc k ins)) N (SaltWorks.HDL.decQ ins)) :
    ∃ K, K ≤ 120 ∧ HaltsFirstAt batcherSort (SaltWorks.HDL.decQ ins) K ∧ ∀ N, K ≤ N →
      FeedsProgram batcherSort (fun k => wordAt (cycles cyc k ins)) (SaltWorks.HDL.decQ ins) K →
      SortsTo (List.ofFn v) (dataRegs.map (SaltWorks.HDL.decQ (cycles cyc N ins)).get) := by
  obtain ⟨hpc, hreg⟩ := hentry
  obtain ⟨K, hK, hfirst, hregs⟩ := exists_first_halt (SaltWorks.HDL.decQ ins) hpc
  refine ⟨K, hK, hfirst, fun N hN hfeed => ?_⟩
  have hv : (fun j => (SaltWorks.HDL.decQ ins).get (dataReg j)) = v := funext hreg
  have key : (fun i : Fin 8 => (SaltWorks.HDL.decQ (cycles cyc N ins)).get (dataReg i)) = runNetW batcher8 v := by
    funext i
    rw [hreal N, runWords_get_eq_runFor hfeed hN (dataReg i), hregs i, hv]
  rw [dataRegs_map_get, key]
  exact batcher8_sortsTo_word v

/-- `sorts_of_C4`, pinned: any circuit that satisfies C4. Its hypotheses are `sorts_of_C4`'s own. -/
theorem sorts_of_C4_pinned {c : SaltWorks.HDL.Circ} (hC4 : SaltWorks.HDL.C4 c)
    (nextW : SaltWorks.HDL.Env → Word) (pad : SaltWorks.HDL.Env)
    {ins : SaltWorks.HDL.Env} {v : Fin 8 → Word} (hentry : EntryLoaded ins v)
    (hmf : ∀ k, MemFree (Program.seenWord (cycles (cycOfCirc c nextW pad) k ins))) :
    ∃ K, K ≤ 120 ∧ HaltsFirstAt batcherSort (SaltWorks.HDL.decQ ins) K ∧ ∀ N, K ≤ N →
      FeedsProgram batcherSort (fun k => Program.seenWord (cycles (cycOfCirc c nextW pad) k ins))
        (SaltWorks.HDL.decQ ins) K →
      SortsTo (List.ofFn v) (dataRegs.map (SaltWorks.HDL.decQ (cycles (cycOfCirc c nextW pad) N ins)).get) :=
  sorts_pinned_of_realised hentry fun N =>
    cycles_realise_steps_of_memFree (cycleRealisesStep_of_C4 hC4 nextW pad) N ins hmf

/-- `cycles_sort_scoped`, pinned: for any cycle map that realises the ISA step on memory-free words. -/
theorem cycles_sort_scoped_pinned {cyc : SaltWorks.HDL.Env → SaltWorks.HDL.Env} {wordAt : SaltWorks.HDL.Env → Word}
    (h : CycleRealisesStepOrStallsOn (fun ins => memFreeB (wordAt ins)) cyc wordAt (fun _ => false))
    {ins : SaltWorks.HDL.Env} {v : Fin 8 → Word} (hentry : EntryLoaded ins v)
    (hmf : ∀ k, MemFree (wordAt (cycles cyc k ins))) :
    ∃ K, K ≤ 120 ∧ HaltsFirstAt batcherSort (SaltWorks.HDL.decQ ins) K ∧ ∀ N, K ≤ N →
      FeedsProgram batcherSort (fun k => wordAt (cycles cyc k ins)) (SaltWorks.HDL.decQ ins) K →
      SortsTo (List.ofFn v) (dataRegs.map (SaltWorks.HDL.decQ (cycles cyc N ins)).get) :=
  sorts_pinned_of_realised hentry fun N => cycles_realise_steps_of_memFree_scoped h N ins hmf

/-- `core_sorts`, pinned: the composed core, any word source. The hypotheses are `core_sorts`'s own. -/
theorem core_sorts_pinned (nextW : SaltWorks.HDL.Env → Word) (pad : SaltWorks.HDL.Env)
    {ins : SaltWorks.HDL.Env} {v : Fin 8 → Word} (hentry : EntryLoaded ins v)
    (hmf : ∀ k, MemFree (Program.seenWord (cycles (cycOfCirc core nextW pad) k ins))) :
    ∃ K, K ≤ 120 ∧ HaltsFirstAt batcherSort (SaltWorks.HDL.decQ ins) K ∧ ∀ N, K ≤ N →
      FeedsProgram batcherSort (fun k => Program.seenWord (cycles (cycOfCirc core nextW pad) k ins))
        (SaltWorks.HDL.decQ ins) K →
      SortsTo (List.ofFn v) (dataRegs.map (SaltWorks.HDL.decQ (cycles (cycOfCirc core nextW pad) N ins)).get) :=
  cycles_sort_scoped_pinned (wordAt := Program.seenWord) (THE_POSITIVE_HALF nextW pad) hentry hmf

/-! ### A word source, and every hypothesis at once -/

/-- The sort program's word at a program counter; the all-zero word, which the decoder refuses, outside the program. -/
def romAt (p : BitVec 32) : Word := match fetch batcherSort p with
  | some i => encode i
  | none => 0

theorem romAt_some {p : BitVec 32} {i : Instr} (h : fetch batcherSort p = some i) : romAt p = encode i := by
  simp [romAt, h]

theorem romAt_none {p : BitVec 32} (h : fetch batcherSort p = none) : romAt p = 0 := by simp [romAt, h]

theorem memFree_zero : MemFree (0 : Word) := by intro i hi; rw [decode_zero] at hi; cases hi

theorem memFree_romAt (p : BitVec 32) : MemFree (romAt p) := by
  cases h : fetch batcherSort p with
  | none => rw [romAt_none h]; exact memFree_zero
  | some i =>
      rw [romAt_some h]; intro j hj
      rw [decode_encode] at hj; cases hj
      unfold fetch at h
      split at h
      · exact batcherSort_touches_no_memory i (List.mem_of_getElem? h)
      · cases h

/-- The word source: the program by program counter, and quiet for good once a refused word has been shown. The latch is needed
because a refused word still advances the counter, so a source that only reads by counter shows the program again once it wraps. -/
def nextRom (env : SaltWorks.HDL.Env) : Word :=
  match decode (Program.seenWord env) with
  | none => 0
  | some _ => romAt (stepT (SaltWorks.HDL.decQ env) (Program.seenWord env)).pc

theorem nextRom_quiet {env : SaltWorks.HDL.Env} (h : decode (Program.seenWord env) = none) : nextRom env = 0 := by
  simp [nextRom, h]

theorem nextRom_live {env : SaltWorks.HDL.Env} {i : Instr} (h : decode (Program.seenWord env) = some i) :
    nextRom env = romAt (stepT (SaltWorks.HDL.decQ env) (Program.seenWord env)).pc := by
  simp [nextRom, h]

/-- **`nextRom` is the program read at the core's own next program counter.** On any wires that show a memory-free instruction, the
word it gives is `romAt` of the counter the composed core writes back on that cycle, whatever word is presented next. So on accepted words
the source needs no model of what an instruction does, only the core's counter output and the program; its latch asks the decoder. -/
theorem nextRom_reads_the_core_pc {env : SaltWorks.HDL.Env} {i : Instr} (hi : decode (Program.seenWord env) = some i)
    (hmf : MemFree (Program.seenWord env)) (nextW : SaltWorks.HDL.Env → Word) (pad : SaltWorks.HDL.Env) :
    nextRom env = romAt (SaltWorks.HDL.decQ (cycOfCirc core nextW pad env)).pc := by
  have h := THE_POSITIVE_HALF nextW pad env
  have hs : memFreeB (SaltWorks.HDL.seenWord env) = true := (memFreeB_iff _).mpr hmf
  simp only [hs, if_true, Bool.false_eq_true, if_false] at h
  rw [nextRom_live hi]
  exact congrArg romAt h.2.symm

/-- Why `nextRom` latches. `n` refused words move the counter by `4 n` (mod `2^32`). -/
theorem refused_words_advance_pc (w : BitVec 32) (hw : decode w = none) (s : St) (n : Nat) :
    ((fun t => stepT t w)^[n] s).pc = s.pc + BitVec.ofNat 32 (4 * n) := by
  induction n with
  | zero => simp
  | succ n ih =>
      rw [Function.iterate_succ_apply', stepT_undecodable _ w hw]
      show ((fun t => stepT t w)^[n] s).pc + 4 = _
      rw [ih, BitVec.add_assoc]
      congr 1
      apply BitVec.eq_of_toNat_eq
      simp [BitVec.toNat_add, BitVec.toNat_ofNat]
      omega

/-- So from the end of the program (counter 480), `(2^32 - 480)/4` zero words bring the counter back to 0 ... -/
theorem pc_wraps_to_zero (s : St) (hs : s.pc = 480) : ((fun t => stepT t 0)^[1073741704] s).pc = 0 := by
  rw [refused_words_advance_pc 0 decode_zero, hs]; decide

/-- ... where the program's first word is a live instruction. A source read by counter alone shows it again there. -/
theorem romAt_zero_live : decode (romAt 0) ≠ none := by
  rw [romAt]; decide +kernel

/-- The wires at cycle 0: the entry state holding `v`, and the program's first word. -/
def entryEnv (v : Fin 8 → Word) : SaltWorks.HDL.Env := envWith (stOfFn v) (romAt 0)

/-- **Every hypothesis of `core_sorts_pinned` holds at once**, for every input `v` and every `pad`, on the whole program. -/
theorem core_hypotheses_hold_together (v : Fin 8 → Word) (pad : SaltWorks.HDL.Env) :
    EntryLoaded (entryEnv v) v ∧
      (∀ k, MemFree (Program.seenWord (cycles (cycOfCirc core nextRom pad) k (entryEnv v)))) ∧
      ∀ K, HaltsFirstAt batcherSort (SaltWorks.HDL.decQ (entryEnv v)) K →
        FeedsProgram batcherSort (fun k => Program.seenWord (cycles (cycOfCirc core nextRom pad) k (entryEnv v)))
          (SaltWorks.HDL.decQ (entryEnv v)) K := by
  set ins : SaltWorks.HDL.Env := entryEnv v with hins
  have hd : SaltWorks.HDL.decQ ins = stOfFn v :=
    St_eq_of_fields (decQ_envWith_proj _ _).1 (decQ_envWith_proj _ _).2 rfl rfl
  have hentry : EntryLoaded ins v := by
    constructor
    · rw [hd]; exact stOfFn_pc v
    · intro i; rw [hd]; exact stOfFn_get_dataReg v i
  set cyc := cycOfCirc core nextRom pad with hcyc
  have hw0 : Program.seenWord (cycles cyc 0 ins) = romAt 0 := seenWord_envWith _ _
  have hwS : ∀ k, Program.seenWord (cycles cyc (k + 1) ins) = nextRom (cycles cyc k ins) := fun k =>
    seenWord_cycOfCirc core nextRom pad (cycles cyc k ins)
  have hmf : ∀ k, MemFree (Program.seenWord (cycles cyc k ins)) := by
    intro k
    cases k with
    | zero => rw [hw0]; exact memFree_romAt 0
    | succ k =>
        rw [hwS]
        cases h : decode (Program.seenWord (cycles cyc k ins)) with
        | none => rw [nextRom_quiet h]; exact memFree_zero
        | some i => rw [nextRom_live h]; exact memFree_romAt _
  refine ⟨hentry, hmf, fun K hfirst => ?_⟩
  have hreal : ∀ n, SaltWorks.HDL.decQ (cycles cyc n ins)
      = runWords (fun k => Program.seenWord (cycles cyc k ins)) n (SaltWorks.HDL.decQ ins) := fun n =>
    cycles_realise_steps_of_memFree_scoped (wordAt := Program.seenWord) (THE_POSITIVE_HALF nextRom pad) n ins hmf
  have hrom : ∀ k, k ≤ K →
      Program.seenWord (cycles cyc k ins) = romAt (runFor k batcherSort (SaltWorks.HDL.decQ ins)).pc := by
    intro k
    induction k using Nat.strong_induction_on with
    | _ k ih =>
      intro hk
      cases k with
      | zero =>
          rw [hw0]
          show romAt 0 = romAt (SaltWorks.HDL.decQ ins).pc
          rw [hentry.1]
      | succ k =>
          have hfeed : ∀ j, j < k + 1 →
              ∃ i, fetch batcherSort (runFor j batcherSort (SaltWorks.HDL.decQ ins)).pc = some i
                ∧ Program.seenWord (cycles cyc j ins) = encode i := by
            intro j hj
            obtain ⟨i, hi⟩ := hfirst.1 j (by omega)
            exact ⟨i, hi, by rw [ih j hj (by omega), romAt_some hi]⟩
          have hrun := runWords_eq_runFor (code := batcherSort)
            (ws := fun k => Program.seenWord (cycles cyc k ins)) (s := SaltWorks.HDL.decQ ins) (k + 1) hfeed
          obtain ⟨i, -, hwi⟩ := hfeed k (by omega)
          have hlive : decode (Program.seenWord (cycles cyc k ins)) = some i := by rw [hwi, decode_encode]
          rw [hwS, nextRom_live hlive, hreal k, ← hrun]; rfl
  refine ⟨fun k hk => ?_, fun k hk => ?_⟩
  · obtain ⟨i, hi⟩ := hfirst.1 k hk
    exact ⟨i, hi, by show Program.seenWord (cycles cyc k ins) = _; rw [hrom k (by omega), romAt_some hi]⟩
  · show decode (Program.seenWord (cycles cyc k ins)) = none
    induction k, hk using Nat.le_induction with
    | base => rw [hrom K (Nat.le_refl K), romAt_none hfirst.2]; exact decode_zero
    | succ k _ ih => rw [hwS, nextRom_quiet ih]; exact decode_zero

/-! ### The theorem with no hypothesis -/

/-- **The composed core sorts every input.** Started from the entry state that holds `v` and fed the sort program by `nextRom`, it
has a signed-sorted permutation of `v` in its data registers from some cycle `K ≤ 120` on. No hypothesis. The object is the
Lean-composed `CorePlace.core`, not the submitted RTL. -/
theorem core_sorts_every_input (v : Fin 8 → Word) (pad : SaltWorks.HDL.Env) :
    ∃ K, K ≤ 120 ∧ ∀ N, K ≤ N →
      SortsTo (List.ofFn v)
        (dataRegs.map (SaltWorks.HDL.decQ (cycles (cycOfCirc core nextRom pad) N (entryEnv v))).get) := by
  obtain ⟨hentry, hmf, hfeed⟩ := core_hypotheses_hold_together v pad
  obtain ⟨K, hK, hfirst, hsort⟩ := core_sorts_pinned nextRom pad hentry hmf
  exact ⟨K, hK, fun N hN => hsort N hN (hfeed K hfirst)⟩

#audit_axioms feeds_fails_at_zero_or_one any_conclusion sorts_of_C4_free core_sorts_free haltsFirstAt_unique exists_first_halt
#audit_axioms cycles_sort_free sorts_of_fieldwise_free cycles_sort_scoped_free cycles_sort_scoped_clocks_free core_sorts_clocks_free
#audit_axioms refused_words_advance_pc pc_wraps_to_zero romAt_zero_live
#audit_axioms halt_alone_is_still_free sorts_pinned_of_realised sorts_of_C4_pinned cycles_sort_scoped_pinned
#audit_axioms core_sorts_pinned nextRom_reads_the_core_pc core_hypotheses_hold_together
#audit_axioms core_sorts_every_input

end SaltWorks.HDL.CoreSortsPinned
