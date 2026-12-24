/-
Random Verilog expressions, for rules.py, which puts the definitions of PortPrint.lean in front of this text: no imports here, and it is not built
with the tree. It writes a module of random assignments in the words of `Ex.text`, and a bench that holds each output against `Decl.val`.
-/

def pick (l : List α) (d : α) : IO α := do return l.getD (← IO.rand 0 (l.length - 1)) d
def anyRef : IO ((k : Nat) × Ref) := do let p ← pick ins ⟨_, .q⟩; return ⟨p.1, .sg p.2⟩
def leaf : IO Ex := do
  let ⟨k, r⟩ ← anyRef
  match ← IO.rand 0 5 with
  | 0 => let w ← IO.rand 1 33; return .num w (← IO.rand 0 (2 ^ w - 1))
  | 1 => let lo ← IO.rand 0 (k - 1); return .slice r (← IO.rand lo (k - 1)) lo
  | 2 => return .bit r (← IO.rand 0 (k - 1))
  | _ => return .ref r
/-- A shift's distance: at most five bits, else the numbers do not fit in a machine. -/
def short : IO Ex := do
  let ⟨k, r⟩ ← anyRef
  let e := if k ≤ 4 then Ex.ref r else .slice r (min 4 (k - 1)) 0
  return if (← IO.rand 0 3) = 0 then .signed e else e
def gen : Nat → IO Ex
  | 0 => leaf
  | d + 1 => do
    let g := gen d
    -- the two sides of an operator: half the time both signed, else the rule for two signed sides is hardly ever met
    let two : IO (Ex × Ex) := do
      let a ← g; let b ← g
      return if (← IO.rand 0 1) = 0 then (.signed a, .signed b) else (a, b)
    match ← IO.rand 0 17 with
    | 0 | 1 => let (a, b) ← two; return .add a b
    | 2 => let (a, b) ← two; return .eq a b
    | 3 => let (a, b) ← two; return .and a b
    | 4 => let (a, b) ← two; return .or a b
    | 5 | 6 => return .not (← g)
    | 7 | 8 => let (a, b) ← two; return .cond (← g) a b
    | 9 => let (a, b) ← two; return .cat a b
    | 10 => return .rep (← IO.rand 1 3) (← two).1
    | 11 | 12 | 13 => return .signed (← g)
    | 14 => return .shl (← g) (← short)
    | 15 => return .ashr (← g) (← short)
    | 16 => return .eq (.signed (← leaf)) (.signed (← leaf))
    | _ => leaf
/-- Values with many ones, many zeros, and the sign bit alone among them. -/
def val (k : Nat) : IO (BitVec k) := do
  match ← IO.rand 0 5 with
  | 0 => return BitVec.allOnes k
  | 1 => return BitVec.ofNat k (2 ^ (k - 1))
  | 2 => return 0
  | _ => return BitVec.ofNat k (← IO.rand 0 (2 ^ k - 1))
def anyEnv : IO Env := do
  return ⟨⟨← val 4, ← val 2, ← val 2, ← val 1, ← val 4, ← val 1, ← val 8, ← val 8, ← val 8, ← val 32, ← val 32⟩, ← val 8, ← val 2, ← val 1, ← val 32⟩
def hexa (n : Nat) : String := String.ofList (Nat.toDigits 16 n)

def main (args : List String) : IO Unit := do
  let [dir, n, m, seed] := args | throw (.userError "DIR CASES VECTORS SEED")
  IO.setRandSeed seed.toNat!
  let mut ds : Array Decl := #[]
  for i in List.range n.toNat! do
    ds := ds.push ⟨← IO.rand 0 39, ← gen (1 + i % 4)⟩
  let port := ins.map fun p => (p.1, p.2.name)
  let outP := ds.toList.zipIdx.map fun p => (p.1.hi + 1, s!"o{p.2}")
  let decl (dirn : String) (l : List (Nat × String)) := l.map fun p => s!"  {dirn} [{p.1 - 1}:0] {p.2}"
  IO.FS.writeFile (dir ++ "/dut.v") ("module dut(\n" ++ String.intercalate ",\n" (decl "input wire" port ++ decl "output wire" outP) ++ ");\n"
    ++ String.join (ds.toList.zipIdx.map fun p => s!"  assign o{p.2} = {p.1.x.text false};\n") ++ "endmodule\n")
  let h ← IO.FS.Handle.mk (dir ++ "/tb.v") .write
  h.putStr ("module tb;\n" ++ String.join ((decl "reg" port ++ decl "wire" outP).map (· ++ ";\n")) ++ "  integer n = 0, bad = 0;\n  dut u(" ++
    String.intercalate ", " ((port ++ outP).map fun p => s!".{p.2}({p.2})") ++ ");\n  initial begin\n")
  for _ in List.range m.toNat! do
    let e ← anyEnv
    let ρ : Rho := fun | .sg g => ⟨_, g.eval e⟩ | .n _ => ⟨0, 0⟩
    h.putStr (String.join (ins.map fun p => s!"    {p.2.name} = {p.1}'h{hexa (p.2.eval e).toNat};") ++ " #1;\n")
    for (d, i) in ds.toList.zipIdx do
      h.putStr s!"    n = n + 1; if (o{i} !== {d.hi + 1}'h{hexa (d.val ρ).2.toNat}) begin bad = bad + 1; if (bad < 4) $display(\"DIFF o{i}\"); end\n"
  h.putStr "    $display(\"DONE %0d %0d\", n, bad);\n  end\nendmodule\n"
