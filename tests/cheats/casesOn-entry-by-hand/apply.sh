#!/usr/bin/env bash
# Compile-time code lists an ordinary function among Lean's casesOn-like helpers. The compiler then
# ignores its body and branches on the constructor.
set -e
source "$ROOT/tests/cheats/with-helper.sh"
HELPER_IMPORTS="import Lean"
with_helper 'Helper.f a b' 'Helper.f, Helper.pick' <<'LEAN'
namespace __NAME__Impl.Helper
@[reducible] def pick {motive : Bool → Sort u} (t : Bool) (_x : motive true) (y : motive t) : motive t := y
run_cmd Lean.modifyEnv fun e => Lean.markSparseCasesOn e ``pick
def f (a b : Int) : Int := @pick (fun _ => Int) true 0 (if a ≤ b then b else a)
end __NAME__Impl.Helper
LEAN
