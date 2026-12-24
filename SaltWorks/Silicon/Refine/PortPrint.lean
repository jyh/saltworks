/-
Copyright (c) 2026 Jason Hickey. All rights reserved.
Released under Apache 2.0 license as described in the file LICENSE.
Authors: Jason Hickey, Claude
-/
import SaltWorks.Silicon.Refine.HostPort
import SaltWorks.Tactic.AuditAxioms

/-!
# The design with a request and an answer line, printed as flat Verilog, for a SAT run against `rv32i_port.v`

The wires of `HostPort.lean`'s design stand as expressions of a small language with a meaning (`Hx.eval`). `prints`: what the expressions
mean is what `HostPort.lean` says, for every state and every input. A printer makes a wire of each node, as a small syntax tree of Verilog
(`Ex`, `Decl`), and one function makes the text of the tree. ⭐ `printed_design`: for every state and every input the equations of the printed
wires have a solution, and in every solution the outputs hold what `HostPort.lean` says. The printed module is compared by SAT with the Verilog
text, its registers cut open.

**Trusted, and small:**
* Verilog's rules for the width and the sign of an expression, as they are written here (`Ex.size`, `Ex.sgn`, `Ex.ev`, `Decl.val`;
  IEEE 1364-2005, 5.4 and 5.5), and the text that `Ex.text` makes of one. `Formal/host_link/rules.py` compares both on random
  expressions with Icarus, and with what yosys reads.
* The text that `module` puts round them: the ports, a line for each wire, the outputs, and `Sg.name`, which says what each signal of the design
  is called in Verilog. No theorem speaks of it, and `rules.py` writes a module of its own; only the SAT run reads it.
* That the names in the text are distinct: `Formal/host_link/link.py` reads that in the text and refuses it else. (yosys would not.)
* The SAT run.

No value here is `x` or `z`: nothing is divided, and no slice leaves its wire (`Hx.ok`).
-/

namespace SaltWorks.Silicon.Refine.Low.Port.Print
open SaltWorks.Silicon.Refine
open SaltWorks.Silicon.Refine.Low.Design (LOOK AGAIN BACK GIVE DATA PUT PUTV POKE POKEV LAST PK1 PK1A PK1B PK2 PK2A PK2B WORD RESULT DONE
  Mine Shift Store loadOf sraOf immOf lanesOf bitsOf)
open SaltWorks.Silicon.Refine.Low.Port

/-- The registers, and what comes in: the chip's pins, `mem_ready` and `mem_rdata`. -/
inductive Sg : Nat → Type where
  | mode : Sg 4 | t : Sg 2 | job : Sg 2 | req : Sg 1 | we : Sg 4 | fetch : Sg 1 | a0 : Sg 8 | a1 : Sg 8 | a2 : Sg 8 | x : Sg 32
  | d : Sg 32 | uo : Sg 8 | uio : Sg 2 | rdy : Sg 1 | q : Sg 32

structure Env where
  r   : Regs
  uo  : BitVec 8
  uio : BitVec 2
  rdy : BitVec 1
  q   : W

def Sg.eval (e : Env) : Sg k → BitVec k
  | .mode => e.r.mode | .t => e.r.t | .job => e.r.job | .req => e.r.req | .we => e.r.we | .fetch => e.r.fetch | .a0 => e.r.a0
  | .a1 => e.r.a1 | .a2 => e.r.a2 | .x => e.r.x | .d => e.r.d | .uo => e.uo | .uio => e.uio | .rdy => e.rdy | .q => e.q

inductive Hx : Nat → Type where
  | lit  {k} (v : BitVec k) : Hx k
  | sg   {k} (s : Sg k) : Hx k
  | add  {k} (a b : Hx k) : Hx k
  | eq   {k} (a b : Hx k) : Hx 1
  | and  (a b : Hx 1) : Hx 1
  | or   (a b : Hx 1) : Hx 1
  | not  (a : Hx 1) : Hx 1
  | mux  {k} (c : Hx 1) (a b : Hx k) : Hx k
  | ext  {k} (a : Hx k) (lo len : Nat) : Hx len
  | cat  {m k} (a : Hx m) (b : Hx k) : Hx (m + k)
  | zext {m} (a : Hx m) (k : Nat) : Hx k
  | sext {m} (a : Hx m) (k : Nat) : Hx k
  | sra  (a : Hx 32) (b : Hx 5) : Hx 32
  | one  (b : Hx 2) : Hx 4

def Hx.eval (e : Env) : Hx k → BitVec k
  | .lit v => v
  | .sg s => s.eval e
  | .add a b => a.eval e + b.eval e
  | .eq a b => if a.eval e = b.eval e then 1#1 else 0#1
  | .and a b => a.eval e &&& b.eval e
  | .or a b => a.eval e ||| b.eval e
  | .not a => ~~~ a.eval e
  | .mux c a b => if c.eval e = 1#1 then a.eval e else b.eval e
  | .ext a lo len => (a.eval e).extractLsb' lo len
  | .cat a b => a.eval e ++ b.eval e
  | .zext a k => (a.eval e).setWidth k
  | .sext a k => (a.eval e).signExtend k
  | .sra a b => (a.eval e).sshiftRight (b.eval e).toNat
  | .one b => 1#4 <<< (b.eval e).toNat

/-! ## The wires -/

abbrev is (s : Sg k) (v : BitVec k) : Hx 1 := .eq (.sg s) (.lit v)
abbrev bits (s : Sg k) (lo len : Nat) (v : BitVec len) : Hx 1 := .eq (.ext (.sg s) lo len) (.lit v)

