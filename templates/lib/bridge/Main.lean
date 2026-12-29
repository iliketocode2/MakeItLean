import AppNameSol.Holes
import Serve

/-! The bridge: read a request, check the precondition, call the proven function. No other logic
belongs here: nothing in this file is proven.

Call functions by the spec's own names (`Impl.member`). `mil` generates `AppNameSol.Holes`, where each stands
for the code that was proven; a function named from `AppNameImpl` directly might be another one. -/

open Lean Serve AppName.Spec

def main : IO Unit := serve [
  ("insertSorted", ["x", "s"], fun r => return toJson (Impl.insertSorted (← field r "x") (← field r "s"))),
  ("member", ["x", "s"], fun r => do
    let s : List Nat ← field r "s"
    -- `impl_member_ok` holds for ascending sets only
    if Ascending s then return toJson (Impl.member (← field r "x") s)
    else throw "member: s must be strictly ascending"),
  ("size", ["s"], fun r => return toJson (Impl.size (← field r "s")))]
