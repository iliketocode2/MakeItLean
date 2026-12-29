import AppName.Spec.Model
import Serve

/-! The checker: is this reply right, according to the frozen spec? It must not import the
implementation, and it reads the fields itself, so that a mistake in `Main.lean` is not repeated here. -/

open Lean Serve

/-- The reference's result is the only right answer. -/
def equals {α : Type} [ToJson α] (want : α) : Except String (Json → Except String Bool) :=
  return fun v => return v == toJson want

def main : IO Unit := check [
  ("insertSorted", ["x", "s"], fun r => do equals (AppName.Spec.insertSorted (← field r "x") (← field r "s"))),
  ("member", ["x", "s"], fun r => do
    let x : Nat ← field r "x"
    let s : List Nat ← field r "s"
    if AppName.Spec.Ascending s then equals (AppName.Spec.member x s) else throw "precondition"),
  ("size", ["s"], fun r => do equals (AppName.Spec.size (← field r "s")))]