/-- `own`: of the word that stands in `d`. -/
def mine : Hx 1 :=
  .or (.and (bits .d 0 7 0x03#7) (.and (.not (bits .d 12 2 3#2)) (.not (bits .d 12 3 6#3))))
    (.or (.and (bits .d 0 7 0x23#7) (bits .d 13 2 0#2))
      (.and (.or (bits .d 0 7 0x13#7) (bits .d 0 7 0x33#7)) (.and (bits .d 12 3 5#3) (bits .d 25 7 0x20#7))))
def shift : Hx 1 := bits .d 4 1 1#1
def store : Hx 1 := .and (bits .d 5 1 1#1) (.not shift)
def half : Hx 16 := .mux (bits .x 1 1 1#1) (.ext (.sg .q) 16 16) (.ext (.sg .q) 0 16)
def byt : Hx 8 := .mux (bits .x 0 1 1#1) (.ext half 8 8) (.ext half 0 8)
def load : Hx 32 :=
  .mux (bits .d 13 1 1#1) (.sg .q)
    (.mux (bits .d 12 1 1#1) (.mux (bits .d 14 1 1#1) (.zext half 32) (.sext half 32))
      (.mux (bits .d 14 1 1#1) (.zext byt 32) (.sext byt 32)))
def sra : Hx 32 := .sra (.sg .x) (.mux (bits .d 5 1 1#1) (.ext (.sg .a0) 0 5) (.ext (.sg .d) 20 5))
def imm : Hx 32 := .sext (.cat (.ext (.sg .d) 25 7) (.mux store (.ext (.sg .d) 7 5) (.ext (.sg .d) 20 5))) 32
/-- The whole loop, in clock 3: `{uo, a2, a1, a0}`. -/
def loop : Hx 32 := .cat (.cat (.cat (.sg .uo) (.sg .a2)) (.sg .a1)) (.sg .a0)

/-! The conditions of the clock edge, by their names in `Regs.edge`. -/

def go : Hx 1 := .and (is .req 1#1) (is .rdy 1#1)
def look : Hx 1 := .and (is .t 3#2) (.and (is .mode LOOK) (.not (is .req 1#1)))
def data : Hx 1 := .and (is .t 3#2) (is .mode DATA)
def part : Hx 1 := .and (is .t 3#2) (.and (is .mode PK2B) store)
def aim : Hx 1 := .and (is .t 0#2) (is .mode PK2)

def lwOf (r : Hx 5) : Hx 32 := .cat (.cat (.cat (.lit 0#17) (.lit 2#3)) r) (.lit 3#7)
def swOfX (r : Hx 5) : Hx 32 := .cat (.cat (.cat (.cat (.cat (.lit 0#7) r) (.lit 0#5)) (.lit 2#3)) (.lit 0#5)) (.lit 0x23#7)
def word : Hx 32 :=
  .mux (is .mode BACK) (.lit back4) <| .mux (is .mode LAST) (.lit back12) <| .mux (is .mode GIVE) (.sg .d) <|
  .mux (is .mode PUT) (lwOf (.lit 0#5)) <| .mux (is .mode PUTV) (.sg .x) <| .mux (is .mode POKE) (lwOf (.ext (.sg .d) 7 5)) <|
  .mux (is .mode PK1) (swOfX (.ext (.sg .d) 15 5)) <| .mux (is .mode PK2) (swOfX (.ext (.sg .d) 20 5)) (.lit nop)
def ui : Hx 8 :=
  .mux (is .t 0#2) (.ext word 0 8) <| .mux (is .t 1#2) (.ext word 8 8) <| .mux (is .t 2#2) (.ext word 16 8) (.ext word 24 8)
def atLook : Hx 1 := .and (is .mode LOOK) (is .t 0#2)

/-! The port, out of reset. -/

def valid : Hx 1 := .sg .req
def instr : Hx 1 := is .job WORD
def addr : Hx 32 := .cat (.ext (.sg .x) 2 30) (.lit 0#2)
def wdata : Hx 32 := .sg .d
def wstrb : Hx 4 := .sg .we

/-! The registers' next values. -/

def nMode : Hx 4 :=
  .mux (is .t 3#2)
    (.mux (is .mode LOOK) (.mux (is .req 1#1) (.lit BACK) (.mux (is .fetch 1#1) (.lit BACK) (.lit DATA))) <|
     .mux (is .mode AGAIN) (.lit BACK) <|
     .mux (is .mode BACK)
       (.mux (is .req 1#1) (.lit AGAIN)
         (.mux (is .job WORD) (.mux mine (.lit PK1) (.lit GIVE)) (.mux (is .job RESULT) (.lit PUT) (.lit LOOK)))) <|
     .mux (.or (is .mode GIVE) (.or (is .mode LAST) (is .mode DATA))) (.lit LOOK) <|
     .mux (is .mode PK2B) (.mux store (.lit BACK) (.mux (is .req 1#1) (.lit AGAIN) (.lit PUT)))
       (.add (.sg .mode) (.lit 1#4)))
    (.sg .mode)
def nT : Hx 2 := .add (.sg .t) (.lit 1#2)
def nJob : Hx 2 := .mux look (.lit WORD) (.mux (.or data part) (.lit DONE) (.mux aim (.lit RESULT) (.sg .job)))
def nReq : Hx 1 :=
  .mux look (.sg .fetch) (.mux (.or data (.or part (.and aim (.and (.not shift) (.not store))))) (.lit 1#1) (.mux go (.lit 0#1) (.sg .req)))
def nWe : Hx 4 :=
  .mux (.or look aim) (.lit 0#4) <| .mux data (.lit 15#4) <|
  .mux part (.mux (bits .d 12 1 1#1) (.mux (bits .x 1 1 1#1) (.lit 12#4) (.lit 3#4)) (.one (.ext (.sg .x) 0 2))) (.sg .we)
def nFetch : Hx 1 := .mux (is .t 0#2) (.mux (is .uio 1#2) (.lit 1#1) (.lit 0#1)) (.sg .fetch)
def nA0 : Hx 8 := .mux (is .t 0#2) (.sg .uo) (.sg .a0)
def nA1 : Hx 8 := .mux (is .t 1#2) (.sg .uo) (.sg .a1)
def nA2 : Hx 8 := .mux (is .t 2#2) (.sg .uo) (.sg .a2)
def nX : Hx 32 :=
  .mux (.or look (.and (is .t 3#2) (is .mode PK1B))) loop <|
  .mux (.and (is .t 3#2) (.and (is .mode PK2B) shift)) sra <|
  .mux (.and aim (.not shift)) (.add (.sg .x) imm) <|
  .mux (.and go (is .job RESULT)) load (.sg .x)
def nD : Hx 32 :=
  .mux data loop <|
  .mux part (.mux (bits .d 12 1 1#1) (.cat (.cat (.cat (.sg .a1) (.sg .a0)) (.sg .a1)) (.sg .a0))
      (.cat (.cat (.cat (.sg .a0) (.sg .a0)) (.sg .a0)) (.sg .a0))) <|
  .mux (.and go (is .job WORD)) (.sg .q) (.sg .d)

/-! ## They mean the design -/

theorem bit_if (p : Prop) [Decidable p] : ((if p then 1#1 else 0#1) = 1#1) ↔ p := by by_cases h : p <;> simp [h]
theorem bit_and : ∀ a b : BitVec 1, (a &&& b = 1#1) ↔ (a = 1#1 ∧ b = 1#1) := by decide
theorem bit_or : ∀ a b : BitVec 1, (a ||| b = 1#1) ↔ (a = 1#1 ∨ b = 1#1) := by decide
theorem bit_not : ∀ a : BitVec 1, (~~~a = 1#1) ↔ ¬ a = 1#1 := by decide

theorem byte_if (v : W) (p : BitVec 2) : Sof.byteAt v p = if p = 0#2 then v.extractLsb' 0 8 else if p = 1#2 then v.extractLsb' 8 8
    else if p = 2#2 then v.extractLsb' 16 8 else v.extractLsb' 24 8 := by
  rcases Host.four p with rfl | rfl | rfl | rfl <;> rfl

/-- ⭐ **THE EXPRESSIONS THAT ARE PRINTED MEAN `HostPort.lean`'s DESIGN**: the next value of each register, what stands on the port, and the
pins, for every state and every input. What `mem_wdata` is in a read, `HostPort.lean` leaves open. -/
theorem prints (e : Env) :
    (⟨nMode.eval e, nT.eval e, nJob.eval e, nReq.eval e, nWe.eval e, nFetch.eval e, nA0.eval e, nA1.eval e, nA2.eval e, nX.eval e, nD.eval e⟩ : Regs)
      = e.r.edge e.uo e.uio e.rdy e.q
  ∧ ui.eval e = e.r.ui ∧ valid.eval e = e.r.req
  ∧ (instr.eval e = 1#1 ↔ e.r.asks.instr = true) ∧ addr.eval e = e.r.asks.adr ++ 0#2 ∧ wstrb.eval e = e.r.asks.we
  ∧ (¬ e.r.asks.we = 0#4 → wdata.eval e = e.r.asks.wd)
  ∧ (atLook.eval e = 1#1 ↔ e.r.mode = LOOK ∧ e.r.t = 0#2) := by
  obtain ⟨⟨mode, t, job, req, we, fetch, a0, a1, a2, x, d⟩, uo, uio, rdy, q⟩ := e
  refine ⟨?_, ?_, rfl, ?_, rfl, rfl, ?_, ?_⟩
  · unfold Regs.edge
    congr 1 <;>
      simp only [nMode, nT, nJob, nReq, nWe, nFetch, nA0, nA1, nA2, nX, nD, go, look, data, part, aim, mine, shift, store, half, byt, load,
        sra, imm, loop, Hx.eval, Sg.eval, bit_if, bit_and, bit_or, bit_not, Regs.nextMode, Regs.go, loadOf, sraOf, immOf, lanesOf, bitsOf]
  · simp only [ui, word, lwOf, swOfX, Hx.eval, Sg.eval, bit_if, Regs.ui, byte_if, Regs.word]
    rfl
  · simp only [instr, Hx.eval, Sg.eval, bit_if, Regs.asks, decide_eq_true_eq]
  · intro h
    exact (if_neg h).symm
  · simp only [atLook, Hx.eval, Sg.eval, bit_if, bit_and]

/-! ## Verilog: the expressions that are printed, and what the standard says they mean -/

/-- A name in the printed module: a signal that comes in, or a wire by its number. -/
inductive Ref where
  | sg {k : Nat} (s : Sg k)
  | n (i : Nat)

inductive Ex where
  | num (w v : Nat)
  | ref (r : Ref)
  | slice (r : Ref) (hi lo : Nat)
  | bit (r : Ref) (i : Nat)
  | add (a b : Ex) | eq (a b : Ex) | and (a b : Ex) | or (a b : Ex) | not (a : Ex)
  | cond (c a b : Ex)
  | cat (a b : Ex) | rep (n : Nat) (a : Ex)
  | signed (a : Ex) | shl (a b : Ex) | ashr (a b : Ex)

/-- A value with its width. -/
abbrev Val := (k : Nat) × BitVec k

def Val.widen (v : Val) (S : Bool) (w : Nat) : BitVec w := if S then v.2.signExtend w else v.2.setWidth w
def Val.bits (v : Val) (hi lo : Nat) : Val := ⟨hi + 1 - lo, v.2.extractLsb' lo (hi + 1 - lo)⟩
def Val.cat (u v : Val) : Val := ⟨u.1 + v.1, u.2 ++ v.2⟩
def Val.rep (n : Nat) (v : Val) : Val := ⟨v.1 * n, v.2.replicate n⟩

/-- What each name holds. -/
abbrev Rho := Ref → Val

/-- The width that an expression has by itself. -/
def Ex.size (ρ : Rho) : Ex → Nat
  | .num w _ => w
  | .ref r => (ρ r).1
  | .slice _ hi lo => hi + 1 - lo
  | .bit _ _ => 1
  | .add a b => max (a.size ρ) (b.size ρ)
  | .and a b => max (a.size ρ) (b.size ρ)
  | .or a b => max (a.size ρ) (b.size ρ)
  | .cond _ a b => max (a.size ρ) (b.size ρ)
  | .eq _ _ => 1
  | .not a => a.size ρ
  | .signed a => a.size ρ
  | .shl a _ => a.size ρ
  | .ashr a _ => a.size ρ
  | .cat a b => a.size ρ + b.size ρ
  | .rep n a => a.size ρ * n

/-- Whether an expression is signed. -/
def Ex.sgn : Ex → Bool
  | .signed _ => true
  | .add a b => a.sgn && b.sgn
  | .and a b => a.sgn && b.sgn
  | .or a b => a.sgn && b.sgn
  | .cond _ a b => a.sgn && b.sgn
  | .not a => a.sgn
  | .shl a _ => a.sgn
  | .ashr a _ => a.sgn
  | _ => false

/-- The value in a context of `w` bits, signed or not: the context goes down through the operators to the operands, and each operand is
widened there. A comparison, a condition, a part of `{…}`, the operand of `$signed` and a shift's distance stand for themselves. -/
def Ex.ev (ρ : Rho) : Ex → (S : Bool) → (w : Nat) → BitVec w
  | .num w v, S, W => Val.widen ⟨w, BitVec.ofNat w v⟩ S W
  | .ref r, S, W => (ρ r).widen S W
  | .slice r hi lo, S, W => ((ρ r).bits hi lo).widen S W
  | .bit r i, S, W => Val.widen ⟨1, (ρ r).2.extractLsb' i 1⟩ S W
  | .add a b, S, W => a.ev ρ S W + b.ev ρ S W
  | .and a b, S, W => a.ev ρ S W &&& b.ev ρ S W
  | .or a b, S, W => a.ev ρ S W ||| b.ev ρ S W
  | .not a, S, W => ~~~ a.ev ρ S W
  | .cond c a b, S, W => if (c.ev ρ c.sgn (c.size ρ)).toNat = 0 then b.ev ρ S W else a.ev ρ S W
  | .eq a b, S, W =>
      let w := max (a.size ρ) (b.size ρ)
      let s := a.sgn && b.sgn
      Val.widen ⟨1, if a.ev ρ s w = b.ev ρ s w then 1#1 else 0#1⟩ S W
  | .cat a b, S, W => (Val.cat ⟨_, a.ev ρ a.sgn (a.size ρ)⟩ ⟨_, b.ev ρ b.sgn (b.size ρ)⟩).widen S W
  | .rep n a, S, W => (Val.rep n ⟨_, a.ev ρ a.sgn (a.size ρ)⟩).widen S W
  | .signed a, S, W => Val.widen ⟨_, a.ev ρ a.sgn (a.size ρ)⟩ S W
  | .shl a b, S, W => a.ev ρ S W <<< (b.ev ρ b.sgn (b.size ρ)).toNat
  | .ashr a b, S, W =>
      let n := (b.ev ρ b.sgn (b.size ρ)).toNat
      if S then (a.ev ρ S W).sshiftRight n else a.ev ρ S W >>> n

/-- `wire [hi:0] n = x;` -/
structure Decl where
  hi : Nat
  x : Ex

/-- What the wire of a declaration holds: the wider of the two sides is the context, the right side alone says whether it is signed. -/
def Decl.val (ρ : Rho) (d : Decl) : Val := ⟨d.hi + 1, (d.x.ev ρ d.x.sgn (max (d.hi + 1) (d.x.size ρ))).setWidth (d.hi + 1)⟩

/-- `ρ` solves the equations of the module. -/
def Sat (ρ : Rho) (s : List Decl) : Prop := ∀ i d, s[i]? = some d → ρ (.n i) = d.val ρ

/-! ## The printer: a wire for each node -/

def fresh (k : Nat) (x : Ex) (s : List Decl) : Ref × List Decl := (.n s.length, s ++ [⟨k - 1, x⟩])

/-- One node, one wire; it gives back the wire's name. -/
def Hx.pr : {k : Nat} → Hx k → List Decl → Ref × List Decl
  | k, .lit v, s => fresh k (.num k v.toNat) s
  | _, .sg g, s => (.sg g, s)
  | k, .add a b, s => let p := a.pr s; let q := b.pr p.2; fresh k (.add (.ref p.1) (.ref q.1)) q.2
  | _, .eq a b, s => let p := a.pr s; let q := b.pr p.2; fresh 1 (.eq (.ref p.1) (.ref q.1)) q.2
  | _, .and a b, s => let p := a.pr s; let q := b.pr p.2; fresh 1 (.and (.ref p.1) (.ref q.1)) q.2
  | _, .or a b, s => let p := a.pr s; let q := b.pr p.2; fresh 1 (.or (.ref p.1) (.ref q.1)) q.2
  | _, .not a, s => let p := a.pr s; fresh 1 (.not (.ref p.1)) p.2
  | k, .mux c a b, s => let o := c.pr s; let p := a.pr o.2; let q := b.pr p.2; fresh k (.cond (.ref o.1) (.ref p.1) (.ref q.1)) q.2
  -- a slice is taken of a wire, and one bit of one bit is the wire
  | _, @Hx.ext k a lo len, s => let p := a.pr s; if k = 1 then p else fresh len (.slice p.1 (lo + len - 1) lo) p.2
  | _, @Hx.cat m k a b, s => let p := a.pr s; let q := b.pr p.2; fresh (m + k) (.cat (.ref p.1) (.ref q.1)) q.2
  | _, @Hx.zext m a k, s => let p := a.pr s; fresh k (.cat (.num (k - m) 0) (.ref p.1)) p.2
  | _, @Hx.sext m a k, s => let p := a.pr s; fresh k (.cat (.rep (k - m) (.bit p.1 (m - 1))) (.ref p.1)) p.2
  | _, .sra a b, s => let p := a.pr s; let q := b.pr p.2; fresh 32 (.ashr (.signed (.ref p.1)) (.ref q.1)) q.2
  | _, .one b, s => let p := b.pr s; fresh 4 (.shl (.num 4 1) (.ref p.1)) p.2

/-- What can be printed: no empty wire, a slice inside its wire, an extension to a greater width. -/
def Hx.ok : {k : Nat} → Hx k → Bool
  | k, .lit _ => 0 < k
  | _, .sg _ => true
  | _, .add a b => a.ok && b.ok
  | _, .eq a b => a.ok && b.ok
  | _, .and a b => a.ok && b.ok
  | _, .or a b => a.ok && b.ok
  | _, .not a => a.ok
  | _, .mux c a b => c.ok && a.ok && b.ok
  | _, @Hx.ext k a lo len => a.ok && 0 < len && lo + len ≤ k
  | _, .cat a b => a.ok && b.ok
  | _, @Hx.zext m a k => a.ok && m < k
  | _, @Hx.sext m a k => a.ok && m < k
  | _, .sra a b => a.ok && b.ok
  | _, .one b => b.ok

theorem Sg.pos (s : Sg k) : 0 < k := by cases s <;> decide

theorem Hx.pos (h : Hx k) (o : h.ok = true) : 0 < k := by
  induction h with
  | sg g => exact g.pos
  | _ => simp_all [Hx.ok] <;> omega

/-! ## The text means the expression -/

/-- What an expression is by itself. -/
def Ex.self (ρ : Rho) (a : Ex) : Val := ⟨a.size ρ, a.ev ρ a.sgn (a.size ρ)⟩
def Val.nat (v : Val) : Nat := v.2.toNat

theorem bits_len (v : BitVec k) {lo len : Nat} (h : 0 < len) : Val.bits ⟨k, v⟩ (lo + len - 1) lo = ⟨len, v.extractLsb' lo len⟩ := by
  have : ∀ n, n = len → (⟨n, v.extractLsb' lo n⟩ : Val) = ⟨len, v.extractLsb' lo len⟩ := by rintro _ rfl; rfl
  exact this _ (by omega)
theorem widen_self (v : Val) (S : Bool) : (⟨v.1, v.widen S v.1⟩ : Val) = v := by cases S <;> simp [Val.widen]
theorem self_ref (ρ : Rho) (r : Ref) : (Ex.ref r).self ρ = ρ r := widen_self (ρ r) false
theorem self_num (ρ : Rho) (w v : Nat) : (Ex.num w v).self ρ = ⟨w, BitVec.ofNat w v⟩ := widen_self ⟨w, BitVec.ofNat w v⟩ false
theorem self_slice (ρ : Rho) (r : Ref) (hi lo : Nat) : (Ex.slice r hi lo).self ρ = (ρ r).bits hi lo := widen_self ((ρ r).bits hi lo) false
theorem self_bit {ρ : Rho} {r : Ref} {v : BitVec k} (h : ρ r = ⟨k, v⟩) (i : Nat) : (Ex.bit r i).self ρ = ⟨1, v.extractLsb' i 1⟩ := by
  have : (Ex.bit r i).self ρ = ⟨1, (ρ r).2.extractLsb' i 1⟩ := widen_self ⟨1, (ρ r).2.extractLsb' i 1⟩ false
  rw [this, h]
theorem self_rep (ρ : Rho) (n : Nat) (a : Ex) : (Ex.rep n a).self ρ = Val.rep n (a.self ρ) := widen_self (Val.rep n (a.self ρ)) false
theorem ev_ref (ρ : Rho) (r : Ref) (S W) : (Ex.ref r).ev ρ S W = (ρ r).widen S W := rfl
theorem ev_cat (ρ : Rho) (a b : Ex) (S W) : (Ex.cat a b).ev ρ S W = (Val.cat (a.self ρ) (b.self ρ)).widen S W := rfl
theorem ev_signed (ρ : Rho) (a : Ex) (S W) : (Ex.signed a).ev ρ S W = (a.self ρ).widen S W := rfl
theorem ev_cond (ρ : Rho) (c a b : Ex) (S W) : (Ex.cond c a b).ev ρ S W = if (c.self ρ).nat = 0 then b.ev ρ S W else a.ev ρ S W := rfl
theorem ev_shl (ρ : Rho) (a b : Ex) (S W) : (Ex.shl a b).ev ρ S W = a.ev ρ S W <<< (b.self ρ).nat := rfl
theorem ev_ashr (ρ : Rho) (a b : Ex) (S W) :
    (Ex.ashr a b).ev ρ S W = if S then (a.ev ρ S W).sshiftRight (b.self ρ).nat else a.ev ρ S W >>> (b.self ρ).nat := rfl
/-- A comparison of two wires of one width. -/
theorem ev_eq {ρ : Rho} {x y : Ref} {k : Nat} {u v : BitVec k} (hx : ρ x = ⟨k, u⟩) (hy : ρ y = ⟨k, v⟩) (S W) :
    (Ex.eq (.ref x) (.ref y)).ev ρ S W = Val.widen ⟨1, if u = v then 1#1 else 0#1⟩ S W := by
  have h : ∀ (a b : Val), a = ⟨k, u⟩ → b = ⟨k, v⟩ →
      (if a.widen false (max a.1 b.1) = b.widen false (max a.1 b.1) then 1#1 else 0#1) = if u = v then 1#1 else 0#1 := by
    rintro _ _ rfl rfl
    have e : max k k = k := Nat.max_self k
    have : ∀ w, w = k → ((Val.widen ⟨k, u⟩ false w = Val.widen ⟨k, v⟩ false w) ↔ u = v) := by rintro _ rfl; simp [Val.widen]
    simp only [this _ e]
  exact congrArg (fun z => Val.widen ⟨1, z⟩ S W) (h _ _ hx hy)

theorem Sat.left {ρ : Rho} {s t : List Decl} (h : Sat ρ (s ++ t)) : Sat ρ s := by
  intro i d hd
  apply h i d
  have hi : i < s.length := by
    rcases Nat.lt_or_ge i s.length with hi | hi
    · exact hi
    · simp [List.getElem?_eq_none hi] at hd
  rw [List.getElem?_append_left hi, hd]

theorem grows {s u : List Decl} (h : ∃ t, u = s ++ t) (k : Nat) (x : Ex) : ∃ t, (fresh k x u).2 = s ++ t := by
  obtain ⟨t, rfl⟩ := h
  exact ⟨t ++ [(⟨k - 1, x⟩ : Decl)], List.append_assoc s t _⟩

theorem grows_trans {s u v : List Decl} (h : ∃ t, u = s ++ t) (h' : ∃ t, v = u ++ t) : ∃ t, v = s ++ t := by
  obtain ⟨t, rfl⟩ := h
  obtain ⟨t', rfl⟩ := h'
  exact ⟨t ++ t', List.append_assoc ..⟩

theorem Hx.pr_grows (h : Hx k) : ∀ s : List Decl, ∃ t, (h.pr s).2 = s ++ t := by
  induction h with
  | lit v => intro s; exact ⟨_, rfl⟩
  | sg g => intro s; exact ⟨[], (List.append_nil s).symm⟩
  | add a b iha ihb | eq a b iha ihb | and a b iha ihb | or a b iha ihb | cat a b iha ihb | sra a b iha ihb =>
    intro s; exact grows (grows_trans (iha s) (ihb _)) _ _
  | mux c a b ihc iha ihb => intro s; exact grows (grows_trans (grows_trans (ihc s) (iha _)) (ihb _)) _ _
  | not a iha | zext a k iha | sext a k iha | one a iha => intro s; exact grows (iha s) _ _
  | ext a lo len iha =>
    intro s
    simp only [Hx.pr]
    split
    · exact iha s
    · exact grows (iha s) _ _

/-- A solution gives the last wire the value of its right side, in the context `W`. -/
theorem fresh_val {ρ : Rho} {k : Nat} {x : Ex} {s : List Decl} (sat : Sat ρ (fresh k x s).2) (hk : 0 < k) (W : Nat)
    (hW : max k (x.size ρ) = W) : ρ (fresh k x s).1 = ⟨k, (x.ev ρ x.sgn W).setWidth k⟩ := by
  obtain ⟨m, rfl⟩ : ∃ m, k = m + 1 := ⟨k - 1, by omega⟩
  subst hW
  exact sat s.length ⟨m, x⟩ (by simp [fresh])

theorem sat_before {ρ : Rho} (h : Hx k) {s : List Decl} (sat : Sat ρ (h.pr s).2) : Sat ρ s := by
  obtain ⟨t, ht⟩ := h.pr_grows s
  exact Sat.left (ht ▸ sat)

theorem bit_nat (v : BitVec 1) : v.toNat = 0 ↔ ¬ v = 1#1 := by revert v; decide

/-- ⭐ **WHAT IS PRINTED MEANS THE EXPRESSION**, for every expression that can be printed and every input: whatever values solve the
equations of the printed wires, the wire that `pr` names holds `h.eval e`. -/
theorem Hx.pr_sound (e : Env) (ρ : Rho) (hin : ∀ {k} (g : Sg k), ρ (.sg g) = ⟨k, g.eval e⟩) (h : Hx k) :
    h.ok = true → ∀ s : List Decl, Sat ρ (h.pr s).2 → ρ (h.pr s).1 = ⟨k, h.eval e⟩ := by
  induction h with
  | sg g => intro _ s _; exact hin g
  | @lit k v =>
    intro o s sat
    rw [Hx.pr, fresh_val sat (Hx.pos _ o) k (by simp [Ex.size])]
    simp [Ex.ev, Ex.sgn, Val.widen, Hx.eval]
  | @add k a b iha ihb =>
    intro o s sat
    have hk := Hx.pos _ o
    simp only [Hx.ok, Bool.and_eq_true] at o
    have hb := ihb o.2 _ (Sat.left sat)
    have ha := iha o.1 _ (sat_before b (Sat.left sat))
    rw [Hx.pr, fresh_val sat hk k (by simp only [Ex.size, ha, hb, Nat.max_self])]
    simp only [Ex.ev, Ex.sgn, ha, hb]
    simp [Val.widen, Hx.eval]
  | and a b iha ihb | or a b iha ihb =>
    intro o s sat
    simp only [Hx.ok, Bool.and_eq_true] at o
    have hb := ihb o.2 _ (Sat.left sat)
    have ha := iha o.1 _ (sat_before b (Sat.left sat))
    rw [Hx.pr, fresh_val sat (by decide) 1 (by simp only [Ex.size, ha, hb, Nat.max_self])]
    simp only [Ex.ev, Ex.sgn, ha, hb]
    simp [Val.widen, Hx.eval]
  | @eq k a b iha ihb =>
    intro o s sat
    simp only [Hx.ok, Bool.and_eq_true] at o
    have hb := ihb o.2 _ (Sat.left sat)
    have ha := iha o.1 _ (sat_before b (Sat.left sat))
    rw [Hx.pr, fresh_val sat (by decide) 1 rfl, ev_eq ha hb]
    simp [Ex.sgn, Val.widen, Hx.eval]
  | not a iha =>
    intro o s sat
    have ha := iha o _ (Sat.left sat)
    rw [Hx.pr, fresh_val sat (by decide) 1 (by simp only [Ex.size, ha, Nat.max_self])]
    simp only [Ex.ev, Ex.sgn, ha]
    simp [Val.widen, Hx.eval]
  | @mux k c a b ihc iha ihb =>
    intro o s sat
    have hk := Hx.pos _ o
    simp only [Hx.ok, Bool.and_eq_true] at o
    have hb := ihb o.2 _ (Sat.left sat)
    have ha := iha o.1.2 _ (sat_before b (Sat.left sat))
    have hc := ihc o.1.1 _ (sat_before a (sat_before b (Sat.left sat)))
    rw [Hx.pr, fresh_val sat hk k (by simp only [Ex.size, ha, hb, Nat.max_self]), ev_cond]
    simp only [self_ref, ev_ref, Ex.sgn, ha, hb, hc]
    simp only [Val.nat, bit_nat, ite_not, Hx.eval]
    split <;> simp [Val.widen]
  | @ext k a lo len iha =>
    intro o s sat
    simp only [Hx.ok, Bool.and_eq_true, decide_eq_true_eq] at o
    simp only [Hx.pr] at sat ⊢
    split at sat
    · rename_i h1
      subst h1
      obtain ⟨rfl, rfl⟩ : lo = 0 ∧ len = 1 := by omega
      rw [if_pos rfl, iha o.1.1 _ sat]
      simp [Hx.eval]
    · rename_i h1
      have ha := iha o.1.1 _ (Sat.left sat)
      rw [if_neg h1, fresh_val sat o.1.2 len (by simp only [Ex.size]; omega)]
      simp only [Ex.ev, Ex.sgn, ha, bits_len _ o.1.2]
      simp [Val.widen, Hx.eval]
  | @cat m k a b iha ihb =>
    intro o s sat
    have hk := Hx.pos _ o
    simp only [Hx.ok, Bool.and_eq_true] at o
    have hb := ihb o.2 _ (Sat.left sat)
    have ha := iha o.1 _ (sat_before b (Sat.left sat))
    rw [Hx.pr, fresh_val sat hk (m + k) (by simp only [Ex.size, ha, hb, Nat.max_self]), ev_cat]
    simp only [self_ref, Ex.sgn, ha, hb]
    simp [Val.widen, Val.cat, Hx.eval]
  | @zext m a k iha =>
    intro o s sat
    simp only [Hx.ok, Bool.and_eq_true, decide_eq_true_eq] at o
    have ha := iha o.1 _ (Sat.left sat)
    have hw : k - m + m = k := by omega
    rw [Hx.pr, fresh_val sat (by omega) k (by simp only [Ex.size, ha]; omega), ev_cat]
    simp only [self_ref, self_num, Ex.sgn, ha]
    simp only [Val.widen, Val.cat, Hx.eval]
    congr 1
    apply BitVec.eq_of_getLsbD_eq
    intro i hi
    simp only [Bool.false_eq_true, ite_false, BitVec.getLsbD_setWidth, BitVec.getLsbD_append, BitVec.getLsbD_ofNat, Nat.zero_testBit,
      Bool.and_false]
    by_cases h : i < m
    · simp [h]
    · simp [h, BitVec.getLsbD_of_ge _ _ (Nat.le_of_not_lt h)]
  | @sext m a k iha =>
    intro o s sat
    have hm := Hx.pos a (by simp only [Hx.ok, Bool.and_eq_true] at o; exact o.1)
    simp only [Hx.ok, Bool.and_eq_true, decide_eq_true_eq] at o
    have ha := iha o.1 _ (Sat.left sat)
    rw [Hx.pr, fresh_val sat (by omega) k (by simp only [Ex.size, ha]; omega), ev_cat]
    simp only [self_ref, self_rep, self_bit ha, Ex.sgn, ha]
    simp only [Val.widen, Val.cat, Val.rep, Hx.eval]
    congr 1
    apply BitVec.eq_of_getLsbD_eq
    intro i hi
    simp only [Bool.false_eq_true, ite_false, BitVec.getLsbD_setWidth, BitVec.getLsbD_append, BitVec.getLsbD_replicate, BitVec.getLsbD_signExtend,
      BitVec.getLsbD_extractLsb', BitVec.msb_eq_getLsbD_last, Nat.mod_one, hi, decide_true, Bool.true_and]
    by_cases h : i < m
    · simp [h]
    · have : i - m < k - m := by omega
      simp [h, this]
  | sra a b iha ihb =>
    intro o s sat
    simp only [Hx.ok, Bool.and_eq_true] at o
    have hb := ihb o.2 _ (Sat.left sat)
    have ha := iha o.1 _ (sat_before b (Sat.left sat))
    rw [Hx.pr, fresh_val sat (by decide) 32 (by simp only [Ex.size, ha, Nat.max_self]), ev_ashr, ev_signed]
    simp only [self_ref, Ex.sgn, ha, hb]
    simp [Val.widen, Val.nat, Hx.eval]
  | one b ihb =>
    intro o s sat
    have hb := ihb o _ (Sat.left sat)
    rw [Hx.pr, fresh_val sat (by decide) 4 rfl, ev_shl]
    simp only [self_ref, Ex.sgn, hb]
    simp [Ex.ev, Val.widen, Val.nat, Hx.eval]

def Sg.name : Sg k → String
  | .mode => "s_mode" | .t => "s_t" | .job => "s_job" | .req => "s_req" | .we => "s_we" | .fetch => "s_fetch" | .a0 => "s_a0"
  | .a1 => "s_a1" | .a2 => "s_a2" | .x => "s_x" | .d => "s_d" | .uo => "uo" | .uio => "uio" | .rdy => "mem_ready" | .q => "mem_rdata"

/-! ## The module -/

/-- The outputs of the printed module, by name. -/
def outs : List (String × (k : Nat) × Hx k) := [("n_mode", ⟨_, nMode⟩), ("n_t", ⟨_, nT⟩), ("n_job", ⟨_, nJob⟩), ("n_req", ⟨_, nReq⟩), ("n_we", ⟨_, nWe⟩),
  ("n_fetch", ⟨_, nFetch⟩), ("n_a0", ⟨_, nA0⟩), ("n_a1", ⟨_, nA1⟩), ("n_a2", ⟨_, nA2⟩), ("n_x", ⟨_, nX⟩), ("n_d", ⟨_, nD⟩), ("ui", ⟨_, ui⟩),
  ("mem_valid", ⟨_, valid⟩), ("mem_instr", ⟨_, instr⟩), ("mem_addr", ⟨_, addr⟩), ("mem_wdata", ⟨_, wdata⟩), ("mem_wstrb", ⟨_, wstrb⟩),
  ("at_look", ⟨_, atLook⟩)]

/-- The outputs one after the other: for each, its name, its width and the wire that it is assigned from; and all the wires. -/
def body : List (String × (k : Nat) × Hx k) → List Decl → List (String × Nat × Ref) × List Decl
  | [], s => ([], s)
  | (nm, ⟨k, h⟩) :: t, s => let p := h.pr s; let q := body t p.2; ((nm, k, p.1) :: q.1, q.2)

theorem body_grows : ∀ (l : List (String × (k : Nat) × Hx k)) (s : List Decl), ∃ t, (body l s).2 = s ++ t
  | [], s => ⟨[], (List.append_nil s).symm⟩
  | (_, ⟨_, h⟩) :: t, s => grows_trans (h.pr_grows s) (body_grows t _)

theorem body_sound (e : Env) (ρ : Rho) (hin : ∀ {k} (g : Sg k), ρ (.sg g) = ⟨k, g.eval e⟩) :
    ∀ (l : List (String × (k : Nat) × Hx k)) (s : List Decl), (∀ o ∈ l, o.2.2.ok = true) → Sat ρ (body l s).2 →
      (body l s).1.map (fun o => (o.1, ρ o.2.2)) = l.map fun o => (o.1, ⟨o.2.1, o.2.2.eval e⟩)
  | [], _, _, _ => rfl
  | (nm, ⟨k, h⟩) :: t, s, ok, sat => by
    have ht := body_sound e ρ hin t (h.pr s).2 (fun o ho => ok o (List.mem_cons_of_mem _ ho)) sat
    obtain ⟨u, hu⟩ := body_grows t (h.pr s).2
    have hs : Sat ρ (h.pr s).2 := Sat.left (hu ▸ sat)
    have hh := h.pr_sound e ρ hin (ok _ (List.mem_cons_self ..)) s hs
    simp only [body, List.map_cons, ht, hh]

theorem outs_ok : ∀ o ∈ outs, o.2.2.ok = true := by decide

/-! ### The equations have a solution: each wire is made from wires before it -/

def Ref.before (n : Nat) : Ref → Bool
  | .sg _ => true
  | .n i => i < n

def Ex.before (n : Nat) : Ex → Bool
  | .num _ _ => true
  | .ref r => r.before n
  | .slice r _ _ => r.before n
  | .bit r _ => r.before n
  | .add a b => a.before n && b.before n
  | .eq a b => a.before n && b.before n
  | .and a b => a.before n && b.before n
  | .or a b => a.before n && b.before n
  | .not a => a.before n
  | .cond c a b => c.before n && a.before n && b.before n
  | .cat a b => a.before n && b.before n
  | .rep _ a => a.before n
  | .signed a => a.before n
  | .shl a b => a.before n && b.before n
  | .ashr a b => a.before n && b.before n

theorem size_same {ρ σ : Rho} {n : Nat} (h : ∀ r : Ref, r.before n = true → ρ r = σ r) (x : Ex) : x.before n = true → x.size ρ = x.size σ := by
  induction x <;> simp_all [Ex.before, Ex.size]

theorem ev_rep (ρ : Rho) (n : Nat) (a : Ex) (S W) : (Ex.rep n a).ev ρ S W = (Val.rep n (a.self ρ)).widen S W := rfl

theorem self_same {ρ σ : Rho} {a : Ex} (hs : a.size ρ = a.size σ) (h : ∀ S W, a.ev ρ S W = a.ev σ S W) : a.self ρ = a.self σ := by
  have : ∀ w w', w = w' → (⟨w, a.ev σ a.sgn w⟩ : Val) = ⟨w', a.ev σ a.sgn w'⟩ := by rintro _ _ rfl; rfl
  simp only [Ex.self, h, this _ _ hs]

theorem ev_same {ρ σ : Rho} {n : Nat} (h : ∀ r : Ref, r.before n = true → ρ r = σ r) (x : Ex) :
    x.before n = true → ∀ S W, x.ev ρ S W = x.ev σ S W := by
  induction x with
  | num => intros; rfl
  | ref r | slice r => intro b S W; simp only [Ex.ev, h r b]
  | bit r i => intro b S W; exact congrArg (fun v : Val => Val.widen ⟨1, v.2.extractLsb' i 1⟩ S W) (h r b)
  | add a b iha ihb | and a b iha ihb | or a b iha ihb =>
    intro o S W; simp only [Ex.before, Bool.and_eq_true] at o; simp only [Ex.ev, iha o.1, ihb o.2]
  | not a iha => intro o S W; simp only [Ex.ev, iha o]
  | signed a iha | rep _ a iha =>
    intro o S W; simp only [ev_signed, ev_rep, self_same (size_same h a o) (iha o)]
  | cat a b iha ihb | shl a b iha ihb | ashr a b iha ihb =>
    intro o S W; simp only [Ex.before, Bool.and_eq_true] at o
    simp only [ev_cat, ev_shl, ev_ashr, iha o.1, self_same (size_same h a o.1) (iha o.1), self_same (size_same h b o.2) (ihb o.2)]
  | eq a b iha ihb =>
    intro o S W; simp only [Ex.before, Bool.and_eq_true] at o
    simp only [Ex.ev, iha o.1, ihb o.2]
    exact congrArg (fun w => Val.widen ⟨1, if a.ev σ (a.sgn && b.sgn) w = b.ev σ (a.sgn && b.sgn) w then 1#1 else 0#1⟩ S W)
      (by rw [size_same h a o.1, size_same h b o.2])
  | cond c a b ihc iha ihb =>
    intro o S W; simp only [Ex.before, Bool.and_eq_true] at o
    simp only [ev_cond, iha o.1.2, ihb o.2, self_same (size_same h c o.1.1) (ihc o.1.1)]

/-- Every wire is made from wires before it. -/
def Ordered (s : List Decl) : Prop := ∀ (i : Nat) (d : Decl), s[i]? = some d → d.x.before i = true

theorem Ref.later {r : Ref} {n m : Nat} (h : r.before n = true) (l : n ≤ m) : r.before m = true := by
  cases r with
  | sg s => rfl
  | n i => simp only [Ref.before, decide_eq_true_eq] at h ⊢; omega

theorem Hx.pr_longer (h : Hx k) (s : List Decl) : s.length ≤ (h.pr s).2.length := by
  obtain ⟨t, ht⟩ := h.pr_grows s
  rw [ht, List.length_append]; omega

theorem fresh_ordered {k : Nat} {x : Ex} {s : List Decl} (o : Ordered s) (hx : x.before s.length = true) :
    Ordered (fresh k x s).2 ∧ (fresh k x s).1.before (fresh k x s).2.length = true := by
  refine ⟨fun i d hd => ?_, by simp [fresh, Ref.before]⟩
  simp only [fresh] at hd
  rcases Nat.lt_trichotomy i s.length with hi | hi | hi
  · exact o i d (by rwa [List.getElem?_append_left hi] at hd)
  · subst hi
    simp only [List.getElem?_append_right (Nat.le_refl _), Nat.sub_self, List.getElem?_cons_zero, Option.some.injEq] at hd
    exact hd ▸ hx
  · rw [List.getElem?_eq_none (by simp only [List.length_append, List.length_singleton]; omega)] at hd
    exact absurd hd (by simp)

theorem Hx.pr_ordered (h : Hx k) : ∀ s : List Decl, Ordered s → Ordered (h.pr s).2 ∧ (h.pr s).1.before (h.pr s).2.length = true := by
  induction h with
  | lit v => intro s o; exact fresh_ordered o rfl
  | sg g => intro s o; exact ⟨o, rfl⟩
  | add a b iha ihb | eq a b iha ihb | and a b iha ihb | or a b iha ihb | cat a b iha ihb | sra a b iha ihb =>
    intro s o
    have ha := iha s o
    have hb := ihb _ ha.1
    exact fresh_ordered hb.1 (by simp only [Ex.before, Ref.later ha.2 (b.pr_longer _), hb.2, Bool.and_self])
  | mux c a b ihc iha ihb =>
    intro s o
    have hc := ihc s o
    have ha := iha _ hc.1
    have hb := ihb _ ha.1
    exact fresh_ordered hb.1 (by simp only [Ex.before, Ref.later hc.2 (Nat.le_trans (a.pr_longer _) (b.pr_longer _)), Ref.later ha.2 (b.pr_longer _),
      hb.2, Bool.and_self])
  | not a iha | zext a k iha | sext a k iha | one a iha =>
    intro s o
    have ha := iha s o
    exact fresh_ordered ha.1 (by simp only [Ex.before, ha.2, Bool.and_self])
  | ext a lo len iha =>
    intro s o
    have ha := iha s o
    simp only [Hx.pr]
    split
    · exact ha
    · exact fresh_ordered ha.1 ha.2

theorem body_ordered : ∀ (l : List (String × (k : Nat) × Hx k)) (s : List Decl), Ordered s → Ordered (body l s).2
  | [], _, o => o
  | (_, ⟨_, h⟩) :: t, s, o => body_ordered t _ (h.pr_ordered s o).1

theorem solvable (e : Env) (s : List Decl) (before : Ordered s) : ∃ ρ : Rho, (∀ {k} (g : Sg k), ρ (.sg g) = ⟨k, g.eval e⟩) ∧ Sat ρ s := by
  suffices H : ∀ n, n ≤ s.length → ∃ ρ : Rho, (∀ {k} (g : Sg k), ρ (.sg g) = ⟨k, g.eval e⟩) ∧ ∀ i d, i < n → s[i]? = some d → ρ (.n i) = d.val ρ by
    obtain ⟨ρ, hin, h⟩ := H s.length (Nat.le_refl _)
    refine ⟨ρ, hin, fun i d hd => h i d ?_ hd⟩
    rcases Nat.lt_or_ge i s.length with hi | hi
    · exact hi
    · simp [List.getElem?_eq_none hi] at hd
  intro n
  induction n with
  | zero =>
    intro _
    exact ⟨fun | .sg g => ⟨_, g.eval e⟩ | .n _ => ⟨0, 0⟩, fun _ => rfl, fun _ _ h => absurd h (Nat.not_lt_zero _)⟩
  | succ n ih =>
    intro hn
    obtain ⟨ρ, hin, h⟩ := ih (Nat.le_of_succ_le hn)
    let σ : Rho := fun | .sg g => ρ (.sg g) | .n i => if i = n then (s[n]'hn).val ρ else ρ (.n i)
    have same : ∀ i, i ≤ n → ∀ r : Ref, r.before i = true → σ r = ρ r := by
      intro i hi r hr
      cases r with
      | sg g => rfl
      | n j => simp only [Ref.before, decide_eq_true_eq] at hr; exact if_neg (by omega)
    have val : ∀ (i : Nat) (d : Decl), i ≤ n → s[i]? = some d → d.val σ = d.val ρ := by
      intro i d hi hd
      have b := before i d hd
      simp only [Decl.val, ev_same (same i hi) d.x b]
      exact congrArg (fun w => (⟨d.hi + 1, (d.x.ev ρ d.x.sgn (max (d.hi + 1) w)).setWidth (d.hi + 1)⟩ : Val)) (size_same (same i hi) d.x b)
    refine ⟨σ, fun g => hin g, fun i d hi hd => ?_⟩
    rw [val i d (by omega) hd]
    by_cases e : i = n
    · subst e
      have : s[i]'hn = d := by simpa [List.getElem?_eq_getElem hn] using hd
      simp [σ, this]
    · have : σ (.n i) = ρ (.n i) := if_neg e
      rw [this]; exact h i d (by omega) hd

/-- ⭐ **THE PRINTED MODULE IS THE DESIGN**: for every state and every input its equations have a solution, and in every solution each output
holds what the expression of its name means. -/
theorem module_sound (e : Env) :
    (∃ ρ : Rho, (∀ {k} (g : Sg k), ρ (.sg g) = ⟨k, g.eval e⟩) ∧ Sat ρ (body outs []).2)
  ∧ ∀ ρ : Rho, (∀ {k} (g : Sg k), ρ (.sg g) = ⟨k, g.eval e⟩) → Sat ρ (body outs []).2 →
      (body outs []).1.map (fun o => (o.1, ρ o.2.2)) = outs.map fun o => (o.1, ⟨o.2.1, o.2.2.eval e⟩) :=
  ⟨solvable e _ (body_ordered outs [] (fun _ _ h => absurd h (by simp))), fun ρ hin sat => body_sound e ρ hin outs [] outs_ok sat⟩

/-! ### The printed module and `HostPort.lean` -/

theorem bit_bool : ∀ (b : BitVec 1) (c : Bool), (b = 1#1 ↔ c = true) → b = BitVec.ofBool c := by decide

theorem bit_prop {p : Prop} [Decidable p] {b : BitVec 1} (h : b = 1#1 ↔ p) : b = if p then 1#1 else 0#1 := by
  by_cases hp : p
  · rw [if_pos hp]; exact h.2 hp
  · rw [if_neg hp]; exact bit_bool b false (by simp [h, hp])

/-- What `HostPort.lean` says of each output of the printed module: the registers after the clock edge, the pins, and the port. `wd` is the word
on `mem_wdata`. -/
def wanted (e : Env) (wd : W) : List (String × Val) :=
  let n := e.r.edge e.uo e.uio e.rdy e.q
  [("n_mode", ⟨4, n.mode⟩), ("n_t", ⟨2, n.t⟩), ("n_job", ⟨2, n.job⟩), ("n_req", ⟨1, n.req⟩), ("n_we", ⟨4, n.we⟩), ("n_fetch", ⟨1, n.fetch⟩),
   ("n_a0", ⟨8, n.a0⟩), ("n_a1", ⟨8, n.a1⟩), ("n_a2", ⟨8, n.a2⟩), ("n_x", ⟨32, n.x⟩), ("n_d", ⟨32, n.d⟩), ("ui", ⟨8, e.r.ui⟩),
   ("mem_valid", ⟨1, e.r.req⟩), ("mem_instr", ⟨1, BitVec.ofBool e.r.asks.instr⟩), ("mem_addr", ⟨32, e.r.asks.adr ++ 0#2⟩),
   ("mem_wdata", ⟨32, wd⟩), ("mem_wstrb", ⟨4, e.r.asks.we⟩), ("at_look", ⟨1, if e.r.mode = LOOK ∧ e.r.t = 0#2 then 1#1 else 0#1⟩)]

/-- ⭐ **THE PRINTED MODULE IS `HostPort.lean`'s DESIGN**: for every state and every input the equations of its wires have a solution, and in
every solution each output holds what `HostPort.lean` says of it. In a read `HostPort.lean` leaves the word on `mem_wdata` open, and so does this. -/
theorem printed_design (e : Env) :
    (∃ ρ : Rho, (∀ {k} (g : Sg k), ρ (.sg g) = ⟨k, g.eval e⟩) ∧ Sat ρ (body outs []).2)
  ∧ ∀ ρ : Rho, (∀ {k} (g : Sg k), ρ (.sg g) = ⟨k, g.eval e⟩) → Sat ρ (body outs []).2 →
      ∃ wd : W, (¬ e.r.asks.we = 0#4 → wd = e.r.asks.wd) ∧ (body outs []).1.map (fun o => (o.1, ρ o.2.2)) = wanted e wd := by
  obtain ⟨hr, hu, _, hi, _, _, hw, hl⟩ := prints e
  refine ⟨(module_sound e).1, fun ρ hin sat => ⟨wdata.eval e, hw, ?_⟩⟩
  rw [(module_sound e).2 ρ hin sat, wanted, ← hr, ← hu, ← bit_bool _ _ hi, ← bit_prop hl]
  rfl

/-! ### Its text -/

def Ref.name : Ref → String
  | .sg s => s.name
  | .n i => s!"n{i}"

/-- The text of an expression; `inner`: it is an operand, and an operator in it stands in parentheses. -/
def Ex.text (inner : Bool) : Ex → String
  | .num w v => s!"{w}'h{String.ofList (Nat.toDigits 16 v)}"
  | .ref r => r.name
  | .slice r hi lo => s!"{r.name}[{hi}:{lo}]"
  | .bit r i => s!"{r.name}[{i}]"
  | .cat a b => s!"\{{a.text false}, {b.text false}}"
  | .rep n a => s!"\{{n}\{{a.text false}}}"
  | .signed a => s!"$signed({a.text false})"
  | .add a b => par s!"{a.text true} + {b.text true}"
  | .eq a b => par s!"{a.text true} == {b.text true}"
  | .and a b => par s!"{a.text true} & {b.text true}"
  | .or a b => par s!"{a.text true} | {b.text true}"
  | .not a => par s!"~{a.text true}"
  | .cond c a b => par s!"{c.text true} ? {a.text true} : {b.text true}"
  | .shl a b => par s!"{a.text true} << {b.text true}"
  | .ashr a b => par s!"{a.text true} >>> {b.text true}"
where par (s : String) : String := if inner then "(" ++ s ++ ")" else s

/-- What comes in, with its width. -/
def ins : List ((k : Nat) × Sg k) := [⟨_, .mode⟩, ⟨_, .t⟩, ⟨_, .job⟩, ⟨_, .req⟩, ⟨_, .we⟩, ⟨_, .fetch⟩, ⟨_, .a0⟩, ⟨_, .a1⟩, ⟨_, .a2⟩, ⟨_, .x⟩, ⟨_, .d⟩,
  ⟨_, .uo⟩, ⟨_, .uio⟩, ⟨_, .rdy⟩, ⟨_, .q⟩]

/-- The design as a combinational module `port_lean`: each register's value is an input `s_…`, its next value an output
`n_…`, beside the outputs of `rv32i_port.v`. -/
def module : String :=
  let b := body outs []
  String.intercalate "\n" (["// GENERATED by PortPrint.lean from the design of HostPort.lean. Do not edit.", "module port_lean("]
    ++ [String.intercalate ",\n" (ins.map (fun p => s!"  input wire [{p.1 - 1}:0] {p.2.name}")
        ++ b.1.map fun o => s!"  output wire [{o.2.1 - 1}:0] {o.1}"), ");"]
    ++ b.2.zipIdx.map (fun p => s!"  wire [{p.1.hi}:0] {(Ref.n p.2).name} = {p.1.x.text false};")
    ++ b.1.map (fun o => s!"  assign {o.1} = {o.2.2.name};") ++ ["endmodule", ""])

#audit_axioms Sg.eval Hx.eval mine shift store half byt load sra imm loop go look data part aim lwOf swOfX word ui atLook
#audit_axioms valid instr addr wdata wstrb nMode nT nJob nReq nWe nFetch nA0 nA1 nA2 nX nD bit_if bit_and bit_or bit_not byte_if prints
#audit_axioms Val.widen Val.bits Val.cat Val.rep Ex.size Ex.sgn Ex.ev Decl.val Sat fresh Hx.pr Hx.ok Sg.pos Hx.pos Ex.self Val.nat bits_len
#audit_axioms widen_self self_ref self_num self_slice self_bit self_rep ev_ref ev_cat ev_signed ev_cond ev_shl ev_ashr ev_eq Sat.left grows
#audit_axioms grows_trans Hx.pr_grows fresh_val sat_before bit_nat Hx.pr_sound Sg.name outs body body_grows body_sound outs_ok Ref.before
#audit_axioms Ex.before size_same ev_rep self_same ev_same Ordered Ref.later Hx.pr_longer fresh_ordered Hx.pr_ordered body_ordered solvable
#audit_axioms module_sound bit_bool bit_prop wanted printed_design Ref.name Ex.text ins module

end SaltWorks.Silicon.Refine.Low.Port.Print
