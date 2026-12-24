/-
Copyright (c) 2026 Jason Hickey. All rights reserved.
Released under Apache 2.0 license as described in the file LICENSE.
Authors: Jason Hickey, Claude
-/
import SaltWorks.Silicon.Refine.HostPort
import SaltWorks.Tactic.AuditAxioms

/-!
# The design with a request and an answer line, printed as flat Verilog, for a SAT run against `rv32i_port.v`

The wires of `HostPort.lean`'s design stand as expressions of a small language with a
meaning (`Hx.eval`) and a printer (`Hx.pr`). ⭐ `prints`: what the expressions mean is what `HostPort.lean` says, for every state and every
input; the kernel checks it. The printed module is compared by SAT with the Verilog text, its registers cut open.

**Trusted, and small:** that the two columns of this table say the same, and the SAT run. Each node becomes a wire of
its own width, so no Verilog expression mixes widths or signs.

| node | `Hx.eval` | Verilog |
|---|---|---|
| `lit v` | `v` | `W'hHEX` |
| `add` | `+` (mod 2^w) | `a + b` into a `w`-bit wire |
| `eq a b` | `1` iff `=` | `a == b` |
| `and/or/not` | on one bit | `a & b`, `a \| b`, `~a` |
| `mux c a b` | `if c = 1 then a else b` | `c ? a : b` |
| `ext a lo len` | `extractLsb' lo len` | `a[lo+len-1:lo]` (the printer refuses more than there is) |
| `cat a b` | `a ++ b` | `{a, b}` |
| `zext/sext a w` | `setWidth` / `signExtend` | `{0s, a}` / `{{k{a[m-1]}}, a}` (only to a greater width) |
| `sra a b` | `a.sshiftRight b.toNat` | `$signed(a) >>> b`, alone in its assignment |
| `one b` | `1#4 <<< b.toNat` | `4'h1 << b` into a 4-bit wire |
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

/-! ## The printer -/

def Sg.name : Sg k → String
  | .mode => "s_mode" | .t => "s_t" | .job => "s_job" | .req => "s_req" | .we => "s_we" | .fetch => "s_fetch" | .a0 => "s_a0"
  | .a1 => "s_a1" | .a2 => "s_a2" | .x => "s_x" | .d => "s_d" | .uo => "uo" | .uio => "uio" | .rdy => "mem_ready" | .q => "mem_rdata"

abbrev P := StateM (Array String)

def fresh (k : Nat) (rhs : String) : P String := do
  let nm := s!"n{(← get).size}"
  modify (·.push s!"  wire [{k - 1}:0] {nm} = {rhs};")
  pure nm

/-- One node, one wire; it gives back the wire's name. -/
def Hx.pr : {k : Nat} → Hx k → P String
  | k, .lit v => fresh k s!"{k}'h{String.ofList (Nat.toDigits 16 v.toNat)}"
  | _, .sg s => pure s.name
  | k, .add a b => do fresh k s!"{← a.pr} + {← b.pr}"
  | _, .eq a b => do fresh 1 s!"{← a.pr} == {← b.pr}"
  | _, .and a b => do fresh 1 s!"{← a.pr} & {← b.pr}"
  | _, .or a b => do fresh 1 s!"{← a.pr} | {← b.pr}"
  | _, .not a => do fresh 1 s!"~{← a.pr}"
  | k, .mux c a b => do fresh k s!"{← c.pr} ? {← a.pr} : {← b.pr}"
  | _, @Hx.ext k a lo len => do
      if len = 0 ∨ lo + len > k then panic! s!"ext out of range: [{lo}+{len}] of {k}"
      -- a slice is taken of a wire, and one bit of one bit is the wire
      let x ← a.pr
      if k = 1 then pure x else fresh len s!"{x}[{lo + len - 1}:{lo}]"
  | _, @Hx.cat m k a b => do fresh (m + k) s!"\{{← a.pr}, {← b.pr}}"
  | _, @Hx.zext m a k => do
      if k ≤ m then panic! "zext to no greater width"
      fresh k s!"\{{k - m}'h0, {← a.pr}}"
  | _, @Hx.sext m a k => do
      if k ≤ m ∨ m = 0 then panic! "sext to no greater width"
      let x ← a.pr
      fresh k s!"\{\{{k - m}\{{x}[{m - 1}]}}, {x}}"
  | _, .sra a b => do fresh 32 s!"$signed({← a.pr}) >>> {← b.pr}"
  | _, .one b => do fresh 4 s!"4'h1 << {← b.pr}"

/-- The design as a combinational module `port_lean`: each register's value is an input `s_…`, its next value an output
`n_…`, beside the outputs of `rv32i_port.v`. -/
def module : String := Id.run do
  let one (name : String) {k : Nat} (h : Hx k) : P String := do
    pure s!"  output wire [{k - 1}:0] {name}|  assign {name} = {← h.pr};"
  let outs : P (List String) := do
    pure [← one "n_mode" nMode, ← one "n_t" nT, ← one "n_job" nJob, ← one "n_req" nReq, ← one "n_we" nWe, ← one "n_fetch" nFetch,
      ← one "n_a0" nA0, ← one "n_a1" nA1, ← one "n_a2" nA2, ← one "n_x" nX, ← one "n_d" nD, ← one "ui" ui, ← one "mem_valid" valid,
      ← one "mem_instr" instr, ← one "mem_addr" addr, ← one "mem_wdata" wdata, ← one "mem_wstrb" wstrb, ← one "at_look" atLook]
  let (os, body) := outs.run #[]
  let part (i : Nat) (s : String) : String := (s.splitOn "|").getD i "?"
  let ins := ["s_mode 4", "s_t 2", "s_job 2", "s_req 1", "s_we 4", "s_fetch 1", "s_a0 8", "s_a1 8", "s_a2 8", "s_x 32", "s_d 32", "uo 8",
    "uio 2", "mem_ready 1", "mem_rdata 32"].map fun s =>
      let p := s.splitOn " "
      s!"  input wire [{(p.getD 1 "0").toNat! - 1}:0] {p.getD 0 "?"}"
  return String.intercalate "\n" (["// GENERATED by PortPrint.lean from the design of HostPort.lean. Do not edit.", "module port_lean("]
    ++ [String.intercalate ",\n" (ins ++ os.map (part 0)), ");"] ++ body.toList ++ os.map (part 1) ++ ["endmodule", ""])

#audit_axioms Sg.eval Hx.eval mine shift store half byt load sra imm loop go look data part aim lwOf swOfX word ui atLook
#audit_axioms valid instr addr wdata wstrb nMode nT nJob nReq nWe nFetch nA0 nA1 nA2 nX nD bit_if bit_and bit_or bit_not byte_if prints

end SaltWorks.Silicon.Refine.Low.Port.Print
