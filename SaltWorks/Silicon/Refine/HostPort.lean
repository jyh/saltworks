/-
Copyright (c) 2026 Jason Hickey. All rights reserved.
Released under Apache 2.0 license as described in the file LICENSE.
Authors: Jason Hickey, Claude
-/
import SaltWorks.Silicon.Refine.HostDesign
import SaltWorks.Tactic.AuditAxioms

/-!
# A host in registers and wires, with one memory port, on which the submitted chip runs RV32I

This is `rv32i_port.v` as a design in Lean, by the names of the Verilog: eleven registers, their next values, the eight pins that it drives,
and a port with a request and an answer line. It never raises `sof`. It puts instructions of its own between the program's, and works out nine
of RV32I's instructions for the chip (`HostDesign.lean`).

**How.** A fetch is answered with `addi x0, x0, 0`, and the pins show the address meanwhile; `jal x0, -4` brings `pc` back, and then comes the
program's word. In the place of one of the nine the chip gets `sw` of `rs1` and of `rs2` to address 0, which show the design the two registers. It
works out the result, or stores on the port. A result goes back by two loads: `lw x0, 0(x0)` brings it into the chip's load register, and `lw rd, 0(x0)`
takes it from there, for a load of this chip gives the word of the load before it (erratum E). A last `jal` leaves `pc` at the next instruction.

⭐ `port_runs`: for ANY machine that refines RV32I with erratum E, any words on the port and any waits, as long as each request is answered in
the end: a run of `k` instructions of `runP`, which is RV32I on a list of answers, has a clock at which the machine has its `pc` and registers,
and the port has been asked for exactly its fetches, loads and stores, each once and in order. So a device that wants each read once can stand
on the port.
`HostPortRam.lean` puts a memory on it, and `HostPortClocks.lean` counts the clocks. Their last theorems speak of the submitted chip.

**What these three files do not say.**
* "The chip" is the model of `Model.lean`, and a clock is a clock of that model.
* That this text is the Verilog. `PortPrint.lean` prints these wires, and a SAT run compares the two (`Formal/host_link`).
* At the clock that the theorems name, a word's store may still stand on the port, if it is the last request: it is in `asked` and not in `log`. And
  they do not say that this clock is the first with that state.
* The pins are not those of the program alone. The host's own loads and stores are loops at address 0 there; none of them goes to the port,
  but another device on the chip's pins would see them.
* A run ends at the first instruction that is out of scope in `Statement.lean` or `BytesSpec.lean`. FENCE, ECALL and EBREAK are, and so is a word or
  a jump target at an address that is no multiple of 4, and a half-word at an odd one. **The host does not stop there:** for a word
  or a half-word at such an address it goes on with the low bits left out, which is neither the trap nor the answer that RV32I allows.
* `rst_n` is high from the first clock on. The design and the chip leave reset together.
* Nothing is said of the chip's neural half, which this model does not have, nor of a clock rate or of delays at the pads.
-/

namespace SaltWorks.Silicon.Refine.Low.Port
open SaltWorks.Silicon.Refine
open SaltWorks.Silicon.Refine.Sof (byteAt)
open SaltWorks.Silicon.Refine.Flat (Mem ix)
open SaltWorks.Silicon.Refine.Bytes
open SaltWorks.Silicon.Refine.Low.Design (LOOK AGAIN BACK GIVE DATA PUT PUTV POKE POKEV LAST PK1 PK1A PK1B PK2 PK2A PK2B WORD RESULT DONE
  Mine Shift Store loadOf sraOf immOf merge aim mine_only mine_part mine_own part_fields part_result own_fields own_result load_part imm_load of_load of_shift)

/-! ## The registers and the wires of `rv32i_port.v` -/

/-- The registers, by their names in the Verilog. -/
structure Regs where
  mode  : BitVec 4
  t     : BitVec 2
  job   : BitVec 2
  req   : BitVec 1
  we    : BitVec 4
  fetch : BitVec 1
  a0    : BitVec 8
  a1    : BitVec 8
  a2    : BitVec 8
  x     : W
  d     : W

