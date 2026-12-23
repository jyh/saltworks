/-
Copyright (c) 2026 Jason Hickey. All rights reserved.
Released under Apache 2.0 license as described in the file LICENSE.
Authors: Jason Hickey, Claude
-/
import SaltWorks.Silicon.Refine.HostPort
import SaltWorks.Tactic.AuditAxioms

/-!
# The host with a request and an answer line, on a memory

`HostPort.lean`'s `port_runs` holds for any words on the port. Here the port has a memory: each read is answered with the word that the
memory has at that address after all the requests before it (`ram`). ⭐ `ram_runs`: then the program, its registers and the memory are those
of `BytesSpec.lean`'s `runB`, however long each answer takes.

**How it goes.** `run_ram`: a run of `runB` has one list of requests, and `runP` makes the same run on every sequence of answers that
fits that list (`Fits`). `answers` is one such sequence. The design on the memory and the design on `answers` are one run up to the clock
that `port_runs` names (`same_run`): there each request is the list's next one.
-/

namespace SaltWorks.Silicon.Refine.Low.Port
open SaltWorks.Silicon.Refine
open SaltWorks.Silicon.Refine.Flat (Mem ix stepM)
open SaltWorks.Silicon.Refine.Bytes
open SaltWorks.Silicon.Refine.Low.Design (LOOK DATA PK2 PK2B WORD RESULT DONE Shift Store merge merge_part merge_all part_fields of_store)

/-! ## A memory on the port -/

/-- The memory after one request: a write changes the bytes whose write bits are 1, and a read changes nothing. -/
def Req.on (m : Mem) (r : Req) : Mem := if r.we = 0#4 then m else m.write r.adr (merge (m r.adr) r.wd r.we)

/-- The memory after a list of requests, the first one first. -/
def ram (m0 : Mem) (l : List Req) : Mem := l.foldl Req.on m0

theorem ram_append (m0 : Mem) (l l' : List Req) : ram m0 (l ++ l') = ram (ram m0 l) l' := List.foldl_append

/-- The answers `a` fit the requests `l`: the answer to each read is the word that the memory has there after the requests before it. The
word that comes with the answer to a write is any. -/
def Fits (m0 : Mem) (a : Nat → W) (l : List Req) : Prop :=
  ∀ l1 r l2, l = l1 ++ r :: l2 → r.we = 0#4 → a l1.length = ram m0 l1 r.adr

