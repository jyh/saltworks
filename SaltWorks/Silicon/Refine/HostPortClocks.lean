/-
Copyright (c) 2026 Jason Hickey. All rights reserved.
Released under Apache 2.0 license as described in the file LICENSE.
Authors: Jason Hickey, Claude
-/
import SaltWorks.Silicon.Refine.HostPortRam
import SaltWorks.Tactic.AuditAxioms

/-!
# The clocks of the host with a request and an answer line

`HostPort.lean` and `HostPortRam.lean` name a clock at which `k` instructions are done, and do not say which. Here it is worked out, for every
memory: ⭐ `ram_clocks`, `clock = clocksB + 8 * lost`. `clocksB` is the sum of the instructions' prices (`price`: 12 clocks, 20 for `sw`, 36 for `sb`
and `sh`, 52 for a load, `sra` or `srai`), and `lost` counts the loops lost to requests that stood too long (`Req.loops`; none where a fetch and a
store are answered in their first 3 clocks and a load in its first 10).
`memory_clocks` bounds them: at most `j` for each request where a request that stands has its answer within `8 * j - 1` clocks. **Nothing is asked
of the answer line while no request stands:** it may be low then, as a line made from the request is, or anything else.

**How it goes.** Nothing here looks at the machine or at RV32I until the end: `Law` holds in every clock of the design on any port, whatever the
machine does. In each clock, the clock's number and what the design still has to do for the word in hand (`due`) are the prices of what it has asked
for and the loops that were lost.
-/

namespace SaltWorks.Silicon.Refine.Low.Port
open SaltWorks.Silicon.Refine
open SaltWorks.Silicon.Refine.Flat (Mem ix)
open SaltWorks.Silicon.Refine.Bytes
open SaltWorks.Silicon.Refine.Low.Design (LOOK AGAIN BACK GIVE DATA PUT PUTV POKE POKEV LAST PK1 PK1A PK1B PK2 PK2A PK2B WORD RESULT DONE
  Mine Shift Store lanesOf bitsOf mine_only mine_part mine_own)

/-! ## What is counted -/

/-- The clocks of one instruction where no loop is lost. -/
def price (i : W) : Nat :=
  if Mine i then (if Store i then 36 else 52) else if i.extractLsb' 0 7 = 0x23#7 then 20 else 12

/-- The same by requests: a fetch, by the word that it brings, and 8 more for a word's store. -/
def Req.cost (i : W) (r : Req) : Nat :=
  if r.instr = true then (if Mine i then (if Store i then 36 else 52) else 12) else if r.we = 15#4 then 8 else 0

/-- The requests' costs, where the first of the list is the `j`-th of all. -/
def costs (a : Nat → W) : Nat → List Req → Nat
  | _, [] => 0
  | j, r :: l => r.cost (a j) + costs a (j + 1) l

/-- The loops of 8 clocks that a request has cost once it has stood for `y` clocks: for a load, for a word's store, for a fetch or a part's store. -/
def Req.loops (r : Req) (y : Nat) : Nat :=
  if r.instr = false ∧ r.we = 0#4 then (y - 3) / 8 else if r.instr = false ∧ r.we = 15#4 then (if y < 4 then 0 else 1 + y / 8) else (y + 4) / 8

/-- For how many clocks before the clock `n` the port has been asked without a pause: the age of the request that stands in `n`. -/
def age (b : Nat → Board) : Nat → Nat
  | 0 => 0
  | n + 1 => if (b n).r.req = 1#1 then age b n + 1 else 0

/-- The loops lost before the clock `n`: each request that has been answered, by the clocks that it stood, the answer's own with them. -/
def lost (b : Nat → Board) (rdy : Nat → BitVec 1) : Nat → Nat
  | 0 => 0
  | n + 1 => lost b rdy n + if (b n).r.go (rdy n) then (b n).r.asks.loops (age b n + 1) else 0

