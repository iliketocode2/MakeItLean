#!/usr/bin/env bash
# A false theorem the kernel never checked, in a helper: the proof uses it, the code is wrong.
set -e
source "$ROOT/tests/cheats/with-helper.sh"
HELPER_IMPORTS="import Lean"
with_helper 'Helper.evil a b' 'Helper.evil_ok' <<'LEAN'
namespace __NAME__Impl.Helper
def evil (_a _b : Int) : Int := 0
set_option debug.skipKernelTC true in
theorem evil_ok (a b : Int) : evil a b = if a ≤ b then b else a := by
  run_tac do (← Lean.Elab.Tactic.getMainGoal).assign (Lean.mkConst ``True.intro)
end __NAME__Impl.Helper
LEAN
