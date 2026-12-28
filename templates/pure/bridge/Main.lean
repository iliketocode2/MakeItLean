import AppNameSol.Holes
import Serve

/-! The bridge: read a request, check the precondition, call the proven function. No other logic
belongs here: nothing in this file is proven.

Call functions by the spec's own names (`Impl.maxOf`). `mil` generates `AppNameSol.Holes`, where each stands
for the code that was proven; a function named from `AppNameImpl` directly might be another one. -/

open Lean Serve AppName.Spec

def main : IO Unit := serve [
  ("maxOf", ["a", "b"], fun r => do
    let a : Int ← field r "a"
    let b : Int ← field r "b"
    if h : maxOf_precond a b then return toJson (Impl.maxOf a b h)
    else throw "maxOf: these inputs are not allowed")]
