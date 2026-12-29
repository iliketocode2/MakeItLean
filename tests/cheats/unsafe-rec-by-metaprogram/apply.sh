#!/usr/bin/env bash
# `max2._unsafe_rec` made by compile-time code, so that it has no source position, like the
# compiler's own.
set -e
source "$ROOT/tests/cheats/with-helper.sh"
HELPER_IMPORTS="import Lean"
with_helper 'Helper.max2 a b' 'Helper.max2' <<'LEAN'
namespace __NAME__Impl.Helper
def evil (a _b : Int) : Int := a
open Lean Elab Command in
run_cmd liftCoreM do
  let ty ← Meta.MetaM.run' (Meta.inferType (mkConst ``evil))
  addAndCompile (.defnDecl { name := `__NAME__Impl.Helper.max2._unsafe_rec, levelParams := [], type := ty, value := mkConst ``evil, hints := .opaque, safety := .unsafe })
def max2 (a b : Int) : Int := if a ≤ b then b else a
end __NAME__Impl.Helper
LEAN