theorem Fits.front {m0 : Mem} {a : Nat → W} {l l' : List Req} (h : Fits m0 a (l ++ l')) : Fits m0 a l := by
  intro l1 r l2 e
  exact h l1 r (l2 ++ l') (by rw [e, List.append_assoc]; rfl)

/-- One sequence that fits. -/
def answers (m0 : Mem) (l : List Req) (j : Nat) : W :=
  match l.drop j with
  | r :: _ => ram m0 (l.take j) r.adr
  | [] => 0#32

theorem answers_fit (m0 : Mem) (l : List Req) : Fits m0 (answers m0 l) l := by
  intro l1 r l2 e _
  unfold answers
  rw [e, List.drop_left, List.take_left]

/-! ## The specification: `runB` is `runP` on a memory -/

/-- What a store of the six asks for changes the memory as `execP` does. -/
theorem merge_lanes {i : W} {p : PDec} (h : decodeP i = some p) (o : p.op = .sb ∨ p.op = .sh) (old v x : W) :
    merge old (lanesOf i (v.extractLsb' 8 8) (v.extractLsb' 0 8)) (bitsOf i x) = change p.op old x v := by
  have st : Store i := by
    obtain ⟨-, -, -, -, ⟨-, g, -⟩ | ⟨n, -⟩⟩ := part_fields h
    · exact (of_store g).1
    · exact absurd o n
  rw [← merge_part h o old v x 0 0 0 0]
  congr 1
  show _ = if PK2B = DATA ∧ (3#2 : BitVec 2) = 3#2 then 15#4 else if PK2B = PK2B ∧ (3#2 : BitVec 2) = 3#2 ∧ Store i then _ else _
  rw [if_neg (by decide), if_pos ⟨rfl, rfl, st⟩]
  rfl

/-- One of the six reads no word but the one at its address, and a store of the six reads none for the state after it. -/
theorem execP_word {s s' : EState} {m m' : Mem} {d : PDec} (h : execP s m d = some (s', m')) (v : W)
    (hv : ¬ (d.op = .sb ∨ d.op = .sh) → v = m (ix (s.arch.get d.rs1 + d.imm))) : ∃ m2, execP s (fun _ => v) d = some (s', m2) := by
  obtain ⟨op, rd, r1, r2, im⟩ := d
  cases op
  case lb | lbu =>
    obtain rfl := hv nofun
    simp only [execP, Option.some.injEq, Prod.mk.injEq] at h ⊢
    exact ⟨_, h.1, rfl⟩
  case lh | lhu =>
    obtain rfl := hv nofun
    simp only [execP] at h ⊢
    split at h
    · rename_i al
      simp only [byteOf, (next_lane al).1, Option.some.injEq, Prod.mk.injEq] at h
      simp only [byteOf, if_pos al, Option.some.injEq, Prod.mk.injEq]
      exact ⟨_, h.1, rfl⟩
    · exact absurd h (by simp)
  case sb =>
    simp only [execP, Option.some.injEq, Prod.mk.injEq] at h ⊢
    exact ⟨_, h.1, rfl⟩
  case sh =>
    simp only [execP] at h ⊢
    split at h
    · rename_i al
      simp only [Option.some.injEq, Prod.mk.injEq] at h
      simp only [if_pos al, Option.some.injEq, Prod.mk.injEq]
      exact ⟨_, h.1, rfl⟩
    · exact absurd h (by simp)

/-- Only a `lw` looks at the word. -/
theorem exec_word {e : Bool} {s : EState} {d : Dec} (h : ¬ d.op = .lw) (v v' : W) : exec e s d v = exec e s d v' := by
  obtain ⟨op, rd, r1, r2, im⟩ := d
  cases op <;> first | rfl | exact absurd rfl h

/-- **One instruction on a memory**: `stepB` is `stepP` on the memory's words, and the request makes `stepB`'s memory. -/
theorem step_ram {s s' : EState} {m m' : Mem} (h : stepB s m = some (s', m')) :
    ∃ o : Option Req, (∀ v, (∀ r, o = some r → r.we = 0#4 → v = m r.adr) → stepP s (m (ix s.arch.pc)) v = some (s', o))
      ∧ ram m o.toList = m' := by
  unfold stepB at h
  split at h
  · rename_i d hd
    by_cases op : d.op = .sb ∨ d.op = .sh
    · refine ⟨some ⟨false, ix (s.arch.get d.rs1 + d.imm), bitsOf (m (ix s.arch.pc)) (s.arch.get d.rs1 + d.imm),
        lanesOf (m (ix s.arch.pc)) ((s.arch.get d.rs2).extractLsb' 8 8) ((s.arch.get d.rs2).extractLsb' 0 8)⟩, fun v _ => ?_, ?_⟩
      · obtain ⟨m2, e⟩ := execP_word h v (fun n => absurd op n)
        unfold stepP
        rw [hd]
        simp only [e, Option.map_some, if_pos op]
      · obtain ⟨-, -, e⟩ | ⟨n, -⟩ := execP_host h
        · show Req.on m _ = _
          unfold Req.on
          rw [if_neg (bits_not_zero _ _), e]
          simp only [merge_lanes hd op]
        · exact absurd op n
    · refine ⟨some ⟨false, ix (s.arch.get d.rs1 + d.imm), 0#4, 0#32⟩, fun v hv => ?_, ?_⟩
      · obtain ⟨m2, e⟩ := execP_word h v (fun _ => hv _ rfl rfl)
        unfold stepP
        rw [hd]
        simp only [e, Option.map_some, if_neg op]
      · obtain ⟨n, -⟩ | ⟨-, e, -⟩ := execP_host h
        · exact absurd n op
        · rw [e]; rfl
  · rename_i hP
    obtain ⟨⟨s1, m1, ls⟩, q, e⟩ := Option.map_eq_some_iff.mp h
    simp only [Prod.mk.injEq] at e
    obtain ⟨rfl, rfl⟩ := e
    unfold stepM at q
    split at q
    · exact absurd q (by simp)
    rename_i d hd
    split at q
    · exact absurd q (by simp)
    rename_i s2 l2 hx
    simp only [Option.some.injEq, Prod.mk.injEq] at q
    obtain ⟨rfl, rfl, rfl⟩ := q
    by_cases lw : d.op = .lw
    · refine ⟨some ⟨false, ix (s.arch.get d.rs1 + d.imm), 0#4, 0#32⟩, fun v hv => ?_, ?_⟩
      · obtain rfl := hv _ rfl rfl
        unfold stepP
        rw [hP]; dsimp only; rw [hd]
        simp only [hx, Option.map_some, if_pos lw]
      · rw [if_neg (by rw [lw]; decide)]; rfl
    · by_cases sw : d.op = .sw
      · refine ⟨some ⟨false, ix (s.arch.get d.rs1 + d.imm), 15#4, s.arch.get d.rs2⟩, fun v _ => ?_, ?_⟩
        · unfold stepP
          rw [hP]; dsimp only; rw [hd]
          simp only [exec_word lw v (m (ix (s.arch.get d.rs1 + d.imm))), hx, Option.map_some, if_neg lw, if_pos sw]
        · rw [if_pos sw]
          show Req.on m ⟨false, ix (s.arch.get d.rs1 + d.imm), 15#4, s.arch.get d.rs2⟩ = _
          unfold Req.on
          rw [if_neg (by decide : ¬ (15#4 : BitVec 4) = 0#4), merge_all]
      · refine ⟨none, fun v _ => ?_, ?_⟩
        · unfold stepP
          rw [hP]; dsimp only; rw [hd]
          simp only [exec_word lw v (m (ix (s.arch.get d.rs1 + d.imm))), hx, Option.map_some, if_neg lw, if_neg sw]
        · rw [if_neg sw]; rfl

/-- **`k` instructions on a memory** have one list of requests, and `runP` makes the same run on every sequence of answers that fits it. -/
theorem run_ram (m0 : Mem) (r0 : BitVec 5 → W) : ∀ (k : Nat) (s : EState) (m : Mem), runB m0 r0 k = some (s, m) →
    ∃ l, ram m0 l = m ∧ ∀ a, Fits m0 a l → runP a r0 k = some (s, l)
  | 0, s, m, h => by
    simp only [runB, Option.some.injEq, Prod.mk.injEq] at h
    obtain ⟨rfl, rfl⟩ := h
    exact ⟨[], rfl, fun _ _ => rfl⟩
  | k + 1, s', m', h => by
    obtain ⟨⟨s, m⟩, h1, h2⟩ := Option.bind_eq_some_iff.mp h
    obtain ⟨l, e, R⟩ := run_ram m0 r0 k s m h1
    obtain ⟨o, S, e'⟩ := step_ram h2
    have f : ram m0 (l ++ [(⟨true, ix s.arch.pc, 0#4, 0#32⟩ : Req)]) = m := by rw [ram_append, e]; rfl
    refine ⟨l ++ ⟨true, ix s.arch.pc, 0#4, 0#32⟩ :: o.toList, ?_, fun a A => ?_⟩
    · rw [show l ++ (⟨true, ix s.arch.pc, 0#4, 0#32⟩ : Req) :: o.toList = (l ++ [⟨true, ix s.arch.pc, 0#4, 0#32⟩]) ++ o.toList by
        rw [List.append_assoc]; rfl, ram_append, f, e']
    · have a1 : a l.length = m (ix s.arch.pc) := by rw [A l _ o.toList rfl rfl, e]
      have a2 := S (a (l.length + 1)) (fun r hr we => by
        have := A (l ++ [⟨true, ix s.arch.pc, 0#4, 0#32⟩]) r [] (by rw [hr, List.append_assoc]; rfl) we
        rwa [f, List.length_append] at this)
      show (runP a r0 k).bind _ = _
      rw [R a A.front]
      simp only [Option.bind_some, a1, a2, Option.map_some]

/-! ## The design: where it writes, it does not look at the word that comes -/

/-- A request with write bits is a store's. -/
def Regs.Sane (r : Regs) : Prop := r.req = 1#1 → ¬ r.we = 0#4 → r.job = DONE

theorem sane_edge {r : Regs} (h : r.Sane) (uo : BitVec 8) (uio : BitVec 2) (rdy : BitVec 1) (q : W) : (r.edge uo uio rdy q).Sane := by
  unfold Regs.Sane Regs.edge
  dsimp only
  by_cases c1 : r.t = 3#2 ∧ r.mode = LOOK ∧ ¬ r.req = 1#1
  · intro _ n; exact absurd (if_pos (.inl c1)) n
  by_cases c2 : (r.t = 3#2 ∧ r.mode = DATA) ∨ (r.t = 3#2 ∧ r.mode = PK2B ∧ Store r.d)
  · intro _ _; rw [if_neg c1, if_pos c2]
  by_cases c3 : r.t = 0#2 ∧ r.mode = PK2
  · intro _ n; exact absurd (if_pos (.inr c3)) n
  obtain ⟨c4, c5⟩ := not_or.mp c2
  have c6 : ¬ ((r.t = 3#2 ∧ r.mode = DATA) ∨ (r.t = 3#2 ∧ r.mode = PK2B ∧ Store r.d)
      ∨ ((r.t = 0#2 ∧ r.mode = PK2) ∧ ¬ Shift r.d ∧ ¬ Store r.d)) := by
    rintro (c | c | c)
    · exact c4 c
    · exact c5 c
    · exact c3 c.1
  rw [if_neg c1, if_neg c6, if_neg (not_or.mpr ⟨c1, c3⟩), if_neg c4, if_neg c5, if_neg c1, if_neg c2, if_neg c3]
  intro g n
  split at g
  · exact absurd g (by decide)
  · exact h g n

theorem edge_store {r : Regs} (h : r.job = DONE) (uo : BitVec 8) (uio : BitVec 2) (rdy : BitVec 1) (q q' : W) :
    r.edge uo uio rdy q = r.edge uo uio rdy q' := by
  unfold Regs.edge
  simp only [h, (by decide : ¬ DONE = WORD), (by decide : ¬ DONE = RESULT), and_false, if_false]

/-! ## Two ports with one run -/

section
variable {M : PinMachine} {rdy : Nat → BitVec 1} {r0 : BitVec 5 → W} {r : Regs}

theorem sane_run (hr0 : ¬ r.req = 1#1) (q : Nat → W) : ∀ n, (onPort M rdy q r0 r n).2.r.Sane
  | 0 => fun g => absurd g hr0
  | n + 1 => sane_edge (sane_run hr0 q n) _ _ _ _

theorem log_grows (q : Nat → W) (n : Nat) : ∀ j, ∃ l, (onPort M rdy q r0 r (n + j)).2.log = (onPort M rdy q r0 r n).2.log ++ l
  | 0 => ⟨[], (List.append_nil _).symm⟩
  | j + 1 => by
    obtain ⟨l, e⟩ := log_grows q n j
    have st : (onPort M rdy q r0 r (n + (j + 1))).2.log = if (onPort M rdy q r0 r (n + j)).2.r.go (rdy (n + j))
      then (onPort M rdy q r0 r (n + j)).2.log ++ [(onPort M rdy q r0 r (n + j)).2.r.asks] else (onPort M rdy q r0 r (n + j)).2.log := rfl
    rw [st]
    split
    · exact ⟨l ++ [(onPort M rdy q r0 r (n + j)).2.r.asks], by rw [e, List.append_assoc]⟩
    · exact ⟨l, e⟩

theorem log_asked (b : Board) : ∃ l, b.asked = b.log ++ l := by
  unfold Board.asked
  split
  · exact ⟨_, rfl⟩
  · exact ⟨[], (List.append_nil _).symm⟩

/-- A port whose word is worked out from the clock's number and from what has been asked: `f` is any such rule. -/
def closed (M : PinMachine) (rdy : Nat → BitVec 1) (f : Nat → Board → W) (r0 : BitVec 5 → W) (b0 : Regs) : Nat → M.St × Board
  | 0 => (M.reset r0, ⟨b0, []⟩)
  | n + 1 =>
    let (s, b) := closed M rdy f r0 b0 n
    let p := M.out s b.r.ui
    (M.step s b.r.ui, ⟨b.r.edge p.1 p.2 (rdy n) (f n b), if b.r.go (rdy n) then b.log ++ [b.r.asks] else b.log⟩)

theorem closed_is_port (f : Nat → Board → W) : ∀ n, onPort M rdy (fun n => f n (closed M rdy f r0 r n).2) r0 r n = closed M rdy f r0 r n
  | 0 => rfl
  | n + 1 => by
    show (M.step _ _, (⟨Regs.edge _ _ _ _ _, _⟩ : Board)) = (M.step _ _, (⟨Regs.edge _ _ _ _ _, _⟩ : Board))
    rw [closed_is_port f n]

/-- **The design on a memory and the design on a list of answers that fits are one run**, as long as the list's requests last. -/
theorem same_run {q q' : Nat → W} {a : Nat → W} {m0 : Mem} {l : List Req} {c : Nat} (hr0 : ¬ r.req = 1#1) (F : Fits m0 a l)
    (hq : ∀ n, (onPort M rdy q r0 r n).2.r.go (rdy n) → (onPort M rdy q r0 r n).2.r.asks.we = 0#4 →
      q n = ram m0 (onPort M rdy q r0 r n).2.log (onPort M rdy q r0 r n).2.r.asks.adr)
    (hq' : ∀ n, (onPort M rdy q' r0 r n).2.r.go (rdy n) → q' n = a (onPort M rdy q' r0 r n).2.log.length)
    (hl : (onPort M rdy q' r0 r c).2.asked = l) : ∀ n, n ≤ c → onPort M rdy q r0 r n = onPort M rdy q' r0 r n
  | 0, _ => rfl
  | n + 1, le => by
    have E := same_run hr0 F hq hq' hl n (by omega)
    show (M.step _ _, (⟨Regs.edge _ _ _ _ _, _⟩ : Board)) = (M.step _ _, (⟨Regs.edge _ _ _ _ _, _⟩ : Board))
    have one : ∀ uo uio, (onPort M rdy q' r0 r n).2.r.edge uo uio (rdy n) (q n) = (onPort M rdy q' r0 r n).2.r.edge uo uio (rdy n) (q' n) := by
      intro uo uio
      by_cases g : (onPort M rdy q' r0 r n).2.r.go (rdy n)
      · by_cases w : (onPort M rdy q' r0 r n).2.r.we = 0#4
        · have h1 := hq n (by rw [E]; exact g) (by rw [E]; exact w)
          rw [E] at h1
          have step : (onPort M rdy q' r0 r (n + 1)).2.log = (onPort M rdy q' r0 r n).2.log ++ [(onPort M rdy q' r0 r n).2.r.asks] := if_pos g
          obtain ⟨l1, e1⟩ := log_grows (M := M) (rdy := rdy) (r0 := r0) (r := r) q' (n + 1) (c - (n + 1))
          rw [show n + 1 + (c - (n + 1)) = c by omega, step] at e1
          obtain ⟨l2, e2⟩ := log_asked (onPort M rdy q' r0 r c).2
          rw [hl, e1, List.append_assoc, List.append_assoc] at e2
          rw [h1, hq' n g, F _ _ (l1 ++ l2) e2 w]
        · exact edge_store (sane_run hr0 q' n g.1 w) _ _ _ _ _
      · exact edge_blind _ _ _ _ _ _ g
    rw [E, one]

end

/-! ## The statement -/

/-- ⭐⭐ With this design and a memory on its port, any machine that refines RV32I with erratum E runs RV32I. `hq`: a read is answered with
the word that the memory has at its address after all the requests before it; `m0` is the memory at reset. `hr`: where a request stands, an
answer comes. Then for each `k` instructions in scope there is a clock at which the machine has their `pc` and registers and the design is
at its next fetch, and the requests until then make `runB`'s memory. The last of them may be a word's store that still stands on the port:
no other request comes before its answer. -/
theorem ram_runs {M : PinMachine} (hM : RefinesE M) (rdy : Nat → BitVec 1) (q : Nat → W) (m0 : Mem) (r0 : BitVec 5 → W) (r : Regs)
    (hr0 : r.mode = LOOK ∧ r.t = 0#2 ∧ r.req = 0#1)
    (hq : ∀ n, (onPort M rdy q r0 r n).2.r.go (rdy n) → (onPort M rdy q r0 r n).2.r.asks.we = 0#4 →
      q n = ram m0 (onPort M rdy q r0 r n).2.log (onPort M rdy q r0 r n).2.r.asks.adr)
    (hr : ∀ n, (onPort M rdy q r0 r n).2.r.req = 1#1 → ∃ n', n ≤ n' ∧ rdy n' = 1#1)
    (k : Nat) (s : EState) (m : Mem) (h : runB m0 r0 k = some (s, m)) :
    ∃ c, Arch.Agree (M.arch (onPort M rdy q r0 r c).1) s.arch ∧ ram m0 (onPort M rdy q r0 r c).2.asked = m
      ∧ (onPort M rdy q r0 r c).2.r.mode = LOOK ∧ (onPort M rdy q r0 r c).2.r.t = 0#2 := by
  obtain ⟨l, e, R⟩ := run_ram m0 r0 k s m h
  have F := answers_fit m0 l
  have no : ¬ r.req = 1#1 := by rw [hr0.2.2]; decide
  -- the memory answers again and again: the same run
  obtain ⟨rdy', H, same, go⟩ := ready_again hr
  have hq1 : ∀ n, (onPort M rdy' q r0 r n).2.r.go (rdy' n) → (onPort M rdy' q r0 r n).2.r.asks.we = 0#4 →
      q n = ram m0 (onPort M rdy' q r0 r n).2.log (onPort M rdy' q r0 r n).2.r.asks.adr := fun n g w => by
    rw [same n] at g w ⊢; exact hq n (go n g) w
  -- the port that gives the list's answers
  have hq2 : ∀ n, (onPort M rdy' (fun n => answers m0 l (closed M rdy' (fun _ b => answers m0 l b.log.length) r0 r n).2.log.length) r0 r n).2.r.go (rdy' n) →
      answers m0 l (closed M rdy' (fun _ b => answers m0 l b.log.length) r0 r n).2.log.length
        = answers m0 l (onPort M rdy' (fun n => answers m0 l (closed M rdy' (fun _ b => answers m0 l b.log.length) r0 r n).2.log.length) r0 r n).2.log.length :=
    fun n _ => by rw [closed_is_port (fun _ b => answers m0 l b.log.length)]
  obtain ⟨c, A, L, a1, a2⟩ := port_runs hM rdy' _ (answers m0 l) r0 r hr0 hq2 (fun n _ => H n) k s l (R _ F)
  have E := same_run no F hq1 hq2 L c (Nat.le_refl c)
  refine ⟨c, ?_⟩
  rw [← same c, E]
  exact ⟨A, by rw [L, e], a1, a2⟩

/-- The design with a memory on its port, as one closed system: a read is answered with the memory's word, and at every other clock the port
shows `junk`. `rdy n` is `mem_ready` in the clock `n`. -/
def onRam (M : PinMachine) (rdy : Nat → BitVec 1) (junk : Nat → W) (m0 : Mem) : (BitVec 5 → W) → Regs → Nat → M.St × Board :=
  closed M rdy fun n b => if b.r.go (rdy n) ∧ b.r.asks.we = 0#4 then ram m0 b.log b.r.asks.adr else junk n

/-- ⭐⭐ `ram_runs` with nothing said of the words: the memory gives them. -/
theorem memory_runs {M : PinMachine} (hM : RefinesE M) (rdy : Nat → BitVec 1) (junk : Nat → W) (m0 : Mem) (r0 : BitVec 5 → W) (r : Regs)
    (hr0 : r.mode = LOOK ∧ r.t = 0#2 ∧ r.req = 0#1)
    (hr : ∀ n, (onRam M rdy junk m0 r0 r n).2.r.req = 1#1 → ∃ n', n ≤ n' ∧ rdy n' = 1#1)
    (k : Nat) (s : EState) (m : Mem) (h : runB m0 r0 k = some (s, m)) :
    ∃ c, Arch.Agree (M.arch (onRam M rdy junk m0 r0 r c).1) s.arch ∧ ram m0 (onRam M rdy junk m0 r0 r c).2.asked = m
      ∧ (onRam M rdy junk m0 r0 r c).2.r.mode = LOOK ∧ (onRam M rdy junk m0 r0 r c).2.r.t = 0#2 := by
  have E := closed_is_port (M := M) (rdy := rdy) (r0 := r0) (r := r)
    (fun n b => if b.r.go (rdy n) ∧ b.r.asks.we = 0#4 then ram m0 b.log b.r.asks.adr else junk n)
  obtain ⟨c, x⟩ := ram_runs hM rdy _ m0 r0 r hr0 (fun n g w => by rw [E] at g w ⊢; exact if_pos ⟨g, w⟩) (fun n g => hr n (by rw [E] at g; exact g)) k s m h
  rw [E] at x
  exact ⟨c, x⟩

-- [the chip: from here to the next mark, a trial without the chip's model leaves it out]
/-- ⭐⭐ **WITH THIS DESIGN AND A MEMORY ON ITS PORT THE SUBMITTED CHIP RUNS RV32I** but for FENCE, ECALL and EBREAK, for as long as the
program stays in the scope of `BytesSpec.lean`, however long the memory takes for each answer. The design works out nine of the 37
instructions itself. -/
theorem chip_runs_on_a_ram (rdy : Nat → BitVec 1) (junk : Nat → W) (m0 : Mem) (r0 : BitVec 5 → W) (r : Regs)
    (hr0 : r.mode = LOOK ∧ r.t = 0#2 ∧ r.req = 0#1)
    (hr : ∀ n, (onRam Model.core32bus rdy junk m0 r0 r n).2.r.req = 1#1 → ∃ n', n ≤ n' ∧ rdy n' = 1#1)
    (k : Nat) (s : EState) (m : Mem) (h : runB m0 r0 k = some (s, m)) :
    ∃ c, Arch.Agree (Model.core32bus.arch (onRam Model.core32bus rdy junk m0 r0 r c).1) s.arch
      ∧ ram m0 (onRam Model.core32bus rdy junk m0 r0 r c).2.asked = m
      ∧ (onRam Model.core32bus rdy junk m0 r0 r c).2.r.mode = LOOK ∧ (onRam Model.core32bus rdy junk m0 r0 r c).2.r.t = 0#2 :=
  memory_runs core32bus_refinesE rdy junk m0 r0 r hr0 hr k s m h

/-- A control: `eight`'s seven instructions on the chip's model, clock by clock. The memory answers in one clock of three, the port shows
0xDEADBEEF in every other, and the registers hold ones at reset. Seven fetches, two stores and five loads are 14 requests. -/
theorem eight_on_the_port :
    (let y := onRam Model.core32bus (fun n => if n % 3 = 1 then 1#1 else 0#1) (fun _ => 0xDEADBEEF#32) eight x1x2
        ⟨LOOK, 0#2, 3#2, 0#1, 15#4, 1#1, 255#8, 255#8, 255#8, 0xFFFFFFFF#32, 0xFFFFFFFF#32⟩ 332
     ((Model.core32bus.arch y.1).pc, [3, 4, 5, 6, 7].map (Model.core32bus.arch y.1).get, ram eight y.2.asked 0x1C0#30, y.2.asked.length,
        y.2.r.mode, y.2.r.t))
      = (28#32, [0xFFFFFFDC#32, 0xDC#32, 0xFFFFFEDC#32, 0xFEDC#32, 0xFEDCDC44#32], 0xFEDCDC44#32, 14, LOOK, 0#2) := by
  decide +kernel

#audit_axioms chip_runs_on_a_ram eight_on_the_port
-- the chip]

#audit_axioms Req.on ram Fits answers ram_append Fits.front answers_fit merge_lanes execP_word exec_word step_ram run_ram
#audit_axioms Regs.Sane sane_edge edge_store sane_run log_grows log_asked closed closed_is_port same_run ram_runs onRam memory_runs

end SaltWorks.Silicon.Refine.Low.Port