/-- `word`: the instruction, or the word of a load, that it gives in this loop. -/
def Regs.word (r : Regs) : W :=
  if r.mode = BACK then back4
  else if r.mode = LAST then back12
  else if r.mode = GIVE then r.d
  else if r.mode = PUT then lwTo 0
  else if r.mode = PUTV then r.x
  else if r.mode = POKE then lwTo (r.d.extractLsb' 7 5)
  else if r.mode = PK1 then swOf (r.d.extractLsb' 15 5)
  else if r.mode = PK2 then swOf (r.d.extractLsb' 20 5)
  else nop

def Regs.ui (r : Regs) : BitVec 8 := byteAt r.word r.t

/-- What stands on the port while `mem_valid` is high. The word of a read says nothing. -/
structure Req where
  instr : Bool
  adr   : BitVec 30
  we    : BitVec 4
  wd    : W
  deriving DecidableEq, Repr

def Regs.asks (r : Regs) : Req := ⟨r.job = WORD, ix r.x, r.we, if r.we = 0#4 then 0#32 else r.d⟩

/-- `go`: the transfer. `rdy` is `mem_ready`. -/
abbrev Regs.go (r : Regs) (rdy : BitVec 1) : Prop := r.req = 1#1 ∧ rdy = 1#1

def Regs.nextMode (r : Regs) : BitVec 4 :=
  if r.mode = LOOK then (if r.req = 1#1 then BACK else if r.fetch = 1#1 then BACK else DATA)
  else if r.mode = AGAIN then BACK
  else if r.mode = BACK then
    if r.req = 1#1 then AGAIN
    else if r.job = WORD then (if Mine r.d then PK1 else GIVE) else if r.job = RESULT then PUT else LOOK
  else if r.mode = GIVE ∨ r.mode = LAST ∨ r.mode = DATA then LOOK
  else if r.mode = PK2B then (if Store r.d then BACK else if r.req = 1#1 then AGAIN else PUT)
  else r.mode + 1#4

/-- The bytes that a store of the six writes, and its write bits. -/
def lanesOf (d : W) (a1 a0 : BitVec 8) : W :=
  if d.extractLsb' 12 1 = 1#1 then a1 ++ a0 ++ a1 ++ a0 else a0 ++ a0 ++ a0 ++ a0
def bitsOf (d x : W) : BitVec 4 :=
  if d.extractLsb' 12 1 = 1#1 then (if x.extractLsb' 1 1 = 1#1 then 12#4 else 3#4) else 1#4 <<< (x.extractLsb' 0 2).toNat

/-- **The clock edge.** `uo` and `uio` are the chip's pins, `rdy` and `q` are `mem_ready` and `mem_rdata`. -/
def Regs.edge (r : Regs) (uo : BitVec 8) (uio : BitVec 2) (rdy : BitVec 1) (q : W) : Regs :=
  let loop : W := uo ++ r.a2 ++ r.a1 ++ r.a0
  let last := r.t = 3#2                                    -- `end_`
  let look := last ∧ r.mode = LOOK ∧ ¬ r.req = 1#1          -- an address comes
  let data := last ∧ r.mode = DATA                          -- a word's store
  let part := last ∧ r.mode = PK2B ∧ Store r.d              -- a store of the six
  let aim := r.t = 0#2 ∧ r.mode = PK2                       -- the address of a load or of a store of the six
  { mode  := if last then r.nextMode else r.mode
    t     := r.t + 1#2
    job   := if look then WORD else if data ∨ part then DONE else if aim then RESULT else r.job
    req   := if look then r.fetch else if data ∨ part ∨ (aim ∧ ¬ Shift r.d ∧ ¬ Store r.d) then 1#1 else if r.go rdy then 0#1 else r.req
    we    := if look ∨ aim then 0#4 else if data then 15#4 else if part then bitsOf r.d r.x else r.we
    fetch := if r.t = 0#2 then (if uio = 1#2 then 1#1 else 0#1) else r.fetch
    a0    := if r.t = 0#2 then uo else r.a0
    a1    := if r.t = 1#2 then uo else r.a1
    a2    := if r.t = 2#2 then uo else r.a2
    x     := if look ∨ (last ∧ r.mode = PK1B) then loop
             else if last ∧ r.mode = PK2B ∧ Shift r.d then sraOf r.d r.x r.a0
             else if aim ∧ ¬ Shift r.d then r.x + immOf r.d
             else if r.go rdy ∧ r.job = RESULT then loadOf r.d q r.x else r.x
    d     := if data then loop else if part then lanesOf r.d r.a1 r.a0
             else if r.go rdy ∧ r.job = WORD then q else r.d }

/-! ## On the port: anything that answers -/

/-- The design, and the requests that have been answered, in their order. The log is for the statement: the design does not see it. -/
structure Board where
  r   : Regs
  log : List Req

/-- The machine and the design. `rdy n` and `q n` are `mem_ready` and `mem_rdata` in the clock `n`: whatever stands on the port. -/
def onPort (M : PinMachine) (rdy : Nat → BitVec 1) (q : Nat → W) (r0 : BitVec 5 → W) (b0 : Regs) : Nat → M.St × Board
  | 0 => (M.reset r0, ⟨b0, []⟩)
  | n + 1 =>
    let (s, b) := onPort M rdy q r0 b0 n
    let p := M.out s b.r.ui
    (M.step s b.r.ui, ⟨b.r.edge p.1 p.2 (rdy n) (q n), if b.r.go (rdy n) then b.log ++ [b.r.asks] else b.log⟩)

/-- What the design has asked for: the answered, and the one that stands on the port. After a word's store the design goes on before the
answer, so this one may be a store. -/
def Board.asked (b : Board) : List Req := if b.r.req = 1#1 then b.log ++ [b.r.asks] else b.log

/-! ## RV32I on a port -/

/-- **One instruction of RV32I**, by the words that it reads: `i` is its own and `v` is the one at the address of its load. It gives the
state after it and its load or store, if it has one. `none` means out of scope. -/
def stepP (s : EState) (i v : W) : Option (EState × Option Req) :=
  match decodeP i with
  | some d =>
    let a := s.arch.get d.rs1 + d.imm
    (execP s (fun _ => v) d).map fun r => (r.1, some
      (if d.op = .sb ∨ d.op = .sh then ⟨false, ix a, bitsOf i a, lanesOf i ((s.arch.get d.rs2).extractLsb' 8 8) ((s.arch.get d.rs2).extractLsb' 0 8)⟩
       else ⟨false, ix a, 0#4, 0#32⟩))
  | none =>
    match decode i with
    | none => none
    | some d =>
      let a := s.arch.get d.rs1 + d.imm
      (exec false s d v).map fun r => (r.1, if d.op = .lw then some ⟨false, ix a, 0#4, 0#32⟩
        else if d.op = .sw then some ⟨false, ix a, 15#4, s.arch.get d.rs2⟩ else none)

/-- `k` instructions from reset, and all that they ask for: each fetch, load and store once, in the program's order. `a j` is the word that
comes with the `j`-th answer. -/
def runP (a : Nat → W) (r0 : BitVec 5 → W) : Nat → Option (EState × List Req)
  | 0 => some (EState.init r0, [])
  | k + 1 => (runP a r0 k).bind fun (s, l) =>
      (stepP s (a l.length) (a (l.length + 1))).map fun (s', o) => (s', l ++ ⟨true, ix s.arch.pc, 0#4, 0#32⟩ :: o.toList)

/-! ## The proof, part 1: the design as a `Server`

`LowHost.lean`'s `Goes` speaks of any host that gives a word for a loop. The design is one: its state between two loops is the board
and the clock's number. The word that the port gives is `a log.length` in every clock: where nothing is transferred, the design does
not look at it (`edge_blind`), and where something is, `ha` says so. -/

/-- One clock of the design on the port. `c.2` is the clock's number. -/
def clock (rdy : Nat → BitVec 1) (a : Nat → W) (c : Board × Nat) (p : BitVec 8 × BitVec 2) : Board × Nat :=
  (⟨c.1.r.edge p.1 p.2 (rdy c.2) (a c.1.log.length), if c.1.r.go (rdy c.2) then c.1.log ++ [c.1.r.asks] else c.1.log⟩, c.2 + 1)

/-- The design and the port, as a host that gives a word for a loop. -/
def G (rdy : Nat → BitVec 1) (a : Nat → W) : Server (Board × Nat) where
  word c := c.1.r.word
  next c l := clock rdy a (clock rdy a (clock rdy a (clock rdy a c (l.out.extractLsb' 0 8, l.kind.code)) (l.out.extractLsb' 8 8, 1))
    (l.out.extractLsb' 16 8, 2)) (l.out.extractLsb' 24 8, 3)

theorem edge_blind (r : Regs) (uo : BitVec 8) (uio : BitVec 2) (rdy : BitVec 1) (q q' : W) (h : ¬ r.go rdy) :
    r.edge uo uio rdy q = r.edge uo uio rdy q' := by
  unfold Regs.edge
  simp only [h, false_and, if_false]

/-- The type on the pins matters in the first clock of a loop only, and there only whether it is a fetch. -/
theorem clock_kind (rdy : Nat → BitVec 1) (a : Nat → W) (c : Board × Nat) (u : BitVec 8) (k k' : BitVec 2)
    (h : c.1.r.t = 0#2 → (k = 1#2 ↔ k' = 1#2)) : clock rdy a c (u, k) = clock rdy a c (u, k') := by
  unfold clock Regs.edge
  by_cases t : c.1.r.t = 0#2
  · simp only [t, if_true, h t]
  · simp only [t, if_false]

/-! ### A request stands in a few modes only -/

/-- The control of the clock edge, on what it looks at: the next mode, job and request. -/
def ctl (mode : BitVec 4) (t job : BitVec 2) (req fetch rdy : BitVec 1) (sh st mi : Bool) : BitVec 4 × BitVec 2 × BitVec 1 :=
  let look := t = 3#2 ∧ mode = LOOK ∧ ¬ req = 1#1
  let data := t = 3#2 ∧ mode = DATA
  let part := t = 3#2 ∧ mode = PK2B ∧ st = true
  let aim := t = 0#2 ∧ mode = PK2
  (if t = 3#2 then
      (if mode = LOOK then (if req = 1#1 then BACK else if fetch = 1#1 then BACK else DATA)
      else if mode = AGAIN then BACK
      else if mode = BACK then
        if req = 1#1 then AGAIN else if job = WORD then (if mi = true then PK1 else GIVE) else if job = RESULT then PUT else LOOK
      else if mode = GIVE ∨ mode = LAST ∨ mode = DATA then LOOK
      else if mode = PK2B then (if st = true then BACK else if req = 1#1 then AGAIN else PUT)
      else mode + 1#4) else mode,
    if look then WORD else if data ∨ part then DONE else if aim then RESULT else job,
    if look then fetch else if data ∨ part ∨ (aim ∧ ¬ sh = true ∧ ¬ st = true) then 1#1 else if req = 1#1 ∧ rdy = 1#1 then 0#1 else req)

theorem edge_ctl (r : Regs) (uo : BitVec 8) (uio : BitVec 2) (rdy : BitVec 1) (q : W) :
    ((r.edge uo uio rdy q).mode, (r.edge uo uio rdy q).job, (r.edge uo uio rdy q).req)
      = ctl r.mode r.t r.job r.req r.fetch rdy (decide (Shift r.d)) (decide (Store r.d)) (decide (Mine r.d)) := by
  unfold Regs.edge Regs.nextMode ctl
  simp only [decide_eq_true_eq]

/-- Where a request may stand. -/
abbrev Inv3 (mode : BitVec 4) (job : BitVec 2) (req : BitVec 1) : Prop :=
  req = 1#1 → (mode = LOOK ∧ job = DONE) ∨ mode = AGAIN ∨ mode = BACK ∨ ((mode = PK2 ∨ mode = PK2A ∨ mode = PK2B) ∧ job = RESULT)

def Regs.Inv (r : Regs) : Prop := Inv3 r.mode r.job r.req

theorem inv_ctl : ∀ (mode : BitVec 4) (t job : BitVec 2) (req fetch rdy : BitVec 1) (sh st mi : Bool), Inv3 mode job req →
    Inv3 (ctl mode t job req fetch rdy sh st mi).1 (ctl mode t job req fetch rdy sh st mi).2.1 (ctl mode t job req fetch rdy sh st mi).2.2 := by
  decide +kernel

theorem inv_edge {r : Regs} (h : r.Inv) (uo : BitVec 8) (uio : BitVec 2) (rdy : BitVec 1) (q : W) : (r.edge uo uio rdy q).Inv := by
  have e := edge_ctl r uo uio rdy q
  have i := inv_ctl _ r.t _ _ r.fetch rdy (decide (Shift r.d)) (decide (Store r.d)) (decide (Mine r.d)) h
  rw [← e] at i
  exact i

/-- Before a loop's last clock the word stands. -/
theorem word_stands {r : Regs} (I : r.Inv) (uo : BitVec 8) (uio : BitVec 2) (rdy : BitVec 1) (q : W) (h : ¬ r.t = 3#2) :
    (r.edge uo uio rdy q).word = r.word ∧ (r.edge uo uio rdy q).t = r.t + 1#2 := by
  refine ⟨?_, rfl⟩
  have m : (r.edge uo uio rdy q).mode = r.mode := if_neg h
  -- a word that comes changes `d` in LOOK, AGAIN and BACK only; `x` changes in the PK modes and there
  have d : r.mode = GIVE ∨ r.mode = POKE ∨ r.mode = PK1 ∨ r.mode = PK2 → (r.edge uo uio rdy q).d = r.d := by
    intro k
    have n : ¬ (r.go rdy ∧ r.job = WORD) := by
      rintro ⟨⟨g, -⟩, j⟩
      have := I g
      rcases k with k | k | k | k <;> rw [k, j] at this <;> revert this <;> decide
    unfold Regs.edge
    simp only [h, false_and, if_false, n]
  have x : r.mode = PUTV → (r.edge uo uio rdy q).x = r.x := by
    intro k
    have n : ¬ r.req = 1#1 := by
      intro g; have := I g; rw [k] at this; revert this; generalize r.job = j; revert j; decide
    have p : ¬ r.mode = PK2 := by rw [k]; decide
    unfold Regs.edge Regs.go
    simp only [h, false_and, and_false, if_false, n, p, or_false]
  unfold Regs.word
  rw [m]
  by_cases k1 : r.mode = GIVE
  · rw [d (.inl k1)]; simp only [k1]; rfl
  by_cases k2 : r.mode = PUTV
  · rw [x k2]; simp only [k2]; rfl
  by_cases k3 : r.mode = POKE
  · rw [d (.inr (.inl k3))]; simp only [k3]; rfl
  by_cases k4 : r.mode = PK1
  · rw [d (.inr (.inr (.inl k4)))]; simp only [k4]; rfl
  by_cases k5 : r.mode = PK2
  · rw [d (.inr (.inr (.inr k5)))]; simp only [k5]; rfl
  simp only [k1, k2, k3, k4, k5, if_false]

/-! ### On the port and in `wired` it is one run -/

section
variable {M : PinMachine} {rdy : Nat → BitVec 1} {q a : Nat → W} {r0 : BitVec 5 → W} {r : Regs}

local notation "𝔹" => onPort M rdy q r0 r
local notation "𝕃" => wired M (G rdy a) r0 (Prod.mk (Board.mk r List.nil) 0)

theorem port_clock (ha : ∀ n, (𝔹 n).2.r.go (rdy n) → q n = a (𝔹 n).2.log.length) (n : Nat) :
    ((𝔹 (n + 1)).2, n + 1) = clock rdy a ((𝔹 n).2, n) (M.out (𝔹 n).1 (𝔹 n).2.r.ui) := by
  have e : (𝔹 n).2.r.edge (M.out (𝔹 n).1 (𝔹 n).2.r.ui).1 (M.out (𝔹 n).1 (𝔹 n).2.r.ui).2 (rdy n) (q n)
      = (𝔹 n).2.r.edge (M.out (𝔹 n).1 (𝔹 n).2.r.ui).1 (M.out (𝔹 n).1 (𝔹 n).2.r.ui).2 (rdy n) (a (𝔹 n).2.log.length) := by
    by_cases g : (𝔹 n).2.r.go (rdy n)
    · rw [ha n g]
    · exact edge_blind _ _ _ _ _ _ g
  show ((⟨(𝔹 n).2.r.edge _ _ _ _, _⟩ : Board), n + 1) = _
  rw [e]; rfl

theorem kind_code (k : BitVec 2) : (kindOf k).code = 1#2 ↔ k = 1#2 := by revert k; decide

/-- At the first clock of each loop the two runs stand in one state. -/
theorem port_is_wired (ha : ∀ n, (𝔹 n).2.r.go (rdy n) → q n = a (𝔹 n).2.log.length) (ht : r.t = 0#2) (hi : r.Inv) : ∀ j : Nat,
    (𝔹 (4 * j)).1 = (𝕃 (4 * j)).1 ∧ (𝕃 (4 * j)).2.t = 0#2 ∧ (𝕃 (4 * j)).2.q = ((𝔹 (4 * j)).2, 4 * j)
      ∧ (𝔹 (4 * j)).2.r.t = 0#2 ∧ (𝔹 (4 * j)).2.r.Inv
  | 0 => ⟨rfl, rfl, rfl, ht, hi⟩
  | j + 1 => by
    obtain ⟨e0, t0, q0, s0, I0⟩ := port_is_wired ha ht hi j
    rw [show 4 * (j + 1) = 4 * j + 1 + 1 + 1 + 1 by omega]
    generalize 4 * j = c at *
    have B : ∀ n, (𝔹 (n + 1)).2.r = (𝔹 n).2.r.edge (M.out (𝔹 n).1 (𝔹 n).2.r.ui).1 (M.out (𝔹 n).1 (𝔹 n).2.r.ui).2 (rdy n) (q n) := fun _ => rfl
    have S : ∀ n, (𝔹 (n + 1)).1 = M.step (𝔹 n).1 (𝔹 n).2.r.ui := fun _ => rfl
    have S' : ∀ n, (𝕃 (n + 1)).1 = M.step (𝕃 n).1 (drive (G rdy a) (𝕃 n).2) := fun _ => rfl
    have E : ∀ n, (𝕃 (n + 1)).2 = edge (G rdy a) (𝕃 n).2 (M.out (𝕃 n).1 (drive (G rdy a) (𝕃 n).2)) := fun _ => rfl
    -- the design's word and phase
    obtain ⟨w1, s1⟩ := word_stands I0 (M.out (𝔹 c).1 (𝔹 c).2.r.ui).1 (M.out (𝔹 c).1 (𝔹 c).2.r.ui).2 (rdy c) (q c) (by rw [s0]; decide)
    have I1 := inv_edge I0 (M.out (𝔹 c).1 (𝔹 c).2.r.ui).1 (M.out (𝔹 c).1 (𝔹 c).2.r.ui).2 (rdy c) (q c)
    rw [← B c] at w1 s1 I1; rw [s0] at s1
    obtain ⟨w2, s2⟩ := word_stands I1 (M.out (𝔹 (c + 1)).1 (𝔹 (c + 1)).2.r.ui).1 (M.out (𝔹 (c + 1)).1 (𝔹 (c + 1)).2.r.ui).2 (rdy (c + 1)) (q (c + 1))
      (by rw [s1]; decide)
    have I2 := inv_edge I1 (M.out (𝔹 (c + 1)).1 (𝔹 (c + 1)).2.r.ui).1 (M.out (𝔹 (c + 1)).1 (𝔹 (c + 1)).2.r.ui).2 (rdy (c + 1)) (q (c + 1))
    rw [← B (c + 1)] at w2 s2 I2; rw [s1] at s2
    obtain ⟨w3, s3⟩ := word_stands I2 (M.out (𝔹 (c + 1 + 1)).1 (𝔹 (c + 1 + 1)).2.r.ui).1 (M.out (𝔹 (c + 1 + 1)).1 (𝔹 (c + 1 + 1)).2.r.ui).2 (rdy (c + 1 + 1)) (q (c + 1 + 1))
      (by rw [s2]; decide)
    have I3 := inv_edge I2 (M.out (𝔹 (c + 1 + 1)).1 (𝔹 (c + 1 + 1)).2.r.ui).1 (M.out (𝔹 (c + 1 + 1)).1 (𝔹 (c + 1 + 1)).2.r.ui).2 (rdy (c + 1 + 1)) (q (c + 1 + 1))
    rw [← B (c + 1 + 1)] at w3 s3 I3; rw [s2] at s3
    have s4 : (𝔹 (c + 1 + 1 + 1 + 1)).2.r.t = 0#2 := by
      show (𝔹 (c + 1 + 1 + 1)).2.r.t + 1#2 = 0#2; rw [s3]; decide
    have I4 := inv_edge I3 (M.out (𝔹 (c + 1 + 1 + 1)).1 (𝔹 (c + 1 + 1 + 1)).2.r.ui).1 (M.out (𝔹 (c + 1 + 1 + 1)).1 (𝔹 (c + 1 + 1 + 1)).2.r.ui).2 (rdy (c + 1 + 1 + 1)) (q (c + 1 + 1 + 1))
    rw [← B (c + 1 + 1 + 1)] at I4
    -- clock by clock: the same pins, the same chip
    have u0 : (𝔹 c).2.r.ui = drive (G rdy a) (𝕃 c).2 := by
      show byteAt _ _ = byteAt ((𝕃 c).2.q.1.r.word) _; rw [s0, t0, q0]
    have k0 := E c
    rw [← e0, ← u0] at k0
    have e1 : (𝔹 (c + 1)).1 = (𝕃 (c + 1)).1 := by rw [S, S', e0, u0]
    unfold edge at k0; rw [if_pos t0] at k0
    have u1 : (𝔹 (c + 1)).2.r.ui = drive (G rdy a) (𝕃 (c + 1)).2 := by
      show byteAt _ _ = byteAt ((𝕃 (c + 1)).2.q.1.r.word) _; rw [s1, k0, w1]; show _ = byteAt ((𝕃 c).2.q.1.r.word) _; rw [q0]; rfl
    have k1 := E (c + 1)
    rw [← e1, ← u1] at k1
    have e2 : (𝔹 (c + 1 + 1)).1 = (𝕃 (c + 1 + 1)).1 := by rw [S, S', e1, u1]
    unfold edge at k1; rw [k0] at k1; simp only [show ¬ (1#2 : BitVec 2) = 0#2 by decide, if_false, if_true] at k1
    have u2 : (𝔹 (c + 1 + 1)).2.r.ui = drive (G rdy a) (𝕃 (c + 1 + 1)).2 := by
      show byteAt _ _ = byteAt ((𝕃 (c + 1 + 1)).2.q.1.r.word) _; rw [s2, k1, w2, w1]; show _ = byteAt ((𝕃 c).2.q.1.r.word) _; rw [q0]; rfl
    have k2 := E (c + 1 + 1)
    rw [← e2, ← u2] at k2
    have e3 : (𝔹 (c + 1 + 1 + 1)).1 = (𝕃 (c + 1 + 1 + 1)).1 := by rw [S, S', e2, u2]
    unfold edge at k2; rw [k1] at k2
    simp only [show ¬ (2#2 : BitVec 2) = 0#2 by decide, show ¬ (2#2 : BitVec 2) = 1#2 by decide, if_false, if_true] at k2
    have u3 : (𝔹 (c + 1 + 1 + 1)).2.r.ui = drive (G rdy a) (𝕃 (c + 1 + 1 + 1)).2 := by
      show byteAt _ _ = byteAt ((𝕃 (c + 1 + 1 + 1)).2.q.1.r.word) _; rw [s3, k2, w3, w2, w1]; show _ = byteAt ((𝕃 c).2.q.1.r.word) _; rw [q0]; rfl
    have k3 := E (c + 1 + 1 + 1)
    rw [← e3, ← u3] at k3
    have e4 : (𝔹 (c + 1 + 1 + 1 + 1)).1 = (𝕃 (c + 1 + 1 + 1 + 1)).1 := by rw [S, S', e3, u3]
    unfold edge at k3; rw [k2] at k3
    simp only [show ¬ (3#2 : BitVec 2) = 0#2 by decide, show ¬ (3#2 : BitVec 2) = 1#2 by decide, show ¬ (3#2 : BitVec 2) = 2#2 by decide, if_false] at k3
    refine ⟨e4, by rw [k3], ?_, s4, I4⟩
    rw [k3]
    show (G rdy a).next (𝕃 c).2.q _ = _
    rw [q0]
    have L : ∀ x3 x2 x1 x0 : BitVec 8, (x3 ++ x2 ++ x1 ++ x0 : BitVec 32).extractLsb' 0 8 = x0 ∧ (x3 ++ x2 ++ x1 ++ x0 : BitVec 32).extractLsb' 8 8 = x1
      ∧ (x3 ++ x2 ++ x1 ++ x0 : BitVec 32).extractLsb' 16 8 = x2 ∧ (x3 ++ x2 ++ x1 ++ x0 : BitVec 32).extractLsb' 24 8 = x3 := lane_append
    unfold G
    dsimp only
    rw [(L _ _ _ _).1, (L _ _ _ _).2.1, (L _ _ _ _).2.2.1, (L _ _ _ _).2.2.2]
    have K0 := clock_kind rdy a ((𝔹 c).2, c) (M.out (𝔹 c).1 (𝔹 c).2.r.ui).1 (kindOf (M.out (𝔹 c).1 (𝔹 c).2.r.ui).2).code (M.out (𝔹 c).1 (𝔹 c).2.r.ui).2
      (fun _ => kind_code _)
    have K : ∀ n (k : BitVec 2), ¬ (𝔹 n).2.r.t = 0#2 →
        clock rdy a ((𝔹 n).2, n) ((M.out (𝔹 n).1 (𝔹 n).2.r.ui).1, k) = ((𝔹 (n + 1)).2, n + 1) := fun n k h =>
      (clock_kind rdy a ((𝔹 n).2, n) _ k (M.out (𝔹 n).1 (𝔹 n).2.r.ui).2 (fun t => absurd t h)).trans (port_clock ha n).symm
    rw [K0, ← port_clock ha c, K (c + 1) 1 (by rw [s1]; decide), K (c + 1 + 1) 2 (by rw [s2]; decide), K (c + 1 + 1 + 1) 3 (by rw [s3]; decide)]
end

/-! ## The proof, part 2: what the design holds once the request that stands is answered

A clock in which the mode does not touch the port keeps `core`, whether the answer comes in it or not. So the proof has no cases on
WHEN the answer comes. -/

/-- `job`, `x`, `d` and the log, as they are once the request that stands is answered. The log is `asked`. -/
structure Core where
  job : BitVec 2
  x   : W
  d   : W
  log : List Req

def core (a : Nat → W) (b : Board) : Core :=
  if b.r.req = 1#1 then ⟨b.r.job, if b.r.job = RESULT then loadOf b.r.d (a b.log.length) b.r.x else b.r.x,
    if b.r.job = WORD then a b.log.length else b.r.d, b.log ++ [b.r.asks]⟩
  else ⟨b.r.job, b.r.x, b.r.d, b.log⟩

theorem core_log (a : Nat → W) (b : Board) : (core a b).log = b.asked := by
  unfold core Board.asked; split <;> rfl

theorem core_idle {a : Nat → W} {b : Board} (h : ¬ b.r.req = 1#1) : core a b = ⟨b.r.job, b.r.x, b.r.d, b.log⟩ := if_neg h

/-- The mode does not touch the port, `x` or `d` in this clock. -/
def Regs.Quiet (r : Regs) : Prop :=
  ¬ (r.t = 3#2 ∧ ((r.mode = LOOK ∧ ¬ r.req = 1#1) ∨ r.mode = DATA ∨ r.mode = PK1B ∨ (r.mode = PK2B ∧ (Store r.d ∨ Shift r.d))))
  ∧ ¬ (r.t = 0#2 ∧ r.mode = PK2)

variable {rdy : Nat → BitVec 1} {a : Nat → W}

/-- ⭐ A quiet clock keeps `core`; a request that stands after it stood before it, and no answer came. -/
theorem quiet_clock {c : Board × Nat} (h : c.1.r.Quiet) (p : BitVec 8 × BitVec 2) :
    core a (clock rdy a c p).1 = core a c.1
  ∧ ((clock rdy a c p).1.r.req = 1#1 → c.1.r.req = 1#1 ∧ ¬ rdy c.2 = 1#1) := by
  obtain ⟨⟨r, log⟩, n⟩ := c
  obtain ⟨h1, h2⟩ := h
  dsimp only at h1 h2
  have c1 : ¬ (r.t = 3#2 ∧ r.mode = LOOK ∧ ¬ r.req = 1#1) := fun k => h1 ⟨k.1, .inl k.2⟩
  have c2 : ¬ (r.t = 3#2 ∧ r.mode = DATA) := fun k => h1 ⟨k.1, .inr (.inl k.2)⟩
  have c3 : ¬ (r.t = 3#2 ∧ r.mode = PK1B) := fun k => h1 ⟨k.1, .inr (.inr (.inl k.2))⟩
  have c4 : ¬ (r.t = 3#2 ∧ r.mode = PK2B ∧ Store r.d) := fun k => h1 ⟨k.1, .inr (.inr (.inr ⟨k.2.1, .inl k.2.2⟩))⟩
  have c5 : ¬ (r.t = 3#2 ∧ r.mode = PK2B ∧ Shift r.d) := fun k => h1 ⟨k.1, .inr (.inr (.inr ⟨k.2.1, .inr k.2.2⟩))⟩
  have J : (r.edge p.1 p.2 (rdy n) (a log.length)).job = r.job := by
    unfold Regs.edge; simp only [c1, c2, c4, h2, or_false, if_false]
  have R : (r.edge p.1 p.2 (rdy n) (a log.length)).req = if r.go (rdy n) then 0#1 else r.req := by
    unfold Regs.edge; simp only [c1, c2, c4, h2, false_and, or_false, if_false]
  have E : (r.edge p.1 p.2 (rdy n) (a log.length)).we = r.we := by
    unfold Regs.edge; simp only [c1, c2, c4, h2, or_false, if_false]
  have X : (r.edge p.1 p.2 (rdy n) (a log.length)).x = if r.go (rdy n) ∧ r.job = RESULT then loadOf r.d (a log.length) r.x else r.x := by
    unfold Regs.edge; simp only [c1, c3, c5, h2, false_and, or_false, if_false]
  have D : (r.edge p.1 p.2 (rdy n) (a log.length)).d = if r.go (rdy n) ∧ r.job = WORD then a log.length else r.d := by
    unfold Regs.edge; simp only [c2, c4, if_false]
  unfold clock core Regs.asks
  dsimp only
  rw [J, R, E, X, D]
  by_cases g : r.go (rdy n)
  · refine ⟨?_, fun k => ?_⟩
    · obtain ⟨g1, g2⟩ := g
      simp only [Regs.go, g1, g2, and_self, true_and, if_true, show ¬ (0#1 : BitVec 1) = 1#1 by decide, if_false]
    · rw [if_pos g] at k; exact absurd k (by decide)
  · refine ⟨?_, fun k => ?_⟩
    · simp only [g, false_and, if_false]
    · rw [if_neg g] at k; exact ⟨k, fun y => g ⟨k, y⟩⟩

/-- What the first three clocks of a loop leave, in every mode but PK2. -/
theorem three {c : Board × Nat} (ht : c.1.r.t = 0#2) (hm : ¬ c.1.r.mode = PK2) (l : Loop) :
    ∃ e : Board × Nat, (G rdy a).next c l = clock rdy a e (l.out.extractLsb' 24 8, 3) ∧ e.2 = c.2 + 3
      ∧ e.1.r.t = 3#2 ∧ e.1.r.mode = c.1.r.mode ∧ core a e.1 = core a c.1
      ∧ (e.1.r.fetch = 1#1 ↔ l.kind = .fetch)
      ∧ e.1.r.a0 = l.out.extractLsb' 0 8 ∧ e.1.r.a1 = l.out.extractLsb' 8 8 ∧ e.1.r.a2 = l.out.extractLsb' 16 8
      ∧ (e.1.r.req = 1#1 → c.1.r.req = 1#1 ∧ ∀ i, i < 3 → ¬ rdy (c.2 + i) = 1#1) := by
  have k1 : ∀ (y : Board × Nat) p, ¬ y.1.r.t = 3#2 → (clock rdy a y p).1.r.mode = y.1.r.mode := fun y p h => if_neg h
  have k2 : ∀ (y : Board × Nat) p, (clock rdy a y p).1.r.t = y.1.r.t + 1#2 := fun _ _ => rfl
  let c1 := clock rdy a c (l.out.extractLsb' 0 8, l.kind.code)
  let c2 := clock rdy a c1 (l.out.extractLsb' 8 8, 1)
  let c3 := clock rdy a c2 (l.out.extractLsb' 16 8, 2)
  have t1 : c1.1.r.t = 1#2 := by show c.1.r.t + 1#2 = _; rw [ht]; decide
  have t2 : c2.1.r.t = 2#2 := by show c1.1.r.t + 1#2 = _; rw [t1]; decide
  have t3 : c3.1.r.t = 3#2 := by show c2.1.r.t + 1#2 = _; rw [t2]; decide
  have m1 : c1.1.r.mode = c.1.r.mode := k1 _ _ (by rw [ht]; decide)
  have m2 : c2.1.r.mode = c.1.r.mode := (k1 _ _ (by rw [t1]; decide)).trans m1
  have m3 : c3.1.r.mode = c.1.r.mode := (k1 _ _ (by rw [t2]; decide)).trans m2
  obtain ⟨a1, b1⟩ := quiet_clock (rdy := rdy) (a := a) (c := c) ⟨by rw [ht]; exact fun k => absurd k.1 (by decide), fun k => hm k.2⟩
    (l.out.extractLsb' 0 8, l.kind.code)
  obtain ⟨a2, b2⟩ := quiet_clock (rdy := rdy) (a := a) (c := c1) ⟨by rw [t1]; exact fun k => absurd k.1 (by decide), fun k => hm (m1.symm.trans k.2)⟩
    (l.out.extractLsb' 8 8, 1)
  obtain ⟨a3, b3⟩ := quiet_clock (rdy := rdy) (a := a) (c := c2) ⟨by rw [t2]; exact fun k => absurd k.1 (by decide), fun k => hm (m2.symm.trans k.2)⟩
    (l.out.extractLsb' 16 8, 2)
  refine ⟨c3, rfl, rfl, t3, m3, a3.trans (a2.trans a1), ?_, ?_, ?_, ?_, ?_⟩
  · have f3 : c3.1.r.fetch = c2.1.r.fetch := if_neg (by rw [t2]; decide)
    have f2 : c2.1.r.fetch = c1.1.r.fetch := if_neg (by rw [t1]; decide)
    have f1 : c1.1.r.fetch = if l.kind.code = 1#2 then 1#1 else 0#1 := if_pos ht
    rw [f3, f2, f1]; cases l.kind <;> decide
  · have f3 : c3.1.r.a0 = c2.1.r.a0 := if_neg (by rw [t2]; decide)
    have f2 : c2.1.r.a0 = c1.1.r.a0 := if_neg (by rw [t1]; decide)
    rw [f3, f2]; exact if_pos ht
  · have f3 : c3.1.r.a1 = c2.1.r.a1 := if_neg (by rw [t2]; decide)
    rw [f3]; exact if_pos t1
  · exact if_pos t2
  · intro k
    obtain ⟨r2, n2⟩ := b3 k
    obtain ⟨r1, n1⟩ := b2 r2
    obtain ⟨r0, n0⟩ := b1 r1
    refine ⟨r0, fun i hi => ?_⟩
    rcases (by omega : i = 0 ∨ i = 1 ∨ i = 2) with rfl | rfl | rfl
    · exact n0
    · exact n1
    · exact n2

/-! ### What is left, stated -/

/-- From one state of the machine and the design to another, in any number of loops. -/
def Reach (rdy : Nat → BitVec 1) (a : Nat → W) (s : EState) (c : Board × Nat) (s' : EState) (c' : Board × Nat) : Prop :=
  ∃ n, Takes (G rdy a) n s c s' c'

theorem Reach.then {s s1 s2 : EState} {c c1 c2 : Board × Nat} (h : Reach rdy a s c s1 c1) (h' : Reach rdy a s1 c1 s2 c2) :
    Reach rdy a s c s2 c2 := by
  obtain ⟨n, h⟩ := h; obtain ⟨k, h'⟩ := h'
  exact ⟨n + k, h.then h' rfl⟩

/-- At the first clock of a loop, in the mode `m`, with nothing on the port. -/
def Free (a : Nat → W) (c : Board × Nat) (m : BitVec 4) (k : Core) : Prop :=
  c.1.r.t = 0#2 ∧ c.1.r.mode = m ∧ ¬ c.1.r.req = 1#1 ∧ core a c.1 = k

/-- Where BACK goes when nothing is on the port. -/
def afterBack (k : Core) : BitVec 4 :=
  if k.job = WORD then (if Mine k.d then PK1 else GIVE) else if k.job = RESULT then PUT else LOOK

/-! ### Loops that leave the port alone -/

/-- The last clock of a loop, where it does not touch the port. -/
theorem last_quiet {e : Board × Nat} (t3 : e.1.r.t = 3#2) (h : e.1.r.Quiet) (u : BitVec 8) :
    (clock rdy a e (u, 3)).1.r.t = 0#2 ∧ (clock rdy a e (u, 3)).1.r.mode = e.1.r.nextMode ∧ (clock rdy a e (u, 3)).2 = e.2 + 1
      ∧ core a (clock rdy a e (u, 3)).1 = core a e.1
      ∧ ((clock rdy a e (u, 3)).1.r.req = 1#1 → e.1.r.req = 1#1 ∧ ¬ rdy e.2 = 1#1) := by
  obtain ⟨b, n⟩ := quiet_clock (rdy := rdy) (a := a) h (u, 3)
  exact ⟨by show e.1.r.t + 1#2 = _; rw [t3]; decide, if_pos t3, rfl, b, n⟩

/-- The modes that touch neither the port nor `x` nor `d`. -/
abbrev Calm (m : BitVec 4) : Prop := ¬ m = LOOK ∧ ¬ m = DATA ∧ ¬ m = PK1B ∧ ¬ m = PK2 ∧ ¬ m = PK2B

/-- A whole loop in such a mode. `r` is the design in the loop's last clock. -/
theorem calm {c : Board × Nat} (ht : c.1.r.t = 0#2) (hm : Calm c.1.r.mode) (l : Loop) :
    ∃ r : Regs, ((G rdy a).next c l).1.r.t = 0#2 ∧ ((G rdy a).next c l).2 = c.2 + 4 ∧ core a ((G rdy a).next c l).1 = core a c.1
      ∧ (((G rdy a).next c l).1.r.req = 1#1 → r.req = 1#1 ∧ c.1.r.req = 1#1 ∧ ∀ i, i < 4 → ¬ rdy (c.2 + i) = 1#1)
      ∧ ((G rdy a).next c l).1.r.mode = r.nextMode ∧ r.mode = c.1.r.mode ∧ (r.req = 1#1 → c.1.r.req = 1#1)
      ∧ (¬ r.req = 1#1 → r.job = (core a c.1).job ∧ r.d = (core a c.1).d) := by
  obtain ⟨m1, m2, m3, m4, m5⟩ := hm
  obtain ⟨e, h1, h2, h3, h4, h5, -, -, -, -, h6⟩ := three (rdy := rdy) (a := a) ht m4 l
  have Q : e.1.r.Quiet := by
    refine ⟨?_, fun k => m4 (h4.symm.trans k.2)⟩
    rintro ⟨-, k | k | k | k⟩
    · exact m1 (h4.symm.trans k.1)
    · exact m2 (h4.symm.trans k)
    · exact m3 (h4.symm.trans k)
    · exact m5 (h4.symm.trans k.1)
  obtain ⟨g1, g2, g3, g4, g5⟩ := last_quiet (rdy := rdy) (a := a) h3 Q (l.out.extractLsb' 24 8)
  rw [h1]
  refine ⟨e.1.r, g1, by rw [g3, h2], g4.trans h5, fun k => ?_, g2, h4, fun k => (h6 k).1, fun k => ?_⟩
  · obtain ⟨k1, k2⟩ := g5 k
    obtain ⟨k3, k4⟩ := h6 k1
    refine ⟨k1, k3, fun i hi => ?_⟩
    by_cases i3 : i = 3
    · rw [i3, ← h2]; exact k2
    · exact k4 i (by omega)
  · rw [← h5, core_idle k]; exact ⟨rfl, rfl⟩

/-- Where such a mode goes when nothing is on the port. -/
def after (m : BitVec 4) (k : Core) : BitVec 4 :=
  if m = AGAIN then BACK else if m = BACK then afterBack k else if m = GIVE ∨ m = LAST then LOOK else m + 1#4

theorem free_next {c : Board × Nat} {k : Core} {m : BitVec 4} (f : Free a c m k) (hm : Calm m) (l : Loop) :
    Free a ((G rdy a).next c l) (after m k) k := by
  obtain ⟨ht, rfl, rq, rfl⟩ := f
  obtain ⟨r, h1, -, h3, h4, h5, h6, h7, h8⟩ := calm (rdy := rdy) (a := a) ht hm l
  have n : ¬ r.req = 1#1 := fun k => rq (h7 k)
  obtain ⟨j, d⟩ := h8 n
  refine ⟨h1, ?_, fun k => rq (h4 k).2.1, h3⟩
  obtain ⟨m1, m2, m3, m4, m5⟩ := hm
  rw [h5]
  unfold Regs.nextMode after afterBack
  rw [h6, j, d]
  simp only [m1, m2, m5, n, if_false, or_false]

theorem free_regs {c : Board × Nat} {k : Core} {m : BitVec 4} (f : Free a c m k) :
    c.1.r.job = k.job ∧ c.1.r.x = k.x ∧ c.1.r.d = k.d ∧ c.1.log = k.log := by
  obtain ⟨-, -, rq, rfl⟩ := f; rw [core_idle rq]; exact ⟨rfl, rfl, rfl, rfl⟩

theorem word_back {c : Board × Nat} (hm : c.1.r.mode = BACK) : (G rdy a).word c = back4 := by
  show c.1.r.word = _; unfold Regs.word; rw [hm]; rfl
theorem word_nop {c : Board × Nat} (hm : c.1.r.mode = LOOK ∨ c.1.r.mode = AGAIN ∨ c.1.r.mode = DATA) : (G rdy a).word c = nop := by
  show c.1.r.word = _; unfold Regs.word; rcases hm with hm | hm | hm <;> rw [hm] <;> rfl

/-- What the design holds from the first clock of PK2 on, once a load is answered. -/
def aimed (a : Nat → W) (k : Core) : Core :=
  if Shift k.d then ⟨RESULT, k.x, k.d, k.log⟩
  else if Store k.d then ⟨RESULT, k.x + immOf k.d, k.d, k.log⟩
  else ⟨RESULT, loadOf k.d (a k.log.length) (k.x + immOf k.d), k.d, k.log ++ [⟨false, ix (k.x + immOf k.d), 0#4, 0#32⟩]⟩

/-- PK1B: the register comes. -/
theorem free_pk1b {c : Board × Nat} {k : Core} (f : Free a c PK1B k) (u : W) :
    Free a ((G rdy a).next c ⟨.store, u⟩) PK2 { k with x := u } := by
  obtain ⟨ht, hm, rq, rfl⟩ := f
  obtain ⟨e, h1, -, t3, h4, h5, -, h7, h8, h9, h10⟩ := three (rdy := rdy) (a := a) ht (by rw [hm]; decide) ⟨.store, u⟩
  rw [hm] at h4
  have eq : ¬ e.1.r.req = 1#1 := fun k => rq (h10 k).1
  have n : ∀ m, ¬ PK1B = m → ¬ e.1.r.mode = m := fun m h k => h (h4.symm.trans k)
  have n1 := n LOOK (by decide); have n2 := n DATA (by decide); have n3 := n PK2 (by decide); have n4 := n PK2B (by decide)
  have g : ¬ e.1.r.go (rdy e.2) := fun k => eq k.1
  rw [h1]
  have R : (clock rdy a e (u.extractLsb' 24 8, 3)).1.r.req = e.1.r.req := by
    unfold clock Regs.edge; simp only [n1, n2, n3, n4, g, false_and, and_false, or_false, if_false]
  refine ⟨by show e.1.r.t + 1#2 = _; rw [t3]; decide, ?_, by rw [R]; exact eq, ?_⟩
  · refine (if_pos t3).trans ?_
    unfold Regs.nextMode; rw [h4]; rfl
  · rw [core_idle (by rw [R]; exact eq), ← h5, core_idle eq]
    have X : (clock rdy a e (u.extractLsb' 24 8, 3)).1.r.x = u := by
      refine (if_pos (.inr ⟨t3, h4⟩)).trans ?_
      show u.extractLsb' 24 8 ++ e.1.r.a2 ++ e.1.r.a1 ++ e.1.r.a0 = u
      rw [h7, h8, h9]; exact Host.bytes_word u
    have D : (clock rdy a e (u.extractLsb' 24 8, 3)).1.r.d = e.1.r.d := by
      unfold clock Regs.edge; simp only [n2, n4, g, false_and, and_false, if_false]
    have J : (clock rdy a e (u.extractLsb' 24 8, 3)).1.r.job = e.1.r.job := by
      unfold clock Regs.edge; simp only [n1, n2, n3, n4, false_and, and_false, or_false, if_false]
    rw [X, D, J, show (clock rdy a e (u.extractLsb' 24 8, 3)).1.log = e.1.log from if_neg g]

/-- PK2: in its first clock the address is worked out and a load is asked for; the other three are quiet. -/
theorem pk2_loop {c : Board × Nat} {k : Core} (f : Free a c PK2 k) (l : Loop) :
    ((G rdy a).next c l).1.r.t = 0#2 ∧ ((G rdy a).next c l).1.r.mode = PK2A ∧ core a ((G rdy a).next c l).1 = aimed a k
      ∧ (((G rdy a).next c l).1.r.req = 1#1 → ¬ Shift k.d ∧ ¬ Store k.d) := by
  obtain ⟨ht, hm, rq, rfl⟩ := f
  rw [core_idle rq]
  let c1 := clock rdy a c (l.out.extractLsb' 0 8, l.kind.code)
  let c2 := clock rdy a c1 (l.out.extractLsb' 8 8, 1)
  let c3 := clock rdy a c2 (l.out.extractLsb' 16 8, 2)
  have aim : c.1.r.t = 0#2 ∧ c.1.r.mode = PK2 := ⟨ht, hm⟩
  have z : ¬ c.1.r.t = 3#2 := by rw [ht]; decide
  have g : ¬ c.1.r.go (rdy c.2) := fun k => rq k.1
  have t1 : c1.1.r.t = 1#2 := by show c.1.r.t + 1#2 = _; rw [ht]; decide
  have t2 : c2.1.r.t = 2#2 := by show c1.1.r.t + 1#2 = _; rw [t1]; decide
  have t3 : c3.1.r.t = 3#2 := by show c2.1.r.t + 1#2 = _; rw [t2]; decide
  have m1 : c1.1.r.mode = PK2 := (if_neg z).trans hm
  have m2 : c2.1.r.mode = PK2 := (if_neg (by rw [t1]; decide)).trans m1
  have m3 : c3.1.r.mode = PK2 := (if_neg (by rw [t2]; decide)).trans m2
  have J : c1.1.r.job = RESULT := by
    show Regs.job (Regs.edge _ _ _ _ _) = _
    unfold Regs.edge; simp only [eq_false z, eq_true ht, eq_true hm, false_and, or_false, and_self, if_false, if_true]
  have E : c1.1.r.we = 0#4 := if_pos (.inr aim)
  have R : c1.1.r.req = if ¬ Shift c.1.r.d ∧ ¬ Store c.1.r.d then 1#1 else c.1.r.req := by
    show Regs.req (Regs.edge _ _ _ _ _) = _
    unfold Regs.edge; simp only [eq_false z, eq_true ht, eq_true hm, eq_false g, false_and, false_or, true_and, and_self, if_false]
  have X : c1.1.r.x = if ¬ Shift c.1.r.d then c.1.r.x + immOf c.1.r.d else c.1.r.x := by
    show Regs.x (Regs.edge _ _ _ _ _) = _
    unfold Regs.edge; simp only [eq_false z, eq_true ht, eq_true hm, eq_false g, false_and, or_false, true_and, and_self, if_false]
  have D : c1.1.r.d = c.1.r.d := by
    show Regs.d (Regs.edge _ _ _ _ _) = _
    unfold Regs.edge; simp only [z, g, false_and, if_false]
  have L : c1.1.log = c.1.log := if_neg g
  have C : core a c1.1 = aimed a ⟨c.1.r.job, c.1.r.x, c.1.r.d, c.1.log⟩ := by
    unfold aimed core Regs.asks
    rw [J, E, R, X, D, L]
    by_cases s : Shift c.1.r.d
    · simp only [eq_true s, not_true, false_and, if_false, if_true, eq_false rq]
    · by_cases st : Store c.1.r.d
      · simp only [eq_false s, eq_true st, not_true, not_false_eq_true, and_false, if_false, if_true, eq_false rq]
      · simp only [eq_false s, eq_false st, not_false_eq_true, and_self, if_false, if_true]; rfl
  have q : ∀ y : Board × Nat, y.1.r.mode = PK2 → ¬ y.1.r.t = 0#2 → y.1.r.Quiet := by
    intro y hy h0
    refine ⟨?_, fun k => h0 k.1⟩
    rw [hy]
    rintro ⟨-, k | k | k | k⟩
    · exact absurd k.1 (by decide)
    · exact absurd k (by decide)
    · exact absurd k (by decide)
    · exact absurd k.1 (by decide)
  obtain ⟨a2, b2⟩ := quiet_clock (rdy := rdy) (a := a) (c := c1) (q _ m1 (by rw [t1]; decide)) (l.out.extractLsb' 8 8, 1)
  obtain ⟨a3, b3⟩ := quiet_clock (rdy := rdy) (a := a) (c := c2) (q _ m2 (by rw [t2]; decide)) (l.out.extractLsb' 16 8, 2)
  obtain ⟨g1, g2, -, g4, g5⟩ := last_quiet (rdy := rdy) (a := a) (e := c3) t3 (q _ m3 (by rw [t3]; decide)) (l.out.extractLsb' 24 8)
  refine ⟨g1, g2.trans (by unfold Regs.nextMode; rw [m3]; rfl), g4.trans (a3.trans (a2.trans C)), fun k => ?_⟩
  have r1 := (b2 (b3 (g5 k).1).1).1
  rw [R] at r1
  refine Classical.byContradiction fun n => ?_
  rw [if_neg n] at r1
  exact rq r1

/-- (6b) The two `sw`, to the last clock of the second. `e` is the design in it. -/
theorem peek_all {c : Board × Nat} {k : Core} (f : Free a c PK1 k) (p : W) (x : BitVec 5 → W) (v : W) :
    ∃ e : Board × Nat, Reach rdy a ⟨⟨p, x⟩, v⟩ c ⟨⟨p + 4 + 4, x⟩, v⟩
        (clock rdy a e (((⟨p, x⟩ : Arch).get (k.d.extractLsb' 20 5)).extractLsb' 24 8, 3))
      ∧ e.1.r.t = 3#2 ∧ e.1.r.mode = PK2B ∧ core a e.1 = aimed a { k with x := (⟨p, x⟩ : Arch).get (k.d.extractLsb' 15 5) }
      ∧ e.1.r.a0 = ((⟨p, x⟩ : Arch).get (k.d.extractLsb' 20 5)).extractLsb' 0 8
      ∧ e.1.r.a1 = ((⟨p, x⟩ : Arch).get (k.d.extractLsb' 20 5)).extractLsb' 8 8
      ∧ (e.1.r.req = 1#1 → ¬ Shift k.d ∧ ¬ Store k.d) := by
  have A := does_sw (G := G rdy a) (q := c) (r := k.d.extractLsb' 15 5)
    (by show decode c.1.r.word = _; unfold Regs.word; rw [f.2.1, (free_regs f).2.2.1]; exact dec_swOf _) p x v
  have f3 := free_pk1b (rdy := rdy) (free_next (rdy := rdy) (free_next (rdy := rdy) f (by decide) ⟨.fetch, p⟩) (m := PK1A) (by decide) ⟨.store, 0⟩)
    ((⟨p, x⟩ : Arch).get (k.d.extractLsb' 15 5))
  revert A f3
  generalize (G rdy a).next ((G rdy a).next ((G rdy a).next c ⟨.fetch, p⟩) ⟨.store, 0⟩) ⟨.store, (⟨p, x⟩ : Arch).get (k.d.extractLsb' 15 5)⟩ = c3
  intro A f3
  have B := does_sw (G := G rdy a) (q := c3) (r := k.d.extractLsb' 20 5)
    (by show decode c3.1.r.word = _; unfold Regs.word; rw [f3.2.1, (free_regs f3).2.2.1]; exact dec_swOf _) (p + 4) x v
  obtain ⟨g1, g2, g3, g4⟩ := pk2_loop (rdy := rdy) f3 ⟨.fetch, p + 4⟩
  obtain ⟨r, h1, -, h3, h4, h5, h6, -, -⟩ := calm (rdy := rdy) (a := a) g1 (by rw [g2]; decide) ⟨.store, 0⟩
  have m5 := h5.trans (show r.nextMode = PK2B by unfold Regs.nextMode; rw [h6, g2]; rfl)
  obtain ⟨e, i1, -, i3, i4, i5, -, i7, i8, -, i10⟩ := three (rdy := rdy) (a := a) h1 (by rw [m5]; decide)
    ⟨.store, (⟨p + 4, x⟩ : Arch).get (k.d.extractLsb' 20 5)⟩
  rw [i1] at B
  exact ⟨e, Reach.then ⟨_, A⟩ ⟨_, B⟩, i3, i4.trans m5, i5.trans (h3.trans g3), i7, i8, fun y => g4 (h4 (i10 y).1).2.1⟩

theorem bits_not_zero (d x : W) : ¬ bitsOf d x = 0#4 := by
  unfold bitsOf
  split
  · split <;> decide
  · generalize x.extractLsb' 0 2 = j; revert j; decide

/-- The last clock of PK2B for a store of the six. -/
theorem part_clock {e : Board × Nat} (t3 : e.1.r.t = 3#2) (hm : e.1.r.mode = PK2B) (st : Store e.1.r.d) (rq : ¬ e.1.r.req = 1#1) (u : BitVec 8) :
    (clock rdy a e (u, 3)).1.r.t = 0#2 ∧ (clock rdy a e (u, 3)).1.r.mode = BACK
      ∧ core a (clock rdy a e (u, 3)).1 = ⟨DONE, e.1.r.x, lanesOf e.1.r.d e.1.r.a1 e.1.r.a0,
          e.1.log ++ [⟨false, ix e.1.r.x, bitsOf e.1.r.d e.1.r.x, lanesOf e.1.r.d e.1.r.a1 e.1.r.a0⟩]⟩ := by
  have k : e.1.r.t = 3#2 ∧ e.1.r.mode = PK2B ∧ Store e.1.r.d := ⟨t3, hm, st⟩
  have n : ∀ m, ¬ PK2B = m → ¬ e.1.r.mode = m := fun m h k => h (hm.symm.trans k)
  have n1 := n LOOK (by decide); have n2 := n DATA (by decide); have n3 := n PK2 (by decide); have n4 := n PK1B (by decide)
  have g : ¬ e.1.r.go (rdy e.2) := fun k => rq k.1
  have R : (clock rdy a e (u, 3)).1.r.req = 1#1 := by
    unfold clock Regs.edge; simp only [eq_false n1, eq_true k, false_and, and_false, true_or, or_true, if_false, if_true]
  have J : (clock rdy a e (u, 3)).1.r.job = DONE := by
    unfold clock Regs.edge; simp only [eq_false n1, eq_true k, false_and, and_false, or_true, if_false, if_true]
  have E : (clock rdy a e (u, 3)).1.r.we = bitsOf e.1.r.d e.1.r.x := by
    unfold clock Regs.edge; simp only [eq_false n1, eq_false n2, eq_false n3, eq_true k, false_and, and_false, or_false, if_false, if_true]
  have X : (clock rdy a e (u, 3)).1.r.x = e.1.r.x := by
    unfold clock Regs.edge
    simp only [eq_false n1, eq_false n3, eq_false n4, eq_false st.2, eq_false g, false_and, and_false, or_false, if_false]
  have D : (clock rdy a e (u, 3)).1.r.d = lanesOf e.1.r.d e.1.r.a1 e.1.r.a0 := by
    unfold clock Regs.edge; simp only [eq_false n2, eq_true k, and_false, if_false, if_true]
  refine ⟨by show e.1.r.t + 1#2 = _; rw [t3]; decide, (if_pos t3).trans ?_, ?_⟩
  · unfold Regs.nextMode; rw [hm]; exact if_pos st
  · unfold core Regs.asks
    rw [if_pos R, J, E, X, D, show (clock rdy a e (u, 3)).1.log = e.1.log from if_neg g, if_neg (bits_not_zero _ _)]
    rfl

/-- The last clock of PK2B for a shift. -/
theorem shift_clock {e : Board × Nat} (t3 : e.1.r.t = 3#2) (hm : e.1.r.mode = PK2B) (s : Shift e.1.r.d) (rq : ¬ e.1.r.req = 1#1) (u : BitVec 8) :
    Free a (clock rdy a e (u, 3)) PUT ⟨e.1.r.job, sraOf e.1.r.d e.1.r.x e.1.r.a0, e.1.r.d, e.1.log⟩ := by
  have k : e.1.r.t = 3#2 ∧ e.1.r.mode = PK2B ∧ Shift e.1.r.d := ⟨t3, hm, s⟩
  have n : ∀ m, ¬ PK2B = m → ¬ e.1.r.mode = m := fun m h k => h (hm.symm.trans k)
  have n1 := n LOOK (by decide); have n2 := n DATA (by decide); have n3 := n PK2 (by decide); have n4 := n PK1B (by decide)
  have g : ¬ e.1.r.go (rdy e.2) := fun k => rq k.1
  have ns : ¬ Store e.1.r.d := fun y => y.2 s
  have R : (clock rdy a e (u, 3)).1.r.req = e.1.r.req := by
    unfold clock Regs.edge
    simp only [eq_false n1, eq_false n2, eq_false n3, eq_false ns, eq_false g, false_and, and_false, or_false, if_false]
  have J : (clock rdy a e (u, 3)).1.r.job = e.1.r.job := by
    unfold clock Regs.edge; simp only [eq_false n1, eq_false n2, eq_false n3, eq_false ns, false_and, and_false, or_false, if_false]
  have X : (clock rdy a e (u, 3)).1.r.x = sraOf e.1.r.d e.1.r.x e.1.r.a0 := by
    unfold clock Regs.edge; simp only [eq_false n1, eq_false n4, eq_true k, false_and, and_false, or_false, if_false, if_true]
  have D : (clock rdy a e (u, 3)).1.r.d = e.1.r.d := by
    unfold clock Regs.edge; simp only [eq_false n2, eq_false ns, eq_false g, false_and, and_false, if_false]
  refine ⟨by show e.1.r.t + 1#2 = _; rw [t3]; decide, (if_pos t3).trans ?_, by rw [R]; exact rq, ?_⟩
  · unfold Regs.nextMode; rw [hm]; exact (if_neg ns).trans (if_neg rq)
  · rw [core_idle (by rw [R]; exact rq), J, X, D, show (clock rdy a e (u, 3)).1.log = e.1.log from if_neg g]

/-- (5) The wait: `jal x0, -4`, and `addi x0, x0, 0` with it again for as long as the answer does not come. -/
theorem back_ends (H : ∀ n, ∃ n', n ≤ n' ∧ rdy n' = 1#1) {c : Board × Nat} (ht : c.1.r.t = 0#2) (hm : c.1.r.mode = BACK)
    {p : W} (al : p.extractLsb' 0 2 = 0) (x : BitVec 5 → W) (v : W) :
    ∃ c', Reach rdy a ⟨⟨p + 4, x⟩, v⟩ c ⟨⟨p, x⟩, v⟩ c' ∧ Free a c' (afterBack (core a c.1)) (core a c.1) := by
  have main : ∀ (N : Nat) (c : Board × Nat), c.1.r.t = 0#2 → c.1.r.mode = BACK →
      (c.1.r.req = 1#1 → ∃ n', c.2 ≤ n' ∧ n' < c.2 + N ∧ rdy n' = 1#1) →
      ∃ c', Reach rdy a ⟨⟨p + 4, x⟩, v⟩ c ⟨⟨p, x⟩, v⟩ c' ∧ Free a c' (afterBack (core a c.1)) (core a c.1) := by
    intro N
    induction N with
    | zero =>
      intro c ht hm B
      have rq : ¬ c.1.r.req = 1#1 := fun k => by obtain ⟨n', b1, b2, -⟩ := B k; omega
      have J := does_jal (G := G rdy a) (q := c) (by rw [word_back hm]; exact dec_back4) (p + 4) x v (add_back p _ _ (by decide)) al
      exact ⟨_, ⟨_, J⟩, free_next (m := BACK) ⟨ht, hm, rq, rfl⟩ (by decide) _⟩
    | succ N ih =>
      intro c ht hm B
      have J := does_jal (G := G rdy a) (q := c) (by rw [word_back hm]; exact dec_back4) (p + 4) x v (add_back p _ _ (by decide)) al
      by_cases rq : c.1.r.req = 1#1
      · obtain ⟨r, h1, h2, h3, h4, h5, h6, h7, h8⟩ := calm (rdy := rdy) (a := a) ht (by rw [hm]; decide) ⟨.fetch, p + 4⟩
        by_cases rr : r.req = 1#1
        · have m' : ((G rdy a).next c ⟨.fetch, p + 4⟩).1.r.mode = AGAIN := by
            rw [h5]; unfold Regs.nextMode; rw [h6, hm, rr]; rfl
          have K := does_nop (G := G rdy a) (q := (G rdy a).next c ⟨.fetch, p + 4⟩) (by rw [word_nop (.inr (.inl m'))]; exact dec_nop) p x v
          obtain ⟨r', g1, g2, g3, g4, g5, g6, -, -⟩ := calm (rdy := rdy) (a := a) h1 (by rw [m']; decide) ⟨.fetch, p⟩
          have m'' : ((G rdy a).next ((G rdy a).next c ⟨.fetch, p + 4⟩) ⟨.fetch, p⟩).1.r.mode = BACK := by
            rw [g5]; unfold Regs.nextMode; rw [g6, m']; rfl
          obtain ⟨c', R, F⟩ := ih _ g1 m'' fun k => by
            obtain ⟨-, k1, k2⟩ := g4 k
            obtain ⟨-, -, k3⟩ := h4 k1
            obtain ⟨n', b1, b2, b3⟩ := B rq
            rw [h2] at k2 g2
            rw [g2]
            refine ⟨n', Nat.le_of_not_lt fun lt => ?_, by omega, b3⟩
            by_cases i : n' < c.2 + 4
            · exact k3 (n' - c.2) (by omega) (by rw [show c.2 + (n' - c.2) = n' by omega]; exact b3)
            · exact k2 (n' - (c.2 + 4)) (by omega) (by rw [show c.2 + 4 + (n' - (c.2 + 4)) = n' by omega]; exact b3)
          rw [g3, h3] at F
          exact ⟨c', Reach.then ⟨_, J⟩ (Reach.then ⟨_, K⟩ R), F⟩
        · obtain ⟨j, d⟩ := h8 rr
          refine ⟨_, ⟨_, J⟩, h1, ?_, fun k => rr (h4 k).1, h3⟩
          rw [h5]; unfold Regs.nextMode afterBack; rw [h6, hm, j, d]
          simp only [rr, if_false]; rfl
      · exact ⟨_, ⟨_, J⟩, free_next (m := BACK) ⟨ht, hm, rq, rfl⟩ (by decide) _⟩
  obtain ⟨n', h1, h2⟩ := H c.2
  exact main (n' + 1 - c.2) c ht hm fun _ => ⟨n', h1, by omega, h2⟩

/-- The last clock of LOOK with nothing on the port: an address has come. -/
theorem look_clock {e : Board × Nat} (t3 : e.1.r.t = 3#2) (hm : e.1.r.mode = LOOK) (rq : ¬ e.1.r.req = 1#1) {u : W}
    (h0 : e.1.r.a0 = u.extractLsb' 0 8) (h1 : e.1.r.a1 = u.extractLsb' 8 8) (h2 : e.1.r.a2 = u.extractLsb' 16 8) :
    (clock rdy a e (u.extractLsb' 24 8, 3)).1.r.t = 0#2
      ∧ (clock rdy a e (u.extractLsb' 24 8, 3)).1.r.mode = (if e.1.r.fetch = 1#1 then BACK else DATA)
      ∧ (clock rdy a e (u.extractLsb' 24 8, 3)).1.r.req = e.1.r.fetch ∧ (clock rdy a e (u.extractLsb' 24 8, 3)).1.r.job = WORD
      ∧ (clock rdy a e (u.extractLsb' 24 8, 3)).1.r.x = u ∧ (clock rdy a e (u.extractLsb' 24 8, 3)).1.r.we = 0#4
      ∧ (clock rdy a e (u.extractLsb' 24 8, 3)).1.r.d = e.1.r.d ∧ (clock rdy a e (u.extractLsb' 24 8, 3)).1.log = e.1.log := by
  have k : e.1.r.t = 3#2 ∧ e.1.r.mode = LOOK ∧ ¬ e.1.r.req = 1#1 := ⟨t3, hm, rq⟩
  refine ⟨by show e.1.r.t + 1#2 = _; rw [t3]; decide, (if_pos t3).trans ?_, if_pos k, if_pos k, (if_pos (.inl k)).trans ?_,
    if_pos (.inl k), ?_, if_neg fun g => rq g.1⟩
  · unfold Regs.nextMode; rw [if_pos hm, if_neg rq]
  · show u.extractLsb' 24 8 ++ e.1.r.a2 ++ e.1.r.a1 ++ e.1.r.a0 = u
    rw [h0, h1, h2]; exact Host.bytes_word u
  · refine (if_neg fun n => ?_).trans ((if_neg fun n => ?_).trans (if_neg fun n => rq n.1.1))
    · rw [hm] at n; exact absurd n.2 (by decide)
    · rw [hm] at n; exact absurd n.2.1 (by decide)

/-- From LOOK: the fetch, or, with a store that has not been answered by the loop's end, once more. -/
theorem look_or (H : ∀ n, ∃ n', n ≤ n' ∧ rdy n' = 1#1) {c : Board × Nat} (ht : c.1.r.t = 0#2) (hm : c.1.r.mode = LOOK)
    {p : W} (al : p.extractLsb' 0 2 = 0) (x : BitVec 5 → W) (v : W) :
    (∃ c', Reach rdy a ⟨⟨p, x⟩, v⟩ c ⟨⟨p, x⟩, v⟩ c'
      ∧ Free a c' (if Mine (a (core a c.1).log.length) then PK1 else GIVE)
          ⟨WORD, p, a (core a c.1).log.length, (core a c.1).log ++ [⟨true, ix p, 0#4, 0#32⟩]⟩)
    ∨ (c.1.r.req = 1#1 ∧ ∃ c', Reach rdy a ⟨⟨p, x⟩, v⟩ c ⟨⟨p, x⟩, v⟩ c' ∧ Free a c' (afterBack (core a c.1)) (core a c.1)) := by
  have J := does_nop (G := G rdy a) (q := c) (by rw [word_nop (.inl hm)]; exact dec_nop) p x v
  obtain ⟨e, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10⟩ := three (rdy := rdy) (a := a) ht (by rw [hm]; decide) ⟨.fetch, p⟩
  rw [hm] at h4
  by_cases rq : e.1.r.req = 1#1
  · refine .inr ⟨(h10 rq).1, ?_⟩
    have Q : e.1.r.Quiet := by
      refine ⟨?_, fun k => by rw [h4] at k; exact absurd k.2 (by decide)⟩
      rw [h4]
      rintro ⟨-, k | k | k | k⟩
      · exact k.2 rq
      · exact absurd k (by decide)
      · exact absurd k (by decide)
      · exact absurd k.1 (by decide)
    obtain ⟨g1, g2, -, g4, -⟩ := last_quiet (rdy := rdy) (a := a) h3 Q (p.extractLsb' 24 8)
    rw [h1] at J
    obtain ⟨c', R, F⟩ := back_ends H g1 (by rw [g2]; unfold Regs.nextMode; rw [if_pos h4, if_pos rq]) al x v
    rw [g4, h5] at F
    exact ⟨c', Reach.then ⟨_, J⟩ R, F⟩
  · refine .inl ?_
    obtain ⟨g1, g2, g3, g4, g5, g6, g7, g8⟩ := look_clock (rdy := rdy) (a := a) h3 h4 rq (u := p) h7 h8 h9
    have f1 : e.1.r.fetch = 1#1 := h6.mpr rfl
    rw [h1] at J
    obtain ⟨c', R, F⟩ := back_ends H g1 (g2.trans (if_pos f1)) al x v
    have L : (core a c.1).log = e.1.log := by rw [← h5, core_idle rq]
    have K : core a (clock rdy a e (p.extractLsb' 24 8, 3)).1
        = ⟨WORD, p, a (core a c.1).log.length, (core a c.1).log ++ [⟨true, ix p, 0#4, 0#32⟩]⟩ := by
      unfold core Regs.asks
      rw [if_pos (g3.trans f1), g4, g5, g6, g8, ← L]
      rfl
    rw [K] at F
    exact ⟨c', Reach.then ⟨_, J⟩ R, F⟩

/-- (6a) From LOOK, with a store that may still stand there, to the program's word in hand. -/
theorem fetch_ends (H : ∀ n, ∃ n', n ≤ n' ∧ rdy n' = 1#1) {c : Board × Nat} (ht : c.1.r.t = 0#2) (hm : c.1.r.mode = LOOK) (hi : c.1.r.Inv)
    {p : W} (al : p.extractLsb' 0 2 = 0) (x : BitVec 5 → W) (v : W) :
    ∃ c', Reach rdy a ⟨⟨p, x⟩, v⟩ c ⟨⟨p, x⟩, v⟩ c'
      ∧ Free a c' (if Mine (a c.1.asked.length) then PK1 else GIVE)
          ⟨WORD, p, a c.1.asked.length, c.1.asked ++ [⟨true, ix p, 0#4, 0#32⟩]⟩ := by
  rw [← core_log a]
  obtain h | ⟨rq, c1, R, F⟩ := look_or (a := a) H ht hm al x v
  · exact h
  · have j : (core a c.1).job = DONE := by
      have := hi rq
      rw [hm] at this
      have : c.1.r.job = DONE := by
        rcases this with k | k | k | k
        · exact k.2
        · exact absurd k (by decide)
        · exact absurd k (by decide)
        · exact absurd k.1 (by decide)
      unfold core; rw [if_pos rq]; exact this
    have m : afterBack (core a c.1) = LOOK := by unfold afterBack; rw [j]; rfl
    obtain ⟨f1, f2, f3, f4⟩ := F
    obtain ⟨c', R', F'⟩ | ⟨n, -⟩ := look_or (a := a) H f1 (f2.trans m) al x v
    · rw [f4] at F'
      exact ⟨c', R.then R', F'⟩
    · exact absurd n f3

/-- PK1 to the end of the wait, for a store of the six. -/
theorem peek_store (H : ∀ n, ∃ n', n ≤ n' ∧ rdy n' = 1#1) {c : Board × Nat} {k : Core} (f : Free a c PK1 k) (st : Store k.d)
    {p : W} (al : p.extractLsb' 0 2 = 0) (x : BitVec 5 → W) (v : W) :
    let g := (⟨p, x⟩ : Arch).get
    let y := g (k.d.extractLsb' 15 5) + immOf k.d
    let u := g (k.d.extractLsb' 20 5)
    ∃ c', Reach rdy a ⟨⟨p, x⟩, v⟩ c ⟨⟨p + 4, x⟩, v⟩ c' ∧ ∃ k', Free a c' LOOK k'
      ∧ k'.log = k.log ++ [⟨false, ix y, bitsOf k.d y, lanesOf k.d (u.extractLsb' 8 8) (u.extractLsb' 0 8)⟩] := by
  intro g y u
  obtain ⟨e, R, t3, hm, C, h0, h1, h2⟩ := peek_all (rdy := rdy) f p x v
  have rq : ¬ e.1.r.req = 1#1 := fun q => (h2 q).2 st
  rw [show aimed a { k with x := (⟨p, x⟩ : Arch).get (k.d.extractLsb' 15 5) } = ⟨RESULT, y, k.d, k.log⟩ from
    (if_neg st.2).trans (if_pos st), core_idle rq] at C
  simp only [Core.mk.injEq] at C
  obtain ⟨-, cx, cd, cl⟩ := C
  obtain ⟨g1, g2, g3⟩ := part_clock (rdy := rdy) (a := a) t3 hm (by rw [cd]; exact st) rq (u.extractLsb' 24 8)
  obtain ⟨c', R', F⟩ := back_ends H g1 g2 (plus4 al) x v
  rw [g3, cx, cd, cl, h0, h1] at F
  exact ⟨c', R.then R', _, F, rfl⟩

/-- PK1 to PUT, for a load (`lw` too) and for a shift: `x` holds what goes into `rd`. -/
theorem peek_value (H : ∀ n, ∃ n', n ≤ n' ∧ rdy n' = 1#1) {c : Board × Nat} {k : Core} (f : Free a c PK1 k) (st : ¬ Store k.d)
    {p : W} (al : p.extractLsb' 0 2 = 0) (x : BitVec 5 → W) (v : W) :
    let g := (⟨p, x⟩ : Arch).get
    let y := g (k.d.extractLsb' 15 5) + immOf k.d
    ∃ c', Reach rdy a ⟨⟨p, x⟩, v⟩ c ⟨⟨p + 4 + 4, x⟩, v⟩ c' ∧ ∃ j, Free a c' PUT
      (if Shift k.d then ⟨j, sraOf k.d (g (k.d.extractLsb' 15 5)) ((g (k.d.extractLsb' 20 5)).extractLsb' 0 8), k.d, k.log⟩
       else ⟨j, loadOf k.d (a k.log.length) y, k.d, k.log ++ [⟨false, ix y, 0#4, 0#32⟩]⟩) := by
  intro g y
  obtain ⟨e, R, t3, hm, C, h0, h1, h2⟩ := peek_all (rdy := rdy) f p x v
  by_cases s : Shift k.d
  · have rq : ¬ e.1.r.req = 1#1 := fun q => (h2 q).1 s
    rw [show aimed a { k with x := (⟨p, x⟩ : Arch).get (k.d.extractLsb' 15 5) } = ⟨RESULT, g (k.d.extractLsb' 15 5), k.d, k.log⟩ from
      if_pos s, core_idle rq] at C
    simp only [Core.mk.injEq] at C
    obtain ⟨-, cx, cd, cl⟩ := C
    have F := shift_clock (rdy := rdy) (a := a) t3 hm (by rw [cd]; exact s) rq ((g (k.d.extractLsb' 20 5)).extractLsb' 24 8)
    rw [cx, cd, cl, h0] at F
    exact ⟨_, R, e.1.r.job, by rw [if_pos s]; exact F⟩
  · rw [show aimed a { k with x := (⟨p, x⟩ : Arch).get (k.d.extractLsb' 15 5) }
      = ⟨RESULT, loadOf k.d (a k.log.length) y, k.d, k.log ++ [⟨false, ix y, 0#4, 0#32⟩]⟩ from (if_neg s).trans (if_neg st)] at C
    have D : e.1.r.d = k.d := by
      have := congrArg Core.d C
      unfold core at this
      by_cases rq : e.1.r.req = 1#1
      · have j : e.1.r.job = RESULT := by have := congrArg Core.job C; rw [show (core a e.1).job = e.1.r.job by unfold core; split <;> rfl] at this; exact this
        rw [if_pos rq, j] at this; exact this
      · rw [if_neg rq] at this; exact this
    have Q : e.1.r.Quiet := by
      refine ⟨?_, fun y => by rw [hm] at y; exact absurd y.2 (by decide)⟩
      rw [hm, D]
      rintro ⟨-, y | y | y | y⟩
      · exact absurd y.1 (by decide)
      · exact absurd y (by decide)
      · exact absurd y (by decide)
      · exact y.2.elim st s
    obtain ⟨g1, g2, -, g4, g5⟩ := last_quiet (rdy := rdy) (a := a) t3 Q ((g (k.d.extractLsb' 20 5)).extractLsb' 24 8)
    have m : e.1.r.nextMode = if e.1.r.req = 1#1 then AGAIN else PUT := by
      unfold Regs.nextMode; rw [hm, D]; exact if_neg st
    revert R g1 g2 g4 g5
    generalize clock rdy a e ((g (k.d.extractLsb' 20 5)).extractLsb' 24 8, 3) = c6
    intro R g1 g2 g4 g5
    by_cases rq : e.1.r.req = 1#1
    · rw [m, if_pos rq] at g2
      have K := does_nop (G := G rdy a) (q := c6) (by rw [word_nop (.inr (.inl g2))]; exact dec_nop) (p + 4 + 4) x v
      obtain ⟨r, i1, -, i3, -, i5, i6, -, -⟩ := calm (rdy := rdy) (a := a) g1 (by rw [g2]; decide) ⟨.fetch, p + 4 + 4⟩
      obtain ⟨c', R', F⟩ := back_ends H i1 (i5.trans (by unfold Regs.nextMode; rw [i6, g2]; rfl)) (plus4 (plus4 al)) x v
      rw [i3, g4, C] at F
      exact ⟨c', R.then (Reach.then ⟨_, K⟩ R'), RESULT, by rw [if_neg s]; exact F⟩
    · rw [m, if_neg rq] at g2
      exact ⟨c6, R, RESULT, by rw [if_neg s]; exact ⟨g1, g2, fun y => rq (g5 y).1, g4.trans C⟩⟩

/-- `lw r, 0(x0)` of the design's own: `m` gives the instruction and `m + 1` the word `u`, that the next `lw` finds. -/
theorem free_lw {c : Board × Nat} {k : Core} {m : BitVec 4} (f : Free a c m k) (h : m = PUT ∨ m = POKE) {r : BitVec 5}
    (w : c.1.r.word = lwTo r) (s : Arch) (v : W) :
    ∃ c' v', Reach rdy a ⟨s, v⟩ c ⟨{ s.set r v with pc := s.pc + 4 }, v'⟩ c' ∧ Free a c' (m + 2#4) k ∧ (m = PUT → v' = k.x) := by
  have L := does_lw (G := G rdy a) (q := c) (by show decode c.1.r.word = _; rw [w]; exact dec_lwTo r) s v
  have f1 : Free a ((G rdy a).next c ⟨.fetch, s.pc⟩) (m + 1#4) k := by
    have := free_next (rdy := rdy) f (by rcases h with rfl | rfl <;> decide) ⟨.fetch, s.pc⟩
    rcases h with rfl | rfl <;> exact this
  have f2 := free_next (rdy := rdy) f1 (by rcases h with rfl | rfl <;> decide) ⟨.load, 0⟩
  refine ⟨_, _, ⟨_, L⟩, by rcases h with rfl | rfl <;> exact f2, ?_⟩
  rintro rfl
  show Regs.word _ = _; unfold Regs.word; rw [f1.2.1, (free_regs f1).2.1]; rfl

/-- (6c) PUT to LAST: `x` goes into `rd`. -/
theorem put_ends {c : Board × Nat} {k : Core} (f : Free a c PUT k) {p : W} (al : p.extractLsb' 0 2 = 0) (x : BitVec 5 → W) (v : W) :
    ∃ c' v', Reach rdy a ⟨⟨p + 4 + 4, x⟩, v⟩ c ⟨{ (⟨p, x⟩ : Arch).set (k.d.extractLsb' 7 5) k.x with pc := p + 4 }, v'⟩ c' ∧ Free a c' LOOK k := by
  obtain ⟨c1, v1, A, f1, e1⟩ := free_lw (rdy := rdy) f (.inl rfl) (r := 0) (by unfold Regs.word; rw [f.2.1]; rfl) ⟨p + 4 + 4, x⟩ v
  obtain rfl := e1 rfl
  obtain ⟨c2, v2, B, f2, -⟩ := free_lw (rdy := rdy) f1 (.inr rfl) (r := k.d.extractLsb' 7 5)
    (by unfold Regs.word; rw [f1.2.1, (free_regs f1).2.2.1]; rfl) ⟨p + 4 + 4 + 4, x⟩ k.x
  rw [show ({ (⟨p + 4 + 4 + 4, x⟩ : Arch).set (k.d.extractLsb' 7 5) k.x with pc := (⟨p + 4 + 4 + 4, x⟩ : Arch).pc + 4 } : Arch)
    = ⟨p + 4 + 4 + 4 + 4, ((⟨p, x⟩ : Arch).set (k.d.extractLsb' 7 5) k.x).x⟩ from set_pc _ p _ x _ _] at B
  have m2 : c2.1.r.mode = LAST := f2.2.1
  have C := does_jal (G := G rdy a) (q := c2) (by show decode c2.1.r.word = _; unfold Regs.word; rw [m2]; exact dec_back12) (p + 4 + 4 + 4 + 4)
    ((⟨p, x⟩ : Arch).set (k.d.extractLsb' 7 5) k.x).x v2 (t := p + 4)
    (by simp only [BitVec.add_assoc]; exact congrArg (p + ·) (by decide)) (plus4 al)
  exact ⟨_, _, Reach.then A (Reach.then B ⟨_, C⟩), free_next (rdy := rdy) (m := LAST) f2 (by decide) _⟩

/-- The last clock of DATA: a word's store stands on the port. -/
theorem data_loop {c : Board × Nat} {k : Core} (f : Free a c DATA k) (u : W) :
    ((G rdy a).next c ⟨.store, u⟩).1.r.t = 0#2 ∧ ((G rdy a).next c ⟨.store, u⟩).1.r.mode = LOOK
      ∧ ((G rdy a).next c ⟨.store, u⟩).1.r.job = DONE
      ∧ core a ((G rdy a).next c ⟨.store, u⟩).1 = ⟨DONE, k.x, u, k.log ++ [⟨false, ix k.x, 15#4, u⟩]⟩ := by
  obtain ⟨ht, hm, rq, rfl⟩ := f
  obtain ⟨e, h1, -, t3, h4, h5, -, h7, h8, h9, h10⟩ := three (rdy := rdy) (a := a) ht (by rw [hm]; decide) ⟨.store, u⟩
  rw [hm] at h4
  have eq : ¬ e.1.r.req = 1#1 := fun k => rq (h10 k).1
  have k : e.1.r.t = 3#2 ∧ e.1.r.mode = DATA := ⟨t3, h4⟩
  have n : ∀ m, ¬ DATA = m → ¬ e.1.r.mode = m := fun m h k => h (h4.symm.trans k)
  have n1 := n LOOK (by decide); have n2 := n PK2B (by decide); have n3 := n PK2 (by decide); have n4 := n PK1B (by decide)
  have g : ¬ e.1.r.go (rdy e.2) := fun k => eq k.1
  rw [h1]
  have R : (clock rdy a e (u.extractLsb' 24 8, 3)).1.r.req = 1#1 := by
    unfold clock Regs.edge; simp only [eq_false n1, eq_true k, false_and, and_false, true_or, if_false, if_true]
  have J : (clock rdy a e (u.extractLsb' 24 8, 3)).1.r.job = DONE := by
    unfold clock Regs.edge; simp only [eq_false n1, eq_true k, false_and, and_false, true_or, if_false, if_true]
  have E : (clock rdy a e (u.extractLsb' 24 8, 3)).1.r.we = 15#4 := by
    unfold clock Regs.edge; simp only [eq_false n1, eq_false n3, eq_true k, false_and, and_false, or_false, if_false, if_true]
  have X : (clock rdy a e (u.extractLsb' 24 8, 3)).1.r.x = e.1.r.x := by
    unfold clock Regs.edge; simp only [eq_false n1, eq_false n2, eq_false n3, eq_false n4, eq_false g, false_and, and_false, or_false, if_false]
  have D : (clock rdy a e (u.extractLsb' 24 8, 3)).1.r.d = u := by
    refine (if_pos k).trans ?_
    show u.extractLsb' 24 8 ++ e.1.r.a2 ++ e.1.r.a1 ++ e.1.r.a0 = u
    rw [h7, h8, h9]; exact Host.bytes_word u
  refine ⟨by show e.1.r.t + 1#2 = _; rw [t3]; decide, (if_pos t3).trans (by unfold Regs.nextMode; rw [h4]; rfl), J, ?_⟩
  rw [← h5, core_idle eq]
  unfold core Regs.asks
  rw [if_pos R, J, E, X, D, show (clock rdy a e (u.extractLsb' 24 8, 3)).1.log = e.1.log from if_neg g]
  rfl

/-- LOOK while the machine stores a word: its address. -/
theorem look_store {c : Board × Nat} {k : Core} (f : Free a c LOOK k) (u : W) :
    Free a ((G rdy a).next c ⟨.store, u⟩) DATA ⟨WORD, u, k.d, k.log⟩ := by
  obtain ⟨ht, hm, rq, rfl⟩ := f
  obtain ⟨e, h1, -, t3, h4, h5, h6, h7, h8, h9, h10⟩ := three (rdy := rdy) (a := a) ht (by rw [hm]; decide) ⟨.store, u⟩
  have eq : ¬ e.1.r.req = 1#1 := fun k => rq (h10 k).1
  have f0 : ¬ e.1.r.fetch = 1#1 := fun k => absurd (h6.mp k) (by simp)
  obtain ⟨g1, g2, g3, g4, g5, -, g7, g8⟩ := look_clock (rdy := rdy) (a := a) t3 (h4.trans hm) eq (u := u) h7 h8 h9
  rw [h1]
  refine ⟨g1, g2.trans (if_neg f0), by rw [g3]; exact f0, ?_⟩
  rw [core_idle (by rw [g3]; exact f0), g4, g5, g7, g8, ← h5, core_idle eq]

/-- (6) ⭐ **ONE INSTRUCTION on the port**, from LOOK to LOOK; a store of the instruction before may still stand there at both ends. -/
theorem one_instructionP (H : ∀ n, ∃ n', n ≤ n' ∧ rdy n' = 1#1) {c : Board × Nat} (ht : c.1.r.t = 0#2) (hm : c.1.r.mode = LOOK) (hi : c.1.r.Inv)
    {s s' t : EState} {o : Option Req} (st : Stands false t s)
    (h : stepP s (a c.1.asked.length) (a (c.1.asked.length + 1)) = some (s', o)) :
    ∃ c' t', Reach rdy a t c t' c' ∧ c'.1.r.t = 0#2 ∧ c'.1.r.mode = LOOK ∧ c'.1.r.Inv ∧ Stands false t' s'
      ∧ c'.1.asked = c.1.asked ++ ⟨true, ix s.arch.pc, 0#4, 0#32⟩ :: o.toList := by
  obtain ⟨ha, -, al⟩ := st
  obtain ⟨⟨p, x⟩, u⟩ := s
  obtain ⟨t0, v⟩ := t
  obtain rfl : t0 = ⟨p, x⟩ := ha
  replace al : p.extractLsb' 0 2 = 0 := al
  obtain ⟨c1, R, F⟩ := fetch_ends (a := a) H ht hm hi al x v
  have len : (c.1.asked ++ [(⟨true, ix p, 0#4, 0#32⟩ : Req)]).length = c.1.asked.length + 1 := List.length_append
  revert h F
  generalize a c.1.asked.length = i
  generalize hv : a (c.1.asked.length + 1) = w
  generalize c.1.asked = L at len hv ⊢
  intro h F
  -- the end of an instruction with nothing on the port
  have done : ∀ {c' : Board × Nat} {k' : Core} {ar : Arch} {v' : W}, Reach rdy a ⟨⟨p, x⟩, v⟩ c1 ⟨ar, v'⟩ c' → Free a c' LOOK k' → s'.arch = ar →
      ar.pc.extractLsb' 0 2 = 0 → k'.log = (L ++ [⟨true, ix p, 0#4, 0#32⟩]) ++ o.toList →
      ∃ c' t', Reach rdy a ⟨⟨p, x⟩, v⟩ c t' c' ∧ c'.1.r.t = 0#2 ∧ c'.1.r.mode = LOOK ∧ c'.1.r.Inv ∧ Stands false t' s'
        ∧ c'.1.asked = L ++ ⟨true, ix p, 0#4, 0#32⟩ :: o.toList := by
    intro c' k' ar v' R' F' e e4 e5
    refine ⟨c', _, R.then R', F'.1, F'.2.1, fun g => absurd g F'.2.2.1, ⟨e.symm, fun n => absurd n (by decide), by rw [e]; exact e4⟩, ?_⟩
    rw [← core_log a, F'.2.2.2, e5, List.append_assoc]; rfl
  by_cases mi : Mine i
  · rw [if_pos mi] at F
    by_cases so : Store i
    · -- `sb` and `sh`
      obtain ⟨d, hd⟩ : ∃ d, decodeP i = some d := by
        rcases mine_only mi with h | ⟨d, hd, ow⟩
        · exact h
        · exact absurd so (own_result hd ow (fun _ => 0#32) 0 0).2
      obtain ⟨-, r1, r2, -⟩ := part_fields hd
      obtain ⟨ns, ai, ⟨-, op⟩ | ⟨n, -⟩⟩ := part_result hd ((⟨p, x⟩ : Arch).get d.rs1)
      rotate_left; · exact absurd so n
      unfold stepP at h
      rw [hd] at h
      obtain ⟨⟨s2, m2⟩, hx, h⟩ := Option.map_eq_some_iff.mp h
      simp only [Prod.mk.injEq] at h
      obtain ⟨rfl, rfl⟩ := h
      obtain ⟨-, e, -⟩ | ⟨n, -⟩ := execP_host hx
      rotate_left; · exact absurd op n
      obtain ⟨c2, R2, k2, F2, e2⟩ := peek_store H F so al x v
      refine done R2 F2 (by rw [e]) (plus4 al) (e2.trans ?_)
      rw [if_pos op, ← ai, r1, r2]
      unfold aim; rw [if_neg ns]; rfl
    · -- a load or a shift: its value, and the port
      obtain ⟨c2, R2, j, F2⟩ := peek_value H F so al x v
      obtain ⟨c3, v3, R3, F3⟩ := put_ends F2 al x v
      dsimp only at R3 F3
      rw [len, hv] at R3 F3
      obtain ⟨d, hd⟩ | ⟨d, hd, ow⟩ := mine_only mi
      · obtain ⟨rd, r1, r2, -⟩ := part_fields hd
        obtain ⟨ns, ai, ⟨n, -⟩ | ⟨-, op⟩⟩ := part_result hd ((⟨p, x⟩ : Arch).get d.rs1)
        · exact absurd n so
        unfold stepP at h
        rw [hd] at h
        obtain ⟨⟨s2, m2⟩, hx, h⟩ := Option.map_eq_some_iff.mp h
        simp only [Prod.mk.injEq] at h
        obtain ⟨rfl, rfl⟩ := h
        obtain ⟨n, -⟩ | ⟨-, -, e⟩ := execP_host hx
        · exact absurd n op
        simp only [if_neg ns] at R3 F3
        have ad : (⟨p, x⟩ : Arch).get (i.extractLsb' 15 5) + immOf i = (⟨p, x⟩ : Arch).get d.rs1 + d.imm := by
          rw [← ai, r1]; unfold aim; rw [if_neg ns]
        refine done (R2.then R3) F3 ?_ (plus4 al) ?_
        · rw [e, ← load_part hd op, rd, ad]
        · rw [if_neg op, ad]; rfl
      · obtain ⟨rd, r1, r2, cl⟩ := own_fields hd ow
        obtain ⟨va, -⟩ := own_result hd ow (fun _ => w) ((⟨p, x⟩ : Arch).get d.rs1) ((⟨p, x⟩ : Arch).get d.rs2)
        have hP : decodeP i = none := by
          cases q : decodeP i with
          | none => rfl
          | some d' => rw [decodeP_new q] at hd; exact absurd hd (by simp)
        unfold stepP at h
        rw [hP] at h
        dsimp only at h
        rw [hd] at h
        obtain ⟨⟨s2, l2⟩, hx, h⟩ := Option.map_eq_some_iff.mp h
        simp only [Prod.mk.injEq] at h
        obtain ⟨rfl, rfl⟩ := h
        obtain ⟨e, nsw⟩ := exec_own (m := fun _ => w) hx ow
        by_cases sh : Shift i
        · have nlw : ¬ d.op = .lw := by
            rcases cl with ⟨-, o7, -⟩ | ⟨op, -⟩ | ⟨op, -⟩
            · exact absurd sh (of_load o7).2
            · rw [op]; decide
            · rw [op]; decide
          simp only [if_pos sh] at R3 F3 va
          refine done (R2.then R3) F3 ?_ (plus4 al) ?_
          · rw [e, ← va, rd, r1, r2]; unfold aim; rw [if_pos sh]
          · rw [if_neg nlw, if_neg nsw]; exact (List.append_nil _).symm
        · have lw : d.op = .lw := by
            rcases cl with ⟨op, -⟩ | ⟨-, o7, -⟩ | ⟨-, o7, -⟩
            · exact op
            · exact absurd (of_shift (.inl o7)).2 sh
            · exact absurd (of_shift (.inr o7)).2 sh
          have im : d.imm = immOf i := by
            rcases cl with ⟨-, o7, -, im⟩ | ⟨op, -⟩ | ⟨op, -⟩
            · rw [im]; exact (imm_load o7).symm
            · rw [lw] at op; exact absurd op (by decide)
            · rw [lw] at op; exact absurd op (by decide)
          simp only [if_neg sh] at R3 F3 va
          refine done (R2.then R3) F3 ?_ (plus4 al) ?_
          · rw [e, ← va, rd, r1]; unfold aim; rw [if_neg sh]
          · rw [if_pos lw, r1, im]; rfl
  · -- the machine does it
    rw [if_neg mi] at F
    have hP : decodeP i = none := by
      cases q : decodeP i with
      | none => rfl
      | some d' => exact absurd (mine_part q) mi
    unfold stepP at h
    rw [hP] at h
    dsimp only at h
    obtain ⟨d, hd⟩ : ∃ d, decode i = some d := by
      cases q : decode i with
      | none => rw [q] at h; exact absurd h (by simp)
      | some d => exact ⟨d, rfl⟩
    rw [hd] at h
    obtain ⟨⟨s2, l2⟩, hx, h⟩ := Option.map_eq_some_iff.mp h
    simp only [Prod.mk.injEq] at h
    obtain ⟨rfl, rfl⟩ := h
    have ow : ¬ own false d = true := fun q => mi (mine_own hd q)
    have nlw : ¬ d.op = .lw := fun q => ow (by simp [own, q])
    obtain ⟨al', cls⟩ := exec_facts false _ _ d _ l2 al hx
    obtain ⟨y, -⟩ := exec_plain (t := ⟨⟨p, x⟩, v⟩) hx nlw
      (.inr ⟨fun n => ow (by simp [own, n]), fun n => ow (by simp [own, n])⟩) rfl ((G rdy a).word ((G rdy a).next c1 ⟨.fetch, p⟩))
    have T : turn (G rdy a) ⟨⟨p, x⟩, v⟩ c1 = some (⟨s2.arch, v⟩, l2.foldl (G rdy a).next c1, l2) := by
      unfold turn
      rw [show (G rdy a).word c1 = i by show c1.1.r.word = _; unfold Regs.word; rw [F.2.1, (free_regs F).2.2.1]; rfl, hd]
      simp only [y]
    have F1 := free_next (rdy := rdy) (m := GIVE) F (by decide) ⟨.fetch, p⟩
    rcases cls with ⟨-, sw, hs, -⟩ | ⟨n, -⟩ | ⟨sw, -, hs, e⟩
    · subst hs
      refine done ⟨_, takes_turn T⟩ F1 rfl al' ?_
      rw [if_neg nlw, if_neg sw]; exact (List.append_nil _).symm
    · exact absurd n nlw
    · subst hs
      have F2 := look_store (rdy := rdy) F1 ((⟨p, x⟩ : Arch).get d.rs1 + d.imm)
      obtain ⟨g1, g2, g3, g4⟩ := data_loop (rdy := rdy) F2 ((⟨p, x⟩ : Arch).get d.rs2)
      refine ⟨_, _, R.then ⟨_, takes_turn T⟩, g1, g2, fun _ => .inl ⟨g2, g3⟩, ⟨rfl, fun n => absurd n (by decide), al'⟩, ?_⟩
      rw [← core_log a]
      refine (congrArg Core.log g4).trans ?_
      rw [if_neg nlw, if_pos sw]; exact List.append_assoc _ _ _

theorem all_instructionsP (H : ∀ n, ∃ n', n ≤ n' ∧ rdy n' = 1#1) (r0 : BitVec 5 → W) (r : Regs) (hr0 : r.mode = LOOK ∧ r.t = 0#2 ∧ r.req = 0#1) :
    ∀ (k : Nat) (s : EState) (l : List Req), runP a r0 k = some (s, l) →
      ∃ c t, Reach rdy a (EState.init r0) (⟨r, []⟩, 0) t c ∧ c.1.r.t = 0#2 ∧ c.1.r.mode = LOOK ∧ c.1.r.Inv ∧ Stands false t s ∧ c.1.asked = l
  | 0, s, l, h => by
    simp only [runP, Option.some.injEq, Prod.mk.injEq] at h
    obtain ⟨rfl, rfl⟩ := h
    have n : ¬ r.req = 1#1 := by rw [hr0.2.2]; decide
    exact ⟨_, _, ⟨0, [], .stay, rfl⟩, hr0.2.1, hr0.1, fun g => absurd g n, ⟨rfl, fun _ => rfl, (by decide : (0#32).extractLsb' 0 2 = 0)⟩, if_neg n⟩
  | k + 1, s, l, h => by
    obtain ⟨⟨s1, l1⟩, h1, h2⟩ := Option.bind_eq_some_iff.mp h
    obtain ⟨⟨s2, o⟩, h3, h4⟩ := Option.map_eq_some_iff.mp h2
    simp only [Prod.mk.injEq] at h4
    obtain ⟨rfl, rfl⟩ := h4
    obtain ⟨c, t, R, a1, a2, a3, a4, rfl⟩ := all_instructionsP H r0 r hr0 k s1 l1 h1
    obtain ⟨c', t', R', b1, b2, b3, b4, b5⟩ := one_instructionP H a1 a2 a3 a4 h3
    exact ⟨c', t', R.then R', b1, b2, b3, b4, b5⟩

/-- Where nothing is asked, `mem_ready` is not looked at. -/
theorem edge_idle (r : Regs) (uo : BitVec 8) (uio : BitVec 2) (z z' : BitVec 1) (q : W) (h : ¬ r.req = 1#1) :
    r.edge uo uio z q = r.edge uo uio z' q := by
  unfold Regs.edge Regs.go
  simp only [h, false_and, if_false]

/-- (7) An answer has to come only where a request stands. After its last 1 `mem_ready` can as well be 1 for ever: the run is the same. -/
theorem ready_again {M : PinMachine} {q : Nat → W} {r0 : BitVec 5 → W} {r : Regs}
    (hr : ∀ n, (onPort M rdy q r0 r n).2.r.req = 1#1 → ∃ n', n ≤ n' ∧ rdy n' = 1#1) :
    ∃ rdy' : Nat → BitVec 1, (∀ n, ∃ n', n ≤ n' ∧ rdy' n' = 1#1) ∧ (∀ n, onPort M rdy' q r0 r n = onPort M rdy q r0 r n)
      ∧ ∀ n, (onPort M rdy q r0 r n).2.r.go (rdy' n) → (onPort M rdy q r0 r n).2.r.go (rdy n) := by
  by_cases h : ∀ n, ∃ n', n ≤ n' ∧ rdy n' = 1#1
  · exact ⟨rdy, h, fun _ => rfl, fun _ g => g⟩
  · obtain ⟨N, hN⟩ := Classical.not_forall.mp h
    have quiet : ∀ n, N ≤ n → ¬ (onPort M rdy q r0 r n).2.r.req = 1#1 := fun n k g => by
      obtain ⟨n', a1, a2⟩ := hr n g
      exact hN ⟨n', Nat.le_trans k a1, a2⟩
    refine ⟨fun n => if n < N then rdy n else 1#1, fun n => ⟨n + N, by omega, if_neg (by omega)⟩, fun n => ?_, fun n g => ?_⟩
    · induction n with
      | zero => rfl
      | succ n ih =>
        show (M.step _ _, (⟨Regs.edge _ _ _ _ _, _⟩ : Board)) = (M.step _ _, (⟨Regs.edge _ _ _ _ _, _⟩ : Board))
        rw [ih]
        by_cases k : n < N
        · simp only [k, if_true]
        · have i := quiet n (by omega)
          rw [edge_idle _ _ _ _ (rdy n) _ i]
          simp only [Regs.go, i, false_and, if_false]
    · by_cases k : n < N
      · simp only [k, if_true] at g; exact g
      · exact absurd g.1 (quiet n (by omega))


/-! ## The statement -/

/-- ⭐⭐ With this design, any machine that refines RV32I with erratum E runs RV32I on ANY port: whatever the answers are (`ha` only gives them
a name) and however long each takes (`hr`), the program sees each of them once, and the port sees the program's fetches, loads and stores and
nothing else. -/
theorem port_runs {M : PinMachine} (hM : RefinesE M) (rdy : Nat → BitVec 1) (q : Nat → W) (a : Nat → W) (r0 : BitVec 5 → W) (r : Regs)
    (hr0 : r.mode = LOOK ∧ r.t = 0#2 ∧ r.req = 0#1)
    (ha : ∀ n, (onPort M rdy q r0 r n).2.r.go (rdy n) → q n = a (onPort M rdy q r0 r n).2.log.length)
    (hr : ∀ n, (onPort M rdy q r0 r n).2.r.req = 1#1 → ∃ n', n ≤ n' ∧ rdy n' = 1#1)
    (k : Nat) (s : EState) (l : List Req) (h : runP a r0 k = some (s, l)) :
    ∃ c, Arch.Agree (M.arch (onPort M rdy q r0 r c).1) s.arch ∧ (onPort M rdy q r0 r c).2.asked = l
      ∧ (onPort M rdy q r0 r c).2.r.mode = LOOK ∧ (onPort M rdy q r0 r c).2.r.t = 0#2 := by
  obtain ⟨rdy', H, same, go⟩ := ready_again hr
  have ha' : ∀ n, (onPort M rdy' q r0 r n).2.r.go (rdy' n) → q n = a (onPort M rdy' q r0 r n).2.log.length := fun n g => by
    rw [same n] at g ⊢; exact ha n (go n g)
  obtain ⟨c, t, ⟨n, L, g, rfl⟩, a1, a2, -, a4, a5⟩ := all_instructionsP (rdy := rdy') (a := a) H r0 r hr0 k s l h
  have I : r.Inv := fun g => absurd (hr0.2.2.symm.trans g) (by decide)
  obtain ⟨e, -, e2, -⟩ := port_is_wired ha' hr0.2.1 I L.length
  obtain ⟨-, -, e3⟩ := goes_on_machine hM g
  rw [e3] at e2
  rw [e2] at a1 a2 a5
  have A := goes_arch hM g
  rw [← e, a4.1] at A
  refine ⟨4 * L.length, ?_⟩
  rw [← same (4 * L.length)]
  exact ⟨A, a5, a2, a1⟩

#audit_axioms port_runs one_instructionP back_ends fetch_ends peek_store peek_value put_ends

end SaltWorks.Silicon.Refine.Low.Port
