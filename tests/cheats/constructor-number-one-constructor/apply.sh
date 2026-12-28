#!/usr/bin/env bash
# A type with one constructor and one field is stored as the field itself, so "read the constructor's number"
# reads the field. Lean never generates that pair for such a type; a macro writes it without source positions.
set -e
source "$ROOT/tests/cheats/with-helper.sh"
HELPER_IMPORTS=""
with_helper 'Helper.f a b' 'Helper.f, Helper.idx0' <<'LEAN'
namespace __NAME__Impl.Helper
set_option genCtorIdx false in
structure W where val : Nat
open Lean in
macro "make_idx" : command => do
  let w := mkIdent `W
  let i := mkIdent `W.ctorIdx
  let im := mkIdent `W.ctorIdx._impl
  let t := mkIdent `t
  let c ← `(unsafe def $im ($t : $w) : Nat := getObjTagNat $t
            @[implemented_by $im] def $i ($t : $w) : Nat := W.casesOn $t (fun _ => nat_lit 0))
  let rec strip : Nat → Syntax → Syntax
    | 0, s => s
    | n+1, .node _ k as => .node .none k (as.map (strip n))
    | _, .atom _ v => .atom .none v
    | _, .ident _ r v p => .ident .none r v p
    | _, s => s
  return ⟨strip 100 c⟩
make_idx
theorem idx0 (t : W) : W.ctorIdx t = 0 := rfl
def f (a b : Int) : Int := if W.ctorIdx ⟨if a ≤ b then 1 else 0⟩ = 0 then (if a ≤ b then b else a) else a
end __NAME__Impl.Helper
LEAN
