import AppName.Spec.Model
import Serve

/-! The checker: is this reply right, according to the frozen spec? It must not import the
implementation, and it reads the fields itself, so that a mistake in `Main.lean` is not repeated here. -/

open Lean Serve AppName.Spec

def main : IO Unit := check [
  ("maxOf", ["a", "b"], fun r => do
    let a : Int ← field r "a"
    let b : Int ← field r "b"
    if h : maxOf_precond a b then return fun v => return decide (maxOf_postcond a b (← fromJson? v) h)
    else throw "precondition")]
