import AppNameImpl.Core
import Serve

/-! The bridge: read a request, check the precondition, call the proven function. No other logic
belongs here: nothing in this file is proven. -/

open Lean Serve AppName.Spec

def answer (r : Json) : Except String Json := do
  match (← field r "fn" : String) with
  | "maxOf" =>
    let a : Int ← field r "a"
    let b : Int ← field r "b"
    if h : maxOf_precond a b then return toJson (AppNameImpl.maxOf a b h)
    else throw "maxOf: these inputs are not allowed"
  | f => throw s!"unknown function {f}"

def main : IO Unit := serve answer