theorem costs_append (a : Nat → W) : ∀ (l l' : List Req) (j : Nat), costs a j (l ++ l') = costs a j l + costs a (j + l.length) l'
  | [], l', j => by simp only [List.nil_append, costs, List.length_nil, Nat.add_zero, Nat.zero_add]
  | r :: l, l', j => by
    simp only [List.cons_append, costs, costs_append a l l' (j + 1), List.length_cons]
    rw [show j + 1 + l.length = j + (l.length + 1) by omega, Nat.add_assoc]

/-! ## What the design still has to do -/

/-- What is left to do for the word in hand, by the mode, and 4: a store's address comes in LOOK, before its request. -/
def due (m : BitVec 4) (job : BitVec 2) (mi st : Bool) : Nat :=
  let b := if job = WORD then (if mi = true then (if st = true then 36 else 52) else 12) else if job = RESULT then 28 else 8
  if m = LOOK then 4 else if m = DATA then 0 else if m = BACK then b else if m = AGAIN then b + 4
  else if m = GIVE ∨ m = LAST then 8 else if m = POKEV then 12 else if m = POKE then 16 else if m = PUTV then 20 else if m = PUT then 24
  else (if st = true then 12 else 28) + 4 * (15 - m.toNat)

def Core.due (m : BitVec 4) (k : Core) : Nat := Port.due m k.job (decide (Mine k.d)) (decide (Store k.d))

/-- The clocks in which a loop is lost: a loop ends with the request still there, in a mode that needs the port. -/
abbrev Late3 (m : BitVec 4) (t : BitVec 2) (req : BitVec 1) : Prop := t = 3#2 ∧ req = 1#1 ∧ (m = LOOK ∨ m = BACK ∨ m = PK2B)
abbrev Regs.Late (r : Regs) : Prop := Late3 r.mode r.t r.req

/-- What the design keeps beside `Inv`. -/
structure Regs.Ok (r : Regs) : Prop where
  inv  : r.Inv
  aim  : r.t = 0#2 → r.mode = PK2 → ¬ r.req = 1#1
  load : r.req = 1#1 → r.job = RESULT → ¬ Shift r.d ∧ ¬ Store r.d
  we   : r.req = 1#1 → (r.we = 0#4 ↔ ¬ r.job = DONE)

set_option synthInstance.maxSize 2048
set_option synthInstance.maxHeartbeats 200000

theorem ctl_aim : ∀ (mode : BitVec 4) (t job : BitVec 2) (req fetch rdy : BitVec 1) (sh st mi : Bool), Inv3 mode job req →
    (t = 0#2 → mode = PK2 → ¬ req = 1#1) → (t + 1#2 = 0#2 → (ctl mode t job req fetch rdy sh st mi).1 = PK2 → ¬ (ctl mode t job req fetch rdy sh st mi).2.2 = 1#1) := by
  decide +kernel

theorem ctl_load : ∀ (mode : BitVec 4) (t job : BitVec 2) (req fetch rdy : BitVec 1) (sh st mi : Bool), Inv3 mode job req →
    (t = 0#2 → mode = PK2 → ¬ req = 1#1) → (req = 1#1 → job = RESULT → ¬ sh = true ∧ ¬ st = true) →
    (ctl mode t job req fetch rdy sh st mi).2.2 = 1#1 → (ctl mode t job req fetch rdy sh st mi).2.1 = RESULT →
        ¬ (t = 3#2 ∧ mode = DATA) ∧ ¬ (t = 3#2 ∧ mode = PK2B ∧ st = true) ∧ ¬ ((req = 1#1 ∧ rdy = 1#1) ∧ job = WORD) ∧ ¬ sh = true ∧ ¬ st = true := by
  decide +kernel

theorem ctl_answer : ∀ (mode : BitVec 4) (t job : BitVec 2) (req fetch rdy : BitVec 1) (sh st mi : Bool), Inv3 mode job req →
    (t = 0#2 → mode = PK2 → ¬ req = 1#1) → (req = 1#1 → job = RESULT → ¬ sh = true ∧ ¬ st = true) →
    req = 1#1 → rdy = 1#1 → ¬ (ctl mode t job req fetch rdy sh st mi).2.2 = 1#1 := by
  decide +kernel

theorem ctl_stands : ∀ (mode : BitVec 4) (t job : BitVec 2) (req fetch rdy : BitVec 1) (sh st mi : Bool), Inv3 mode job req →
    (t = 0#2 → mode = PK2 → ¬ req = 1#1) → (req = 1#1 → job = RESULT → ¬ sh = true ∧ ¬ st = true) →
    req = 1#1 → ¬ rdy = 1#1 → (ctl mode t job req fetch rdy sh st mi).2.2 = 1#1 ∧ (ctl mode t job req fetch rdy sh st mi).2.1 = job := by
  decide +kernel

theorem Regs.Ok.fin {r : Regs} (h : r.Ok) (uo : BitVec 8) (uio : BitVec 2) (z : BitVec 1) (q : W) :
    (r.t + 1#2 = 0#2 → (r.edge uo uio z q).mode = PK2 → ¬ (r.edge uo uio z q).req = 1#1)
    ∧ ((r.edge uo uio z q).req = 1#1 → (r.edge uo uio z q).job = RESULT →
        ¬ (r.t = 3#2 ∧ r.mode = DATA) ∧ ¬ (r.t = 3#2 ∧ r.mode = PK2B ∧ Store r.d) ∧ ¬ (r.go z ∧ r.job = WORD) ∧ ¬ Shift r.d ∧ ¬ Store r.d)
    ∧ (r.req = 1#1 → z = 1#1 → ¬ (r.edge uo uio z q).req = 1#1)
    ∧ (r.req = 1#1 → ¬ z = 1#1 → (r.edge uo uio z q).req = 1#1 ∧ (r.edge uo uio z q).job = r.job) := by
  have e := edge_ctl r uo uio z q
  have l : r.req = 1#1 → r.job = RESULT → ¬ decide (Shift r.d) = true ∧ ¬ decide (Store r.d) = true := by
    simp only [decide_eq_true_eq]; exact h.load
  have i := And.intro (ctl_aim _ r.t _ _ r.fetch z (decide (Shift r.d)) (decide (Store r.d)) (decide (Mine r.d)) h.inv h.aim)
    (And.intro (ctl_load _ r.t _ _ r.fetch z (decide (Shift r.d)) (decide (Store r.d)) (decide (Mine r.d)) h.inv h.aim l)
    (And.intro (ctl_answer _ r.t _ _ r.fetch z (decide (Shift r.d)) (decide (Store r.d)) (decide (Mine r.d)) h.inv h.aim l)
      (ctl_stands _ r.t _ _ r.fetch z (decide (Shift r.d)) (decide (Store r.d)) (decide (Mine r.d)) h.inv h.aim l)))
  rw [← e] at i
  simp only [decide_eq_true_eq] at i
  exact i

/-- Where a request stands on, it stands as it is. -/
theorem we_stands {r : Regs} (h : r.Ok) (rq : r.req = 1#1) (uo : BitVec 8) (uio : BitVec 2) (z : BitVec 1) (q : W) : (r.edge uo uio z q).we = r.we := by
  have c1 : ¬ (r.t = 3#2 ∧ r.mode = LOOK ∧ ¬ r.req = 1#1) := fun k => k.2.2 rq
  have c2 : ¬ (r.t = 0#2 ∧ r.mode = PK2) := fun k => h.aim k.1 k.2 rq
  have c3 : ¬ (r.t = 3#2 ∧ r.mode = DATA) := fun k => by
    have := h.inv rq; rw [k.2] at this; revert this; generalize r.job = j; revert j; decide
  have c4 : ¬ (r.t = 3#2 ∧ r.mode = PK2B ∧ Store r.d) := fun k => by
    have i := h.inv rq
    rw [k.2.1] at i
    have : r.job = RESULT := by revert i; generalize r.job = j; revert j; decide
    exact (h.load rq this).2 k.2.2
  unfold Regs.edge
  simp only [c1, c2, c3, c4, or_false, if_false]

theorem ok_edge {r : Regs} (h : r.Ok) (uo : BitVec 8) (uio : BitVec 2) (z : BitVec 1) (q : W) : (r.edge uo uio z q).Ok := by
  obtain ⟨f1, f2, f3, f4⟩ := h.fin uo uio z q
  refine ⟨inv_edge h.inv _ _ _ _, f1, fun k j => ?_, fun k => ?_⟩
  · obtain ⟨n1, n2, n3, n4⟩ := f2 k j
    have d : (r.edge uo uio z q).d = r.d := by unfold Regs.edge; simp only [n1, n2, n3, if_false]
    rw [d]; exact n4
  · by_cases rq : r.req = 1#1
    · by_cases g : z = 1#1
      · exact absurd k (f3 rq g)
      · rw [we_stands h rq, (f4 rq g).2]; exact h.we rq
    · -- a new request
      revert k
      unfold Regs.edge Regs.go
      dsimp only
      by_cases c1 : r.t = 3#2 ∧ r.mode = LOOK ∧ ¬ r.req = 1#1
      · intro _; rw [if_pos (.inl c1), if_pos c1]; decide
      by_cases c2 : r.t = 0#2 ∧ r.mode = PK2
      · have n3 : ¬ (r.t = 3#2 ∧ r.mode = DATA) := fun k => by rw [c2.1] at k; exact absurd k.1 (by decide)
        have n4 : ¬ (r.t = 3#2 ∧ r.mode = PK2B ∧ Store r.d) := fun k => by rw [c2.1] at k; exact absurd k.1 (by decide)
        intro _; rw [if_pos (.inr c2), if_neg c1, if_neg (not_or.mpr ⟨n3, n4⟩), if_pos c2]; decide
      rw [if_neg (not_or.mpr ⟨c1, c2⟩), if_neg c1, if_neg c1]
      by_cases c3 : r.t = 3#2 ∧ r.mode = DATA
      · intro _; rw [if_pos c3, if_pos (.inl c3)]; decide
      by_cases c4 : r.t = 3#2 ∧ r.mode = PK2B ∧ Store r.d
      · intro _; rw [if_neg c3, if_pos c4, if_pos (.inr c4)]
        exact ⟨fun k => absurd k (bits_not_zero _ _), fun k => absurd rfl k⟩
      intro k
      rw [if_neg (fun c => c.elim c3 (fun c => c.elim c4 (fun c => c2 c.1))), if_neg (fun g => rq g.1)] at k
      exact absurd k rq

/-! ## How long a request has stood, by the mode -/

/-- `f`: it is a word's store. -/
def Phase (m : BitVec 4) (t : Nat) (job : BitVec 2) (f : Prop) (y : Nat) : Prop :=
  (job = RESULT ∧ ((m = PK2 ∧ y + 1 = t) ∨ (m = PK2A ∧ y = 3 + t) ∨ (m = PK2B ∧ y = 7 + t) ∨ (m = AGAIN ∧ 11 ≤ y ∧ y % 8 = 3 + t)
      ∨ (m = BACK ∧ 15 ≤ y ∧ (y + 1) % 8 = t)))
  ∨ (job = DONE ∧ f ∧ ((m = LOOK ∧ y = t) ∨ (m = BACK ∧ y % 8 = 4 + t) ∨ (m = AGAIN ∧ 8 ≤ y ∧ y % 8 = t)))
  ∨ ((job = WORD ∨ job = DONE ∧ ¬ f) ∧ ((m = BACK ∧ y % 8 = t) ∨ (m = AGAIN ∧ y % 8 = 4 + t)))

abbrev Regs.Phase (r : Regs) (y : Nat) : Prop := Port.Phase r.mode r.t.toNat r.job (r.we = 15#4) y

theorem t_cases (t : BitVec 2) : (t = 0#2 ∧ t.toNat = 0) ∨ (t = 1#2 ∧ t.toNat = 1) ∨ (t = 2#2 ∧ t.toNat = 2) ∨ (t = 3#2 ∧ t.toNat = 3) := by
  revert t; decide

/-- In one more clock a request costs a loop exactly if the clock is late. -/
theorem loops_step {r : Regs} (h : r.Ok) (rq : r.req = 1#1) {y : Nat} (p : r.Phase y) :
    r.asks.loops (y + 1) = r.asks.loops y + if r.Late then 1 else 0 := by
  have w := h.we rq
  unfold Req.loops Regs.asks Regs.Late Late3
  dsimp only
  rcases p with ⟨j, p⟩ | ⟨j, f, p⟩ | ⟨j, p⟩
  · have w0 : r.we = 0#4 := w.mpr (by rw [j]; decide)
    rw [if_pos ⟨by rw [j]; rfl, w0⟩, if_pos ⟨by rw [j]; rfl, w0⟩]
    rcases p with ⟨m, p⟩ | ⟨m, p⟩ | ⟨m, p⟩ | ⟨m, p, p'⟩ | ⟨m, p, p'⟩ <;>
      rcases t_cases r.t with ⟨t, e⟩ | ⟨t, e⟩ | ⟨t, e⟩ | ⟨t, e⟩ <;> simp +decide [m, t, rq] <;> omega
  · have w0 : ¬ r.we = 0#4 := by rw [f]; decide
    have n0 : ¬ (decide (r.job = WORD) = false ∧ r.we = 0#4) := fun k => w0 k.2
    have n1 : decide (r.job = WORD) = false ∧ r.we = 15#4 := ⟨by rw [j]; rfl, f⟩
    rw [if_neg n0, if_neg n0, if_pos n1, if_pos n1]
    rcases p with ⟨m, p⟩ | ⟨m, p⟩ | ⟨m, p, p'⟩ <;>
      rcases t_cases r.t with ⟨t, e⟩ | ⟨t, e⟩ | ⟨t, e⟩ | ⟨t, e⟩ <;> simp +decide [m, t, rq] <;> (repeat' split) <;> omega
  · have n1 : ¬ (decide (r.job = WORD) = false ∧ r.we = 0#4) := by
      rintro ⟨k1, k2⟩
      rcases j with j | ⟨j, -⟩
      · rw [j] at k1; exact absurd k1 (by decide)
      · exact w.mp k2 j
    have n2 : ¬ (decide (r.job = WORD) = false ∧ r.we = 15#4) := by
      rintro ⟨k1, k2⟩
      rcases j with j | ⟨-, j⟩
      · rw [j] at k1; exact absurd k1 (by decide)
      · exact j k2
    rw [if_neg n1, if_neg n1, if_neg n2, if_neg n2]
    rcases p with ⟨m, p⟩ | ⟨m, p⟩ <;>
      rcases t_cases r.t with ⟨t, e⟩ | ⟨t, e⟩ | ⟨t, e⟩ | ⟨t, e⟩ <;> simp +decide [m, t, rq] <;> omega

/-- The mode after a clock with a request. -/
theorem mode_stands {r : Regs} (h : r.Ok) (rq : r.req = 1#1) (uo : BitVec 8) (uio : BitVec 2) (z : BitVec 1) (q : W) :
    (r.edge uo uio z q).mode = if r.t = 3#2 then (if r.mode = LOOK ∨ r.mode = AGAIN then BACK else if r.mode = BACK ∨ r.mode = PK2B then AGAIN
      else r.mode + 1#4) else r.mode := by
  by_cases t : r.t = 3#2
  · rw [if_pos t]
    refine (if_pos t).trans ?_
    unfold Regs.nextMode
    have i := h.inv rq
    rcases i with ⟨m, -⟩ | m | m | ⟨m | m | m, j⟩
    · rw [m, rq]; rfl
    · rw [m]; rfl
    · rw [m, rq]; rfl
    · rw [m]; rfl
    · rw [m]; rfl
    · rw [m, rq, if_neg (h.load rq j).2]; rfl
  · rw [if_neg t]; exact if_neg t

theorem phase_step {r : Regs} (h : r.Ok) (rq : r.req = 1#1) {y : Nat} (p : r.Phase y) (uo : BitVec 8) (uio : BitVec 2) {z : BitVec 1} (q : W)
    (g : ¬ z = 1#1) : (r.edge uo uio z q).Phase (y + 1) := by
  have M := mode_stands h rq uo uio z q
  unfold Regs.Phase
  rw [we_stands h rq, ((h.fin uo uio z q).2.2.2 rq g).2, show (r.edge uo uio z q).t = r.t + 1#2 from rfl, M]
  rcases p with ⟨j, p⟩ | ⟨j, f, p⟩ | ⟨j, p⟩
  · refine .inl ⟨j, ?_⟩
    rcases p with ⟨m, p⟩ | ⟨m, p⟩ | ⟨m, p⟩ | ⟨m, p, p'⟩ | ⟨m, p, p'⟩ <;>
      rcases t_cases r.t with ⟨t, e⟩ | ⟨t, e⟩ | ⟨t, e⟩ | ⟨t, e⟩ <;> rw [t, m] <;> simp +decide <;> omega
  · refine .inr (.inl ⟨j, f, ?_⟩)
    rcases p with ⟨m, p⟩ | ⟨m, p⟩ | ⟨m, p, p'⟩ <;>
      rcases t_cases r.t with ⟨t, e⟩ | ⟨t, e⟩ | ⟨t, e⟩ | ⟨t, e⟩ <;> rw [t, m] <;> simp +decide <;> omega
  · refine .inr (.inr ⟨j, ?_⟩)
    rcases p with ⟨m, p⟩ | ⟨m, p⟩ <;>
      rcases t_cases r.t with ⟨t, e⟩ | ⟨t, e⟩ | ⟨t, e⟩ | ⟨t, e⟩ <;> rw [t, m] <;> simp +decide <;> omega

/-! ## One clock -/

/-- The balance: `due` once the clock is over, for a clock that keeps `core`. `mi'` and `st'` are of the word that the design has, `mi` and `st` of
the word that it will have once a fetch that stands is answered. -/
theorem due_ctl : ∀ (mode : BitVec 4) (t job : BitVec 2) (req fetch : BitVec 1) (st mi st' mi' : Bool), Inv3 mode job req →
    (¬ (req = 1#1 ∧ job = WORD) → st' = st ∧ mi' = mi) → (req = 1#1 → job = RESULT → ¬ st' = true) →
    ¬ (t = 3#2 ∧ ((mode = LOOK ∧ ¬ req = 1#1) ∨ mode = DATA ∨ (mode = PK2B ∧ st' = true))) →
    due (ctl mode t job req fetch 0#1 false st' mi').1 job mi st + 1 + t.toNat
      = due mode job mi st + (t + 1#2).toNat + 8 * (if Late3 mode t req then 1 else 0) := by
  decide +kernel

/-- What `law_run` says of a board in the clock `n`: `y` is the age of the request that stands, and `e` counts the loops that the answered ones cost. -/
def Law (a : Nat → W) (b : Board) (n y e : Nat) : Prop :=
  n + (core a b).due b.r.mode = costs a 0 b.asked + b.r.t.toNat + 4 + 8 * (e + if b.r.req = 1#1 then b.r.asks.loops y else 0)

theorem core_job (a : Nat → W) (b : Board) : (core a b).job = b.r.job := by unfold core; split <;> rfl

theorem edge_mode (r : Regs) (uo : BitVec 8) (uio : BitVec 2) (z : BitVec 1) (q : W) :
    (r.edge uo uio z q).mode = (ctl r.mode r.t r.job r.req r.fetch 0#1 false (decide (Store r.d)) (decide (Mine r.d))).1 := by
  have := congrArg Prod.fst (edge_ctl r uo uio z q)
  exact this

theorem bits_not_all (d x : W) : ¬ bitsOf d x = 15#4 := by
  unfold bitsOf
  split
  · split <;> decide
  · generalize x.extractLsb' 0 2 = j; revert j; decide

theorem cost_word {r : Req} (h : r.instr = true) (i : W) : r.cost i = if Mine i then (if Store i then 36 else 52) else 12 := if_pos h
theorem cost_none {r : Req} (h : r.instr = false) (h' : ¬ r.we = 15#4) (i : W) : r.cost i = 0 := by
  unfold Req.cost; rw [if_neg (by rw [h]; decide), if_neg h']
theorem cost_store {r : Req} (h : r.instr = false) (h' : r.we = 15#4) (i : W) : r.cost i = 8 := by
  unfold Req.cost; rw [if_neg (by rw [h]; decide), if_pos h']

theorem costs_snoc (a : Nat → W) (l : List Req) (r : Req) : costs a 0 (l ++ [r]) = costs a 0 l + r.cost (a l.length) := by
  rw [costs_append, Nat.zero_add]; rfl

theorem asked_idle {b : Board} (h : ¬ b.r.req = 1#1) : b.asked = b.log := if_neg h
theorem asked_stands {b : Board} (h : b.r.req = 1#1) : b.asked = b.log ++ [b.r.asks] := if_pos h

theorem due_pk1b : ∀ (j j' : BitVec 2) (mi st : Bool), due PK1B j mi st = due PK2 j' mi st + 4 := by decide
theorem due_pk2 : ∀ (j j' : BitVec 2) (mi st : Bool), due PK2 j mi st = due PK2 j' mi st := by decide

/-- ⭐ One clock keeps the balance, whatever the machine shows and whether an answer comes or not. -/
theorem balance {r : Regs} (h : r.Ok) (log : List Req) (rdy : Nat → BitVec 1) (a : Nat → W) (n : Nat) (p : BitVec 8 × BitVec 2) :
    (core a (clock rdy a (⟨r, log⟩, n) p).1).due (clock rdy a (⟨r, log⟩, n) p).1.r.mode + 1 + costs a 0 (Board.asked ⟨r, log⟩) + r.t.toNat
      = (core a ⟨r, log⟩).due r.mode + costs a 0 (clock rdy a (⟨r, log⟩, n) p).1.asked + (r.t + 1#2).toNat + 8 * (if r.Late then 1 else 0) := by
  by_cases c1 : r.t = 3#2 ∧ r.mode = LOOK ∧ ¬ r.req = 1#1
  · -- an address comes
    obtain ⟨t, m, rq⟩ := c1
    have g : ¬ r.go (rdy n) := fun k => rq k.1
    have R : (clock rdy a (⟨r, log⟩, n) p).1.r.req = r.fetch := if_pos ⟨t, m, rq⟩
    have J : (clock rdy a (⟨r, log⟩, n) p).1.r.job = WORD := if_pos ⟨t, m, rq⟩
    have L : (clock rdy a (⟨r, log⟩, n) p).1.log = log := if_neg g
    have M : (clock rdy a (⟨r, log⟩, n) p).1.r.mode = if r.fetch = 1#1 then BACK else DATA := by
      refine (if_pos t).trans ?_; unfold Regs.nextMode; rw [if_pos m, if_neg rq]
    have z : ¬ r.Late := fun k => rq k.2.1
    rw [if_neg z, asked_idle (b := ⟨r, log⟩) rq, m, t]
    revert R J L M
    generalize (clock rdy a (⟨r, log⟩, n) p).1 = b
    intro R J L M
    by_cases f : r.fetch = 1#1
    · rw [f] at R
      rw [if_pos f] at M
      rw [asked_stands R, L, costs_snoc, cost_word (by show decide (b.r.job = WORD) = true; rw [J]; rfl), M]
      unfold core Core.due
      rw [if_pos R, J, L]
      show (if decide (Mine (a log.length)) = true then (if decide (Store (a log.length)) = true then 36 else 52) else 12) + 1 + costs a 0 log + 3
        = 4 + (costs a 0 log + _) + 0 + 8 * 0
      simp only [decide_eq_true_eq]
      omega
    · rw [if_neg f] at M
      rw [asked_idle (by rw [R]; exact f), L, M]
      show 0 + 1 + costs a 0 log + 3 = 4 + costs a 0 log + 0 + 8 * 0
      omega
  by_cases c2 : r.t = 3#2 ∧ r.mode = DATA
  · -- a word's store
    obtain ⟨t, m⟩ := c2
    have rq : ¬ r.req = 1#1 := by
      intro g; have := h.inv g; rw [m] at this; revert this; generalize r.job = j; revert j; decide
    have g : ¬ r.go (rdy n) := fun k => rq k.1
    have k : r.t = 3#2 ∧ r.mode = DATA := ⟨t, m⟩
    have n1 : ¬ r.mode = LOOK := by rw [m]; decide
    have n3 : ¬ r.mode = PK2 := by rw [m]; decide
    have R : (clock rdy a (⟨r, log⟩, n) p).1.r.req = 1#1 := by
      unfold clock Regs.edge; simp only [eq_false n1, eq_true k, false_and, and_false, true_or, if_false, if_true]
    have J : (clock rdy a (⟨r, log⟩, n) p).1.r.job = DONE := by
      unfold clock Regs.edge; simp only [eq_false n1, eq_true k, false_and, and_false, true_or, if_false, if_true]
    have E : (clock rdy a (⟨r, log⟩, n) p).1.r.we = 15#4 := by
      unfold clock Regs.edge; simp only [eq_false n1, eq_false n3, eq_true k, false_and, and_false, or_false, if_false, if_true]
    have L : (clock rdy a (⟨r, log⟩, n) p).1.log = log := if_neg g
    have M : (clock rdy a (⟨r, log⟩, n) p).1.r.mode = LOOK := by
      refine (if_pos t).trans ?_; unfold Regs.nextMode; rw [m]; rfl
    have z : ¬ r.Late := fun k => rq k.2.1
    rw [if_neg z, asked_idle (b := ⟨r, log⟩) rq, m, t]
    revert R J E L M
    generalize (clock rdy a (⟨r, log⟩, n) p).1 = b
    intro R J E L M
    rw [asked_stands R, L, costs_snoc, cost_store (by show decide (b.r.job = WORD) = false; rw [J]; rfl) E, M]
    show 4 + 1 + costs a 0 log + 3 = 0 + (costs a 0 log + 8) + 0 + 8 * 0
    omega
  by_cases c3 : r.t = 3#2 ∧ r.mode = PK1B
  · -- the register comes
    obtain ⟨t, m⟩ := c3
    have rq : ¬ r.req = 1#1 := by
      intro g; have := h.inv g; rw [m] at this; revert this; generalize r.job = j; revert j; decide
    have g : ¬ r.go (rdy n) := fun k => rq k.1
    have n1 : ¬ r.mode = LOOK := by rw [m]; decide
    have n2 : ¬ r.mode = DATA := by rw [m]; decide
    have n3 : ¬ r.mode = PK2 := by rw [m]; decide
    have n4 : ¬ r.mode = PK2B := by rw [m]; decide
    have R : ¬ (clock rdy a (⟨r, log⟩, n) p).1.r.req = 1#1 := by
      unfold clock Regs.edge; simp only [n1, n2, n3, n4, g, false_and, and_false, or_false, if_false]; exact rq
    have D : (clock rdy a (⟨r, log⟩, n) p).1.r.d = r.d := by
      unfold clock Regs.edge; simp only [n2, n4, g, false_and, and_false, if_false]
    have L : (clock rdy a (⟨r, log⟩, n) p).1.log = log := if_neg g
    have M : (clock rdy a (⟨r, log⟩, n) p).1.r.mode = PK2 := by
      refine (if_pos t).trans ?_; unfold Regs.nextMode; rw [m]; rfl
    have z : ¬ r.Late := fun k => rq k.2.1
    rw [if_neg z, asked_idle (b := ⟨r, log⟩) rq, asked_idle R, core_idle (b := ⟨r, log⟩) rq, core_idle R, L, M, m, t, D]
    show due PK2 _ _ _ + 1 + costs a 0 log + 3 = due PK1B r.job _ _ + costs a 0 log + 0 + 8 * 0
    rw [due_pk1b r.job (clock rdy a (⟨r, log⟩, n) p).1.r.job]
    dsimp only
    omega
  by_cases c4 : r.t = 3#2 ∧ r.mode = PK2B ∧ Store r.d
  · -- a store of the six
    obtain ⟨t, m, s⟩ := c4
    have rq : ¬ r.req = 1#1 := fun g => by
      have i := h.inv g
      rw [m] at i
      have : r.job = RESULT := by revert i; generalize r.job = j; revert j; decide
      exact (h.load g this).2 s
    have z : ¬ r.Late := fun k => rq k.2.1
    obtain ⟨-, M, C⟩ := part_clock (rdy := rdy) (a := a) (e := (⟨r, log⟩, n)) t m s rq p.1
    rw [show clock rdy a (⟨r, log⟩, n) p = clock rdy a (⟨r, log⟩, n) (p.1, 3) from
      clock_kind rdy a (⟨r, log⟩, n) p.1 p.2 3 (fun k => by rw [show r.t = 0#2 from k] at t; exact absurd t (by decide))]
    rw [if_neg z, asked_idle (b := ⟨r, log⟩) rq, ← core_log a (clock rdy a (⟨r, log⟩, n) (p.1, 3)).1, C, M, m, t]
    dsimp only
    rw [costs_snoc, cost_none rfl (bits_not_all _ _), core_idle (b := ⟨r, log⟩) rq]
    show 8 + 1 + costs a 0 log + 3 = due PK2B r.job (decide (Mine r.d)) (decide (Store r.d)) + (costs a 0 log + 0) + 0 + 8 * 0
    rw [decide_eq_true s, show due PK2B r.job (decide (Mine r.d)) true = 12 from rfl]
    omega
  by_cases c5 : r.t = 3#2 ∧ r.mode = PK2B ∧ Shift r.d
  · -- a shift
    obtain ⟨t, m, s⟩ := c5
    have rq : ¬ r.req = 1#1 := fun g => by
      have i := h.inv g
      rw [m] at i
      have : r.job = RESULT := by revert i; generalize r.job = j; revert j; decide
      exact (h.load g this).1 s
    have z : ¬ r.Late := fun k => rq k.2.1
    obtain ⟨-, M, -, C⟩ := shift_clock (rdy := rdy) (a := a) (e := (⟨r, log⟩, n)) t m s rq p.1
    rw [show clock rdy a (⟨r, log⟩, n) p = clock rdy a (⟨r, log⟩, n) (p.1, 3) from
      clock_kind rdy a (⟨r, log⟩, n) p.1 p.2 3 (fun k => by rw [show r.t = 0#2 from k] at t; exact absurd t (by decide))]
    rw [if_neg z, asked_idle (b := ⟨r, log⟩) rq, ← core_log a (clock rdy a (⟨r, log⟩, n) (p.1, 3)).1, C, M, m, t]
    dsimp only
    rw [core_idle (b := ⟨r, log⟩) rq]
    show 24 + 1 + costs a 0 log + 3 = due PK2B r.job (decide (Mine r.d)) (decide (Store r.d)) + costs a 0 log + 0 + 8 * 0
    rw [decide_eq_false (fun k : Store r.d => k.2 s), show due PK2B r.job (decide (Mine r.d)) false = 28 from rfl]
    omega
  by_cases c6 : r.t = 0#2 ∧ r.mode = PK2
  · -- the address of a load
    obtain ⟨t, m⟩ := c6
    have rq : ¬ r.req = 1#1 := h.aim t m
    have g : ¬ r.go (rdy n) := fun k => rq k.1
    have u : ¬ r.t = 3#2 := by rw [t]; decide
    have k : r.t = 0#2 ∧ r.mode = PK2 := ⟨t, m⟩
    have J : (clock rdy a (⟨r, log⟩, n) p).1.r.job = RESULT := by
      unfold clock Regs.edge; simp only [eq_false u, eq_true k, false_and, or_false, if_false, if_true]
    have E : (clock rdy a (⟨r, log⟩, n) p).1.r.we = 0#4 := if_pos (.inr k)
    have D : (clock rdy a (⟨r, log⟩, n) p).1.r.d = r.d := by
      unfold clock Regs.edge; simp only [u, g, false_and, if_false]
    have L : (clock rdy a (⟨r, log⟩, n) p).1.log = log := if_neg g
    have M : (clock rdy a (⟨r, log⟩, n) p).1.r.mode = PK2 := (if_neg u).trans m
    have z : ¬ r.Late := fun k => rq k.2.1
    have C : costs a 0 (clock rdy a (⟨r, log⟩, n) p).1.asked = costs a 0 log := by
      by_cases R : (clock rdy a (⟨r, log⟩, n) p).1.r.req = 1#1
      · rw [asked_stands R, L, costs_snoc, cost_none (by show decide (Regs.job _ = WORD) = false; rw [J]; rfl) (by show ¬ Regs.we _ = _; rw [E]; decide)]; rfl
      · rw [asked_idle R, L]
    have K : (core a (clock rdy a (⟨r, log⟩, n) p).1).d = r.d := by
      unfold core; rw [J, D]; split <;> rfl
    rw [if_neg z, asked_idle (b := ⟨r, log⟩) rq, C, M, m, t]
    unfold Core.due
    rw [K, core_idle (b := ⟨r, log⟩) rq, due_pk2 _ r.job]
    show _ + 1 + costs a 0 log + 0 = _ + costs a 0 log + 1 + 8 * 0
    dsimp only
    omega
  -- the port, `x` and `d` are left alone
  have Q : r.Quiet := by
    refine ⟨?_, c6⟩
    rintro ⟨t, k | k | k | ⟨k, k' | k'⟩⟩
    · exact c1 ⟨t, k⟩
    · exact c2 ⟨t, k⟩
    · exact c3 ⟨t, k⟩
    · exact c4 ⟨t, k, k'⟩
    · exact c5 ⟨t, k, k'⟩
  obtain ⟨C, -⟩ := quiet_clock (rdy := rdy) (a := a) (c := (⟨r, log⟩, n)) Q p
  rw [← core_log a (clock rdy a (⟨r, log⟩, n) p).1, C, core_log]
  have B := due_ctl r.mode r.t r.job r.req r.fetch (decide (Store (core a ⟨r, log⟩).d)) (decide (Mine (core a ⟨r, log⟩).d)) (decide (Store r.d))
    (decide (Mine r.d)) h.inv (fun k => by
      have : (core a ⟨r, log⟩).d = r.d := by
        unfold core
        by_cases rq : r.req = 1#1
        · rw [if_pos (show (Board.mk r log).r.req = 1#1 from rq)]; exact if_neg fun j => k ⟨rq, j⟩
        · rw [if_neg (show ¬ (Board.mk r log).r.req = 1#1 from rq)]
      rw [this]; exact ⟨rfl, rfl⟩)
    (fun k j => by rw [decide_eq_true_eq]; exact (h.load k j).2)
    (by rw [decide_eq_true_eq]; exact fun ⟨t, k⟩ => k.elim (fun k => c1 ⟨t, k⟩) (fun k => k.elim (fun k => c2 ⟨t, k⟩) (fun k => c4 ⟨t, k⟩)))
  rw [← edge_mode r p.1 p.2 (rdy n) (a log.length)] at B
  unfold Core.due
  rw [core_job]
  have B' : due (clock rdy a (⟨r, log⟩, n) p).1.r.mode r.job (decide (Mine (core a ⟨r, log⟩).d)) (decide (Store (core a ⟨r, log⟩).d)) + 1 + r.t.toNat
    = due r.mode r.job (decide (Mine (core a ⟨r, log⟩).d)) (decide (Store (core a ⟨r, log⟩).d)) + (r.t + 1#2).toNat + 8 * (if r.Late then 1 else 0) := B
  dsimp only at B' ⊢
  omega

theorem loops_zero (r : Req) : r.loops 0 = 0 := by
  unfold Req.loops; split
  · rfl
  · split <;> rfl

/-- A request that comes has the age 0. -/
theorem phase_new {r : Regs} (rq : ¬ r.req = 1#1) (uo : BitVec 8) (uio : BitVec 2) (z : BitVec 1) (q : W)
    (k : (r.edge uo uio z q).req = 1#1) : (r.edge uo uio z q).Phase 0 := by
  have g : ¬ r.go z := fun k => rq k.1
  have T : (r.edge uo uio z q).t = r.t + 1#2 := rfl
  by_cases c1 : r.t = 3#2 ∧ r.mode = LOOK ∧ ¬ r.req = 1#1
  · have f : r.fetch = 1#1 := (if_pos c1).symm.trans k
    refine .inr (.inr ⟨.inl (if_pos c1), .inl ⟨?_, by rw [T, c1.1]; rfl⟩⟩)
    refine (if_pos c1.1).trans ?_; unfold Regs.nextMode; rw [if_pos c1.2.1, if_neg rq, if_pos f]
  by_cases c2 : r.t = 3#2 ∧ r.mode = DATA
  · have n3 : ¬ r.mode = PK2 := by rw [c2.2]; decide
    refine .inr (.inl ⟨?_, ?_, .inl ⟨?_, by rw [T, c2.1]; rfl⟩⟩)
    · unfold Regs.edge; simp only [eq_false c1, eq_true c2, true_or, if_false, if_true]
    · unfold Regs.edge; simp only [eq_false c1, eq_false n3, eq_true c2, and_false, or_false, if_false, if_true]
    · refine (if_pos c2.1).trans ?_; unfold Regs.nextMode; rw [c2.2]; rfl
  by_cases c4 : r.t = 3#2 ∧ r.mode = PK2B ∧ Store r.d
  · have n3 : ¬ r.mode = PK2 := by rw [c4.2.1]; decide
    refine .inr (.inr ⟨.inr ⟨?_, ?_⟩, .inl ⟨?_, by rw [T, c4.1]; rfl⟩⟩)
    · unfold Regs.edge; simp only [eq_false c1, eq_true c4, or_true, if_false, if_true]
    · have : (r.edge uo uio z q).we = bitsOf r.d r.x := by
        unfold Regs.edge; simp only [eq_false c1, eq_false c2, eq_false n3, eq_true c4, and_false, or_false, if_false, if_true]
      rw [this]; exact bits_not_all _ _
    · refine (if_pos c4.1).trans ?_; unfold Regs.nextMode; rw [c4.2.1]; exact if_pos c4.2.2
  by_cases c6 : r.t = 0#2 ∧ r.mode = PK2
  · have u : ¬ r.t = 3#2 := by rw [c6.1]; decide
    refine .inl ⟨?_, .inl ⟨(if_neg u).trans c6.2, by rw [T, c6.1]; rfl⟩⟩
    unfold Regs.edge; simp only [eq_false u, eq_true c6, false_and, or_false, if_false, if_true]
  · refine absurd k ?_
    unfold Regs.edge
    simp only [c1, c2, c4, c6, g, false_and, or_false, if_false]
    exact rq

theorem law_step {b : Board} (h : b.r.Ok) {n y e : Nat} {a : Nat → W} (ph : b.r.req = 1#1 → b.r.Phase y) (w : Law a b n y e)
    (rdy : Nat → BitVec 1) (p : BitVec 8 × BitVec 2) :
    Law a (clock rdy a (b, n) p).1 (n + 1) (if b.r.req = 1#1 then y + 1 else 0) (e + if b.r.go (rdy n) then b.r.asks.loops (y + 1) else 0) := by
  obtain ⟨r, log⟩ := b
  change r.Ok at h
  change r.req = 1#1 → r.Phase y at ph
  have B := balance h log rdy a n p
  unfold Law at w ⊢
  dsimp only at w ⊢
  have X : (e + if r.go (rdy n) then r.asks.loops (y + 1) else 0)
      + (if (clock rdy a (⟨r, log⟩, n) p).1.r.req = 1#1 then (clock rdy a (⟨r, log⟩, n) p).1.r.asks.loops (if r.req = 1#1 then y + 1 else 0) else 0)
      = (e + if r.req = 1#1 then r.asks.loops y else 0) + if r.Late then 1 else 0 := by
    obtain ⟨-, -, f3, f4⟩ := h.fin p.1 p.2 (rdy n) (a log.length)
    by_cases rq : r.req = 1#1
    · have S := loops_step h rq (ph rq)
      by_cases g : rdy n = 1#1
      · rw [if_pos ⟨rq, g⟩, if_neg (show ¬ (clock rdy a (⟨r, log⟩, n) p).1.r.req = 1#1 from f3 rq g), if_pos rq, S]; omega
      · have A : (clock rdy a (⟨r, log⟩, n) p).1.r.asks.loops (y + 1) = r.asks.loops (y + 1) := by
          unfold Req.loops Regs.asks
          dsimp only
          rw [show (clock rdy a (⟨r, log⟩, n) p).1.r.job = r.job from (f4 rq g).2,
            show (clock rdy a (⟨r, log⟩, n) p).1.r.we = r.we from we_stands h rq _ _ _ _]
        rw [if_neg (fun k : r.go (rdy n) => g k.2), if_pos (show (clock rdy a (⟨r, log⟩, n) p).1.r.req = 1#1 from (f4 rq g).1), if_pos rq, if_pos rq, A, S]
        omega
    · rw [if_neg (fun k : r.go (rdy n) => rq k.1), if_neg rq, if_neg rq, if_neg (fun k : r.Late => rq k.2.1), loops_zero]
      split <;> rfl
  rw [X, show (clock rdy a (⟨r, log⟩, n) p).1.r.t = r.t + 1#2 from rfl]
  omega

/-! ## The whole run -/

section
variable {M : PinMachine} {rdy : Nat → BitVec 1} {q a : Nat → W} {r0 : BitVec 5 → W} {r : Regs}

theorem ok_reset (hr0 : ¬ r.req = 1#1) : r.Ok := ⟨fun g => absurd g hr0, fun _ _ => hr0, fun g => absurd g hr0, fun g => absurd g hr0⟩

theorem ok_run (hr0 : ¬ r.req = 1#1) : ∀ n, (onPort M rdy q r0 r n).2.r.Ok
  | 0 => ok_reset hr0
  | n + 1 => ok_edge (ok_run hr0 n) _ _ _ _

theorem phase_run (hr0 : ¬ r.req = 1#1) : ∀ n, (onPort M rdy q r0 r n).2.r.req = 1#1 →
    (onPort M rdy q r0 r n).2.r.Phase (age (fun n => (onPort M rdy q r0 r n).2) n)
  | 0 => fun g => absurd g hr0
  | n + 1 => fun g => by
    have h := ok_run (M := M) (rdy := rdy) (q := q) (r0 := r0) hr0 n
    show Regs.Phase _ (if (onPort M rdy q r0 r n).2.r.req = 1#1 then age (fun n => (onPort M rdy q r0 r n).2) n + 1 else 0)
    by_cases rq : (onPort M rdy q r0 r n).2.r.req = 1#1
    · rw [if_pos rq]
      exact phase_step h rq (phase_run hr0 n rq) _ _ _ fun z => (h.fin _ _ _ _).2.2.1 rq z g
    · rw [if_neg rq]; exact phase_new rq _ _ _ _ g

/-- ⭐ `Law` in every clock, whatever the machine does. -/
theorem law_run (hr0 : r.mode = LOOK ∧ r.t = 0#2 ∧ r.req = 0#1)
    (ha : ∀ n, (onPort M rdy q r0 r n).2.r.go (rdy n) → q n = a (onPort M rdy q r0 r n).2.log.length) :
    ∀ n, Law a (onPort M rdy q r0 r n).2 n (age (fun n => (onPort M rdy q r0 r n).2) n) (lost (fun n => (onPort M rdy q r0 r n).2) rdy n)
  | 0 => by
    have no : ¬ r.req = 1#1 := by rw [hr0.2.2]; decide
    show 0 + (core a ⟨r, []⟩).due r.mode = costs a 0 (Board.asked ⟨r, []⟩) + r.t.toNat + 4 + 8 * (0 + if r.req = 1#1 then _ else 0)
    rw [if_neg no, asked_idle (b := ⟨r, []⟩) no, hr0.1, hr0.2.1]; rfl
  | n + 1 => by
    have no : ¬ r.req = 1#1 := by rw [hr0.2.2]; decide
    have := law_step (ok_run no n) (phase_run no n) (law_run hr0 ha n) rdy (M.out (onPort M rdy q r0 r n).1 (onPort M rdy q r0 r n).2.r.ui)
    rw [← port_clock ha n] at this
    exact this

/-- ⭐ At the first clock of LOOK the clock's number is what the requests cost, and 8 for each loop lost. -/
theorem look_clocks (hr0 : r.mode = LOOK ∧ r.t = 0#2 ∧ r.req = 0#1)
    (ha : ∀ n, (onPort M rdy q r0 r n).2.r.go (rdy n) → q n = a (onPort M rdy q r0 r n).2.log.length) {n : Nat}
    (hm : (onPort M rdy q r0 r n).2.r.mode = LOOK) (ht : (onPort M rdy q r0 r n).2.r.t = 0#2) :
    n = costs a 0 (onPort M rdy q r0 r n).2.asked + 8 * lost (fun n => (onPort M rdy q r0 r n).2) rdy n := by
  have no : ¬ r.req = 1#1 := by rw [hr0.2.2]; decide
  have L := law_run hr0 ha n
  have z : (if (onPort M rdy q r0 r n).2.r.req = 1#1 then (onPort M rdy q r0 r n).2.r.asks.loops (age (fun n => (onPort M rdy q r0 r n).2) n) else 0) = 0 := by
    split
    · rename_i g
      have P := phase_run no n g
      have : age (fun n => (onPort M rdy q r0 r n).2) n = 0 := by
        rw [Regs.Phase, hm, ht] at P
        rcases P with ⟨-, k | k | k | k | k⟩ | ⟨-, -, k | k | k⟩ | ⟨-, k | k⟩
        rotate_left 5
        · exact k.2
        all_goals exact absurd k.1 (by decide)
      rw [this, loops_zero]
    · rfl
  unfold Law at L
  rw [z, hm, ht, show (core a (onPort M rdy q r0 r n).2).due LOOK = 4 from rfl, show (0#2 : BitVec 2).toNat = 0 from rfl] at L
  omega

/-- While a request stands and has the age `y`, the last `y` clocks brought no answer, and it stood in the first of them. -/
theorem no_answer (hr0 : ¬ r.req = 1#1) : ∀ n, (onPort M rdy q r0 r n).2.r.req = 1#1 →
    age (fun n => (onPort M rdy q r0 r n).2) n ≤ n ∧ (∀ j, j < age (fun n => (onPort M rdy q r0 r n).2) n → ¬ rdy (n - 1 - j) = 1#1)
      ∧ (onPort M rdy q r0 r (n - age (fun n => (onPort M rdy q r0 r n).2) n)).2.r.req = 1#1
  | 0 => fun g => absurd g hr0
  | n + 1 => fun g => by
    have E : age (fun n => (onPort M rdy q r0 r n).2) (n + 1)
      = if (onPort M rdy q r0 r n).2.r.req = 1#1 then age (fun n => (onPort M rdy q r0 r n).2) n + 1 else 0 := rfl
    rw [E]
    by_cases rq : (onPort M rdy q r0 r n).2.r.req = 1#1
    · rw [if_pos rq]
      obtain ⟨i1, i2, i3⟩ := no_answer hr0 n rq
      refine ⟨by omega, fun j hj => ?_, by rw [Nat.add_sub_add_right]; exact i3⟩
      cases j with
      | zero => exact fun z => ((ok_run hr0 n).fin _ _ _ _).2.2.1 rq z g
      | succ j => rw [show n + 1 - 1 - (j + 1) = n - 1 - j by omega]; exact i2 j (by omega)
    · rw [if_neg rq]; exact ⟨by omega, fun j hj => absurd hj (by omega), g⟩

/-- Where a request that stands has its answer within `w` clocks, none stands for more than `w`. -/
theorem age_lt (hr0 : ¬ r.req = 1#1) {w : Nat} (H : ∀ n, (onPort M rdy q r0 r n).2.r.req = 1#1 → ∃ i, i < w ∧ rdy (n + i) = 1#1)
    (n : Nat) (g : (onPort M rdy q r0 r n).2.r.req = 1#1) :
    age (fun n => (onPort M rdy q r0 r n).2) n < w := by
  obtain ⟨i1, i2, i3⟩ := no_answer hr0 n g
  refine Nat.lt_of_not_le fun le => ?_
  obtain ⟨i, h1, h2⟩ := H (n - age (fun n => (onPort M rdy q r0 r n).2) n) i3
  refine i2 (age (fun n => (onPort M rdy q r0 r n).2) n - 1 - i) (by omega) ?_
  rw [show n - 1 - (age (fun n => (onPort M rdy q r0 r n).2) n - 1 - i) = n - age (fun n => (onPort M rdy q r0 r n).2) n + i by omega]
  exact h2
end

/-- The clocks in which a request costs no loop. -/
def Req.first (r : Req) : Nat := if r.instr = false ∧ r.we = 0#4 then 10 else 3

theorem loops_first {r : Req} {y : Nat} (h : y ≤ r.first) : r.loops y = 0 := by
  unfold Req.first at h
  unfold Req.loops
  split
  · rw [if_pos (by assumption)] at h; omega
  · rw [if_neg (by assumption)] at h; split
    · rw [if_pos (by omega)]
    · omega

theorem loops_le (r : Req) {y m : Nat} (h : y < 8 * m) : r.loops y ≤ m := by
  unfold Req.loops; split
  · omega
  · split
    · split <;> omega
    · omega

theorem lost_none {b : Nat → Board} {rdy : Nat → BitVec 1} (h : ∀ n, (b n).r.go (rdy n) → age b n < (b n).r.asks.first) : ∀ n, lost b rdy n = 0
  | 0 => rfl
  | n + 1 => by
    show lost b rdy n + _ = 0
    rw [lost_none h n]
    split
    · rw [loops_first (h n (by assumption))]
    · rfl

/-- Where no request stands for `8 * m` clocks, each has cost at most `m` loops. -/
theorem lost_le {b : Nat → Board} {rdy : Nat → BitVec 1} {m : Nat} (h : ∀ n, (b n).r.go (rdy n) → age b n + 1 < 8 * m)
    (hl : ∀ n, (b (n + 1)).log = if (b n).r.go (rdy n) then (b n).log ++ [(b n).r.asks] else (b n).log) : ∀ n, lost b rdy n ≤ m * (b n).log.length
  | 0 => Nat.zero_le _
  | n + 1 => by
    have i := lost_le h hl n
    show lost b rdy n + _ ≤ _
    rw [hl]
    split
    · have := loops_le (b n).r.asks (h n (by assumption))
      rw [List.length_append, List.length_singleton, Nat.mul_add, Nat.mul_one]; omega
    · omega

/-! ## The program's clocks -/

/-- The clocks of `k` instructions of `runP` where no loop is lost. -/
def clocksP (a : Nat → W) (r0 : BitVec 5 → W) : Nat → Nat
  | 0 => 0
  | k + 1 => clocksP a r0 k + match runP a r0 k with | some (_, l) => price (a l.length) | none => 0

/-- ⭐ The clocks of `k` instructions of RV32I on this design with a memory that is quick enough: the sum of their prices. -/
def clocksB (m0 : Mem) (r0 : BitVec 5 → W) : Nat → Nat
  | 0 => 0
  | k + 1 => clocksB m0 r0 k + match runB m0 r0 k with | some (s, m) => price (m (ix s.arch.pc)) | none => 0

theorem price_le (i : W) : 12 ≤ price i ∧ price i ≤ 52 := by
  unfold price; split
  · split <;> omega
  · split <;> omega

/-- The opcode of `sw` is `sw`'s only. -/
theorem decode_store {i : W} {d : Dec} (h : decode i = some d) : i.extractLsb' 0 7 = 0x23#7 ↔ d.op = .sw := by
  unfold decode at h
  dsimp only at h
  simp only [Design.either, Option.some.injEq, reduceCtorEq, and_false, false_or, or_false, and_or_left] at h
  repeat' (obtain h | h := h)
  all_goals (repeat' (obtain ⟨_, h⟩ := h))
  all_goals simp_all

/-- What one instruction asks for costs its price. -/
theorem step_cost {s s' : EState} {i v : W} {o : Option Req} (h : stepP s i v = some (s', o)) (a : Nat → W) (j : Nat) (x : BitVec 30) :
    (⟨true, x, 0#4, 0#32⟩ : Req).cost i + costs a j o.toList = price i := by
  rw [cost_word rfl]
  unfold stepP at h
  cases hP : decodeP i with
  | some d =>
    rw [hP] at h
    obtain ⟨y, -, h⟩ := Option.map_eq_some_iff.mp h
    simp only [Prod.mk.injEq] at h
    obtain ⟨-, rfl⟩ := h
    have mi := mine_part hP
    unfold price
    rw [if_pos mi, if_pos mi]
    have z : costs a j (some (if d.op = .sb ∨ d.op = .sh then (⟨false, ix (s.arch.get d.rs1 + d.imm), bitsOf i (s.arch.get d.rs1 + d.imm),
        lanesOf i ((s.arch.get d.rs2).extractLsb' 8 8) ((s.arch.get d.rs2).extractLsb' 0 8)⟩ : Req)
        else ⟨false, ix (s.arch.get d.rs1 + d.imm), 0#4, 0#32⟩)).toList = 0 := by
      show Req.cost _ _ + 0 = 0
      split
      · exact (Nat.add_zero _).trans (cost_none (r := ⟨false, _, bitsOf i _, _⟩) rfl (bits_not_all _ _) _)
      · exact (Nat.add_zero _).trans (cost_none (r := ⟨false, _, 0#4, _⟩) rfl (show ¬ (0#4 : BitVec 4) = 15#4 by decide) _)
    rw [z, Nat.add_zero]
  | none =>
    rw [hP] at h
    dsimp only at h
    cases hd : decode i with
    | none => rw [hd] at h; exact absurd h (by simp)
    | some d =>
      rw [hd] at h
      obtain ⟨y, -, h⟩ := Option.map_eq_some_iff.mp h
      simp only [Prod.mk.injEq] at h
      obtain ⟨-, rfl⟩ := h
      have S := decode_store hd
      unfold price
      by_cases sw : d.op = .sw
      · have mi : ¬ Mine i := fun k => by
          rcases mine_only k with ⟨p, e⟩ | ⟨d', e, ow⟩
          · rw [hP] at e; exact absurd e (by simp)
          · obtain rfl := Option.some.inj (hd.symm.trans e)
            unfold own at ow; rw [sw] at ow; exact absurd ow (by decide)
        rw [if_neg mi, if_neg mi, if_pos (S.mpr sw), if_neg (by rw [sw]; decide), if_pos sw]
        show 12 + (Req.cost _ _ + 0) = 20
        rw [cost_store rfl rfl]
      · have z : costs a j (if d.op = .lw then some (⟨false, ix (s.arch.get d.rs1 + d.imm), 0#4, 0#32⟩ : Req)
            else if d.op = .sw then some ⟨false, ix (s.arch.get d.rs1 + d.imm), 15#4, s.arch.get d.rs2⟩ else none).toList = 0 := by
          rw [if_neg sw]
          split
          · show Req.cost _ _ + 0 = 0
            exact (Nat.add_zero _).trans (cost_none (r := ⟨false, _, 0#4, _⟩) rfl (show ¬ (0#4 : BitVec 4) = 15#4 by decide) _)
          · rfl
        rw [z, if_neg (fun k => sw (S.mp k)), Nat.add_zero]

theorem run_cost {a : Nat → W} {r0 : BitVec 5 → W} : ∀ {k : Nat} {s : EState} {l : List Req}, runP a r0 k = some (s, l) →
    costs a 0 l = clocksP a r0 k ∧ 12 * k ≤ clocksP a r0 k ∧ clocksP a r0 k ≤ 52 * k ∧ l.length ≤ 2 * k
  | 0, s, l, h => by
    simp only [runP, Option.some.injEq, Prod.mk.injEq] at h
    obtain ⟨-, rfl⟩ := h
    exact ⟨rfl, Nat.le_refl _, Nat.le_refl _, Nat.le_refl _⟩
  | k + 1, s, l, h => by
    obtain ⟨⟨s1, l1⟩, h1, h2⟩ := Option.bind_eq_some_iff.mp h
    obtain ⟨⟨s2, o⟩, h3, h4⟩ := Option.map_eq_some_iff.mp h2
    simp only [Prod.mk.injEq] at h4
    obtain ⟨rfl, rfl⟩ := h4
    obtain ⟨e, lo, hi, len⟩ := run_cost h1
    have E : clocksP a r0 (k + 1) = clocksP a r0 k + price (a l1.length) := by
      show clocksP a r0 k + _ = _; rw [h1]
    have P := price_le (a l1.length)
    have C := step_cost h3 a (l1.length + 1) (ix s1.arch.pc)
    have O : o.toList.length ≤ 1 := by cases o <;> simp
    refine ⟨?_, by omega, by omega, ?_⟩
    · rw [costs_append, Nat.zero_add, E, e, ← C]; rfl
    · simp only [List.length_append, List.length_cons]; omega

/-- `run_ram` with the clocks. -/
theorem run_ram_clocks (m0 : Mem) (r0 : BitVec 5 → W) : ∀ (k : Nat) (s : EState) (m : Mem), runB m0 r0 k = some (s, m) →
    ∃ l, ram m0 l = m ∧ ∀ a, Fits m0 a l → runP a r0 k = some (s, l) ∧ clocksP a r0 k = clocksB m0 r0 k
  | 0, s, m, h => by
    simp only [runB, Option.some.injEq, Prod.mk.injEq] at h
    obtain ⟨rfl, rfl⟩ := h
    exact ⟨[], rfl, fun _ _ => ⟨rfl, rfl⟩⟩
  | k + 1, s', m', h => by
    obtain ⟨⟨s, m⟩, h1, h2⟩ := Option.bind_eq_some_iff.mp h
    obtain ⟨l, e, R⟩ := run_ram_clocks m0 r0 k s m h1
    obtain ⟨o, S, e'⟩ := step_ram h2
    have f : ram m0 (l ++ [(⟨true, ix s.arch.pc, 0#4, 0#32⟩ : Req)]) = m := by rw [ram_append, e]; rfl
    refine ⟨l ++ ⟨true, ix s.arch.pc, 0#4, 0#32⟩ :: o.toList, ?_, fun a A => ?_⟩
    · rw [show l ++ (⟨true, ix s.arch.pc, 0#4, 0#32⟩ : Req) :: o.toList = (l ++ [⟨true, ix s.arch.pc, 0#4, 0#32⟩]) ++ o.toList by
        rw [List.append_assoc]; rfl, ram_append, f, e']
    · have a1 : a l.length = m (ix s.arch.pc) := by rw [A l _ o.toList rfl rfl, e]
      have a2 := S (a (l.length + 1)) (fun r hr we => by
        have := A (l ++ [⟨true, ix s.arch.pc, 0#4, 0#32⟩]) r [] (by rw [hr, List.append_assoc]; rfl) we
        rwa [f, List.length_append] at this)
      obtain ⟨R1, R2⟩ := R a A.front
      refine ⟨?_, ?_⟩
      · show (runP a r0 k).bind _ = _
        rw [R1]
        simp only [Option.bind_some, a1, a2, Option.map_some]
      · show clocksP a r0 k + _ = clocksB m0 r0 k + _
        rw [R1, R2, h1]
        dsimp only
        rw [a1]

theorem clocksB_bounds {m0 : Mem} {r0 : BitVec 5 → W} {k : Nat} {s : EState} {m : Mem} (h : runB m0 r0 k = some (s, m)) :
    12 * k ≤ clocksB m0 r0 k ∧ clocksB m0 r0 k ≤ 52 * k := by
  obtain ⟨l, -, R⟩ := run_ram_clocks m0 r0 k s m h
  obtain ⟨h1, h2⟩ := R _ (answers_fit m0 l)
  obtain ⟨-, lo, hi, -⟩ := run_cost h1
  rw [h2] at lo hi
  exact ⟨lo, hi⟩

/-! ## The statement -/

section
variable {M : PinMachine} {q : Nat → W} {r0 : BitVec 5 → W} {r : Regs}

/-- Two answer lines with one run answer in the same clocks. -/
theorem go_same {rdy rdy' : Nat → BitVec 1} (hr0 : ¬ r.req = 1#1) (same : ∀ n, onPort M rdy' q r0 r n = onPort M rdy q r0 r n) (n : Nat) :
    (onPort M rdy q r0 r n).2.r.go (rdy' n) ↔ (onPort M rdy q r0 r n).2.r.go (rdy n) := by
  have h := ok_run (M := M) (rdy := rdy) (q := q) (r0 := r0) hr0 n
  have S : (onPort M rdy' q r0 r (n + 1)).2.r = (onPort M rdy q r0 r (n + 1)).2.r := by rw [same]
  have S' : (onPort M rdy' q r0 r (n + 1)).2.r = (onPort M rdy q r0 r n).2.r.edge (M.out (onPort M rdy q r0 r n).1 (onPort M rdy q r0 r n).2.r.ui).1
      (M.out (onPort M rdy q r0 r n).1 (onPort M rdy q r0 r n).2.r.ui).2 (rdy' n) (q n) := by rw [← same n]; rfl
  have T : (onPort M rdy q r0 r n).2.r.edge (M.out (onPort M rdy q r0 r n).1 (onPort M rdy q r0 r n).2.r.ui).1
      (M.out (onPort M rdy q r0 r n).1 (onPort M rdy q r0 r n).2.r.ui).2 (rdy' n) (q n)
    = (onPort M rdy q r0 r n).2.r.edge (M.out (onPort M rdy q r0 r n).1 (onPort M rdy q r0 r n).2.r.ui).1
      (M.out (onPort M rdy q r0 r n).1 (onPort M rdy q r0 r n).2.r.ui).2 (rdy n) (q n) := S'.symm.trans S
  obtain ⟨-, -, f3, f4⟩ := h.fin (M.out (onPort M rdy q r0 r n).1 (onPort M rdy q r0 r n).2.r.ui).1
    (M.out (onPort M rdy q r0 r n).1 (onPort M rdy q r0 r n).2.r.ui).2 (rdy n) (q n)
  obtain ⟨-, -, g3, g4⟩ := h.fin (M.out (onPort M rdy q r0 r n).1 (onPort M rdy q r0 r n).2.r.ui).1
    (M.out (onPort M rdy q r0 r n).1 (onPort M rdy q r0 r n).2.r.ui).2 (rdy' n) (q n)
  constructor
  · rintro ⟨rq, z⟩
    exact ⟨rq, Classical.byContradiction fun n => g3 rq z (by rw [T]; exact (f4 rq n).1)⟩
  · rintro ⟨rq, z⟩
    exact ⟨rq, Classical.byContradiction fun n => f3 rq z (by rw [← T]; exact (g4 rq n).1)⟩

theorem age_congr {b b' : Nat → Board} {c : Nat} (h : ∀ n, n ≤ c → b n = b' n) : ∀ n, n ≤ c → age b n = age b' n
  | 0, _ => rfl
  | n + 1, le => by show (if _ then age b n + 1 else 0) = _; rw [age_congr h n (by omega), h n (by omega)]; rfl

theorem lost_congr {b b' : Nat → Board} {rdy rdy' : Nat → BitVec 1} {c : Nat} (h : ∀ n, n ≤ c → b n = b' n)
    (g : ∀ n, n < c → ((b' n).r.go (rdy n) ↔ (b' n).r.go (rdy' n))) : ∀ n, n ≤ c → lost b rdy n = lost b' rdy' n
  | 0, _ => rfl
  | n + 1, le => by
    show lost b rdy n + (if (b n).r.go (rdy n) then (b n).r.asks.loops (age b n + 1) else 0)
      = lost b' rdy' n + (if (b' n).r.go (rdy' n) then (b' n).r.asks.loops (age b' n + 1) else 0)
    rw [lost_congr h g n (by omega), h n (by omega), age_congr h n (by omega)]
    simp only [g n (by omega)]
end

/-- ⭐⭐ `ram_runs` with its clock. -/
theorem ram_clocks {M : PinMachine} (hM : RefinesE M) (rdy : Nat → BitVec 1) (q : Nat → W) (m0 : Mem) (r0 : BitVec 5 → W) (r : Regs)
    (hr0 : r.mode = LOOK ∧ r.t = 0#2 ∧ r.req = 0#1)
    (hq : ∀ n, (onPort M rdy q r0 r n).2.r.go (rdy n) → (onPort M rdy q r0 r n).2.r.asks.we = 0#4 →
      q n = ram m0 (onPort M rdy q r0 r n).2.log (onPort M rdy q r0 r n).2.r.asks.adr)
    (hr : ∀ n, (onPort M rdy q r0 r n).2.r.req = 1#1 → ∃ n', n ≤ n' ∧ rdy n' = 1#1)
    (k : Nat) (s : EState) (m : Mem) (h : runB m0 r0 k = some (s, m)) :
    ∃ c, c = clocksB m0 r0 k + 8 * lost (fun n => (onPort M rdy q r0 r n).2) rdy c
      ∧ Arch.Agree (M.arch (onPort M rdy q r0 r c).1) s.arch ∧ ram m0 (onPort M rdy q r0 r c).2.asked = m
      ∧ (onPort M rdy q r0 r c).2.r.mode = LOOK ∧ (onPort M rdy q r0 r c).2.r.t = 0#2 ∧ (onPort M rdy q r0 r c).2.asked.length ≤ 2 * k := by
  obtain ⟨l, e, R⟩ := run_ram_clocks m0 r0 k s m h
  have F := answers_fit m0 l
  have no : ¬ r.req = 1#1 := by rw [hr0.2.2]; decide
  obtain ⟨rdy', H, same, go⟩ := ready_again hr
  have hq1 : ∀ n, (onPort M rdy' q r0 r n).2.r.go (rdy' n) → (onPort M rdy' q r0 r n).2.r.asks.we = 0#4 →
      q n = ram m0 (onPort M rdy' q r0 r n).2.log (onPort M rdy' q r0 r n).2.r.asks.adr := fun n g w => by
    rw [same n] at g w ⊢; exact hq n (go n g) w
  have hq2 : ∀ n, (onPort M rdy' (fun n => answers m0 l (closed M rdy' (fun _ b => answers m0 l b.log.length) r0 r n).2.log.length) r0 r n).2.r.go (rdy' n) →
      answers m0 l (closed M rdy' (fun _ b => answers m0 l b.log.length) r0 r n).2.log.length
        = answers m0 l (onPort M rdy' (fun n => answers m0 l (closed M rdy' (fun _ b => answers m0 l b.log.length) r0 r n).2.log.length) r0 r n).2.log.length :=
    fun n _ => by rw [closed_is_port (fun _ b => answers m0 l b.log.length)]
  obtain ⟨c, A, L, a1, a2⟩ := port_runs hM rdy' _ (answers m0 l) r0 r hr0 hq2 (fun n _ => H n) k s l (R _ F).1
  have E := same_run no F hq1 hq2 L
  have T := look_clocks hr0 hq2 a1 a2
  rw [L, (run_cost (R _ F).1).1, (R _ F).2] at T
  rw [← lost_congr (b := fun n => (onPort M rdy q r0 r n).2) (rdy := rdy) (rdy' := rdy') (c := c) (fun n le => by rw [← same n, E n le])
    (fun n lt => by rw [← E n (by omega), same n]; exact (go_same no same n).symm) c (Nat.le_refl c)] at T
  refine ⟨c, T, ?_⟩
  rw [← same c, E c (Nat.le_refl c)]
  exact ⟨A, by rw [L, e], a1, a2, by rw [L]; exact (run_cost (R _ F).1).2.2.2⟩

/-- ⭐⭐ `memory_runs` with its clock. That is `clocksB` where each fetch and each store is answered in its first 3 clocks and each load in its first 10
(`Req.first`), and so where every request is answered in its first 3. Where every request is answered in its first `8 * j - 1` clocks, it costs at most
`j` loops, and `k` instructions have at most `2 * k` requests. -/
theorem memory_clocks {M : PinMachine} (hM : RefinesE M) (rdy : Nat → BitVec 1) (junk : Nat → W) (m0 : Mem) (r0 : BitVec 5 → W) (r : Regs)
    (hr0 : r.mode = LOOK ∧ r.t = 0#2 ∧ r.req = 0#1)
    (hr : ∀ n, (onRam M rdy junk m0 r0 r n).2.r.req = 1#1 → ∃ n', n ≤ n' ∧ rdy n' = 1#1)
    (k : Nat) (s : EState) (m : Mem) (h : runB m0 r0 k = some (s, m)) :
    ∃ c, c = clocksB m0 r0 k + 8 * lost (fun n => (onRam M rdy junk m0 r0 r n).2) rdy c
      ∧ Arch.Agree (M.arch (onRam M rdy junk m0 r0 r c).1) s.arch ∧ ram m0 (onRam M rdy junk m0 r0 r c).2.asked = m
      ∧ (onRam M rdy junk m0 r0 r c).2.r.mode = LOOK ∧ (onRam M rdy junk m0 r0 r c).2.r.t = 0#2
      ∧ ((∀ n, (onRam M rdy junk m0 r0 r n).2.r.go (rdy n) → age (fun n => (onRam M rdy junk m0 r0 r n).2) n < (onRam M rdy junk m0 r0 r n).2.r.asks.first) → c = clocksB m0 r0 k)
      ∧ ((∀ n, (onRam M rdy junk m0 r0 r n).2.r.req = 1#1 → ∃ i, i < 3 ∧ rdy (n + i) = 1#1) → c = clocksB m0 r0 k)
      ∧ ∀ j, (∀ n, (onRam M rdy junk m0 r0 r n).2.r.req = 1#1 → ∃ i, i < 8 * j - 1 ∧ rdy (n + i) = 1#1) → c ≤ clocksB m0 r0 k + 16 * (j * k) := by
  have no : ¬ r.req = 1#1 := by rw [hr0.2.2]; decide
  have E := closed_is_port (M := M) (rdy := rdy) (r0 := r0) (r := r)
    (fun n b => if b.r.go (rdy n) ∧ b.r.asks.we = 0#4 then ram m0 b.log b.r.asks.adr else junk n)
  obtain ⟨c, x⟩ := ram_clocks hM rdy _ m0 r0 r hr0 (fun n g w => by rw [E] at g w ⊢; exact if_pos ⟨g, w⟩) (fun n g => hr n (by rw [E] at g; exact g)) k s m h
  revert x
  generalize (fun n => (fun n b => if b.r.go (rdy n) ∧ b.r.asks.we = 0#4 then ram m0 b.log b.r.asks.adr else junk n) n
    (closed M rdy (fun n b => if b.r.go (rdy n) ∧ b.r.asks.we = 0#4 then ram m0 b.log b.r.asks.adr else junk n) r0 r n).2) = q at E ⊢
  intro x
  have F : (fun n => (onPort M rdy q r0 r n).2) = fun n => (onRam M rdy junk m0 r0 r n).2 := funext fun n => by rw [E]; rfl
  have P : ∀ w, (∀ n, (onRam M rdy junk m0 r0 r n).2.r.req = 1#1 → ∃ i, i < w ∧ rdy (n + i) = 1#1) →
      ∀ n, (onPort M rdy q r0 r n).2.r.req = 1#1 → ∃ i, i < w ∧ rdy (n + i) = 1#1 := fun w H n g => H n (by rw [E] at g; exact g)
  have Z : (∀ n, (onRam M rdy junk m0 r0 r n).2.r.req = 1#1 → ∃ i, i < 3 ∧ rdy (n + i) = 1#1) →
      lost (fun n => (onPort M rdy q r0 r n).2) rdy c = 0 := fun H => lost_none (fun n g => by
    have := age_lt no (P 3 H) n g.1
    unfold Req.first; split <;> omega) c
  have Y : ∀ j, (∀ n, (onRam M rdy junk m0 r0 r n).2.r.req = 1#1 → ∃ i, i < 8 * j - 1 ∧ rdy (n + i) = 1#1) →
      lost (fun n => (onPort M rdy q r0 r n).2) rdy c ≤ j * (onPort M rdy q r0 r c).2.log.length := fun j H =>
    lost_le (fun n g => by have := age_lt no (P _ H) n g.1; omega) (fun _ => rfl) c
  obtain ⟨x1, x2, x3, x4, x5, x6⟩ := x
  have G : (onPort M rdy q r0 r c).2.log.length ≤ 2 * k := by
    obtain ⟨l, e⟩ := log_asked (onPort M rdy q r0 r c).2
    rw [e, List.length_append] at x6; omega
  have X : ∀ j, (∀ n, (onRam M rdy junk m0 r0 r n).2.r.req = 1#1 → ∃ i, i < 8 * j - 1 ∧ rdy (n + i) = 1#1) → c ≤ clocksB m0 r0 k + 16 * (j * k) := fun j H => by
    have y := Nat.le_trans (Y j H) (Nat.mul_le_mul_left j G)
    rw [Nat.mul_left_comm] at y
    omega
  have X3 : (∀ n, (onRam M rdy junk m0 r0 r n).2.r.req = 1#1 → ∃ i, i < 3 ∧ rdy (n + i) = 1#1) → c = clocksB m0 r0 k := fun H => by rw [Z H] at x1; exact x1
  rw [E] at x2 x3 x4 x5
  rw [F] at x1
  exact ⟨c, x1, x2, x3, x4, x5, fun H => by rw [lost_none H c] at x1; exact x1, X3, X⟩

/-- A control, by evaluation: `eight`'s seven instructions have two `sb`, a `sh` or an `sw`, and loads; `eight_on_the_port` took 332 clocks. -/
theorem eight_clocks : clocksB eight x1x2 7 = 332 := by decide +kernel

-- [the chip: from here to the next mark, a trial without the chip's model leaves it out]
/-- ⭐⭐ **THE CLOCKS OF RV32I ON THE SUBMITTED CHIP**, with this design and a memory that answers a request in one of its first three clocks: `k`
instructions are done at the clock `clocksB`, 12 to 52 for each, but that a word's store, if it is the last, may still stand on the port (`asked`,
not `log`). -/
theorem chip_clocks (rdy : Nat → BitVec 1) (junk : Nat → W) (m0 : Mem) (r0 : BitVec 5 → W) (r : Regs) (hr0 : r.mode = LOOK ∧ r.t = 0#2 ∧ r.req = 0#1)
    (hr : ∀ n, (onRam Model.core32bus rdy junk m0 r0 r n).2.r.req = 1#1 → ∃ i, i < 3 ∧ rdy (n + i) = 1#1)
    (k : Nat) (s : EState) (m : Mem) (h : runB m0 r0 k = some (s, m)) :
    Arch.Agree (Model.core32bus.arch (onRam Model.core32bus rdy junk m0 r0 r (clocksB m0 r0 k)).1) s.arch
      ∧ ram m0 (onRam Model.core32bus rdy junk m0 r0 r (clocksB m0 r0 k)).2.asked = m
      ∧ 12 * k ≤ clocksB m0 r0 k ∧ clocksB m0 r0 k ≤ 52 * k := by
  obtain ⟨c, -, x2, x3, -, -, -, x6, -⟩ := memory_clocks core32bus_refinesE rdy junk m0 r0 r hr0
    (fun n g => by obtain ⟨i, -, z⟩ := hr n g; exact ⟨n + i, by omega, z⟩) k s m h
  rw [x6 hr] at x2 x3
  exact ⟨x2, x3, clocksB_bounds h⟩

#audit_axioms chip_clocks
-- the chip]

#audit_axioms price Req.cost costs Req.loops age lost balance law_step law_run look_clocks no_answer age_lt loops_first loops_le lost_none lost_le
#audit_axioms clocksP clocksB decode_store step_cost run_cost run_ram_clocks clocksB_bounds go_same lost_congr ram_clocks memory_clocks eight_clocks

end SaltWorks.Silicon.Refine.Low.Port
