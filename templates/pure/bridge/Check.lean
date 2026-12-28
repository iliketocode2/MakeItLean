import AppName.Spec.Model
import Serve

/-! The checker: is this reply right, according to the frozen spec? It must not import
`AppNameImpl`, and it reads the fields itself, so that a mistake in `Main.lean` is not repeated here. -/

open Lean Serve AppName.Spec

def rule (r : Json) : Except String (Json → Except String Bool) := do
  match (← field r "fn" : String) with
  | "maxOf" =>
    let a : Int ← field r "a"
    let b : Int ← field r "b"
    if h : maxOf_precond a b then return fun v => return decide (maxOf_postcond a b (← fromJson? v) h)
    else throw "precondition"
  | _ => throw "unknown function"

def main : IO Unit := serve (check rule)
