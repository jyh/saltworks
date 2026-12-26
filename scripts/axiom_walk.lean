/-
Copyright (c) 2026 Jason Hickey. All rights reserved.
Released under Apache 2.0 license as described in the file LICENSE.
Authors: Jason Hickey, Claude
-/
import Lean

/-!
# Which declarations rest on an axiom beyond the usual three

  lake env lean --run scripts/axiom_walk.lean FILE.lean...

`scripts/check_lean_build.py` runs this after `lake build` on every compiled file of the repository and judges the one line of
JSON that it prints. It is a script and no module of the library.

It imports the files' modules and walks from every constant stored in them to every constant that they use, in a type, a value
or a proof, through mathlib and Lean's own library, each constant once. Then it goes back from each axiom outside the usual three
to the declarations of the named files that reach it. So a declaration is seen whether or not anybody audits it.

Two choices are deliberate:
* It does not use `Lean.collectAxioms`, which for an imported module reads a table that the module wrote about itself.
* It starts from the constants that each module holds and not from the joined environment: of two theorems with one name and one
  statement the import keeps one, and the proof of the other would not be read. (Of two such theorems in mathlib or in Lean one is read.)

It believes the compiled files: it does not check the proofs again.
It does not see an `example`: Lean checks one and stores nothing of it, so an axiom or a `sorry` used there is not in this count.
-/

open Lean

def usualAxioms : List Name := [``propext, ``Classical.choice, ``Quot.sound]

/-- The constants in the type, in the value or proof, and an inductive type's constructors. -/
def usedBy (c : ConstantInfo) : Array Name :=
  let inType := c.type.getUsedConstants
  let all := match c.value? (allowOpaque := true) with
    | some v => inType ++ v.getUsedConstants
    | none => inType
  match c with
  | .inductInfo v => all ++ v.ctors.toArray
  | _ => all

structure Walk where
  seen : NameHashSet := {}
  /-- For each constant, those that use it. -/
  users : Std.HashMap Name (Array Name) := {}
  /-- Seen and not yet read. -/
  todo : Array Name := #[]
  axioms : Array Name := #[]
  missing : Array Name := #[]

def Walk.read (w : Walk) (c : ConstantInfo) : Walk := Id.run do
  let mut w := w
  if c matches .axiomInfo _ then
    w := { w with axioms := w.axioms.push c.name }
  for d in usedBy c do
    w := { w with users := w.users.alter d fun us => some ((us.getD #[]).push c.name) }
    unless w.seen.contains d do
      w := { w with seen := w.seen.insert d, todo := w.todo.push d }
  return w

/-- Every constant from which `a` is reached, and `a`. -/
def Walk.above (w : Walk) (a : Name) : NameHashSet := Id.run do
  let mut found : NameHashSet := ({} : NameHashSet).insert a
  let mut todo := #[a]
  while !todo.isEmpty do
    let c := todo.back!
    todo := todo.pop
    for u in w.users.getD c #[] do
      unless found.contains u do
        found := found.insert u
        todo := todo.push u
  return found

def main (files : List String) : IO UInt32 := do
  let names := files.toArray.map fun f =>
    ((f.dropEnd ".lean".length).toString.splitOn "/").foldl Name.mkStr .anonymous
  initSearchPath (← findSysroot)
  let env ← importModules (names.map fun m => { module := m }) {}
  -- the constants that the named modules hold, in the order of the import, with the module of each
  let mut ours : Array (ConstantInfo × Name) := #[]
  let mut modules := 0
  for m in env.header.moduleNames, data in env.header.moduleData do
    if names.contains m then
      modules := modules + 1
      ours := ours ++ data.constants.map (·, m)
  let mut w : Walk := {}
  for (c, _) in ours do
    w := { w with seen := w.seen.insert c.name }
  for (c, _) in ours do
    w := w.read c
  while !w.todo.isEmpty do
    let n := w.todo.back!
    w := { w with todo := w.todo.pop }
    match env.checked.get.find? n with
    | some c => w := w.read c
    | none => w := { w with missing := w.missing.push n }
  let mut findings : Array (String × Json) := #[]
  for a in w.axioms do
    unless usualAxioms.contains a do
      let above := w.above a
      let resting := ours.filter fun (c, _) => above.contains c.name
      findings := findings.push
        (toString a, toJson (resting.map fun (c, m) => #[toString c.name, toString m]))
  IO.println (Json.mkObj [
    ("modules", toJson modules), ("constants", toJson ours.size), ("walked", toJson w.seen.size),
    ("missing", toJson (w.missing.map toString)),
    ("axioms", Json.mkObj findings.toList)]).compress
  return 0
