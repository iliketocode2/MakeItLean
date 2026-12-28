import AppNameImpl.Core
import Serve

/-! The bridge: read a request, check the precondition, call the proven function. No other logic
belongs here: nothing in this file is proven. -/

open Lean Serve AppName.Spec

def answer (r : Json) : Except String Json := do
  match (← field r "fn" : String) with
  | "insertSorted" => return toJson (AppNameImpl.insertSorted (← field r "x") (← field r "s"))
  | "member" =>
    let s : List Nat ← field r "s"
    -- `impl_member_ok` holds for ascending sets only
    if Ascending s then return toJson (AppNameImpl.member (← field r "x") s)
    else throw "member: s must be strictly ascending"
  | "size" => return toJson (AppNameImpl.size (← field r "s"))
  | f => throw s!"unknown function {f}"

def main : IO Unit := serve answer
