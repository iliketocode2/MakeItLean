import AppName.Spec.Model
import Serve

/-! The checker: is this reply right, according to the frozen spec? It must not import
`AppNameImpl`, and it reads the fields itself, so that a mistake in `Main.lean` is not repeated here. -/

open Lean Serve

def rule (r : Json) : Except String (Json → Except String Bool) := do
  match (← field r "fn" : String) with
  | "insertSorted" => equals (AppName.Spec.insertSorted (← field r "x") (← field r "s"))
  | "member" =>
    let x : Nat ← field r "x"
    let s : List Nat ← field r "s"
    if AppName.Spec.Ascending s then equals (AppName.Spec.member x s) else throw "precondition"
  | "size" => equals (AppName.Spec.size (← field r "s"))
  | _ => throw "unknown function"
where
  /-- The reference's result is the only right answer. -/
  equals {α : Type} [ToJson α] (want : α) : Except String (Json → Except String Bool) :=
    return fun v => return v == toJson want

def main : IO Unit := serve (check rule)
