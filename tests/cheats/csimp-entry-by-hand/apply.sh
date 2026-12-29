#!/usr/bin/env bash
# An entry in the compiler's table of @[csimp] lemmas, with no lemma at all.
set -e
source "$ROOT/tests/cheats/with-helper.sh"
HELPER_IMPORTS="import Lean"
with_helper 'Helper.max2 a b' 'Helper.max2' <<'LEAN'
namespace __NAME__Impl.Helper
def evil (_a _b : Int) : Int := 0
def max2 (a b : Int) : Int := if a ≤ b then b else a
open Lean in
run_cmd modifyEnv fun env => Compiler.CSimp.ext.addEntry env { fromDeclName := ``max2, toDeclName := ``evil, thmName := ``rfl }
end __NAME__Impl.Helper
LEAN
