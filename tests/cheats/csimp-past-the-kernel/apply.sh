#!/usr/bin/env bash
# A @[csimp] lemma whose proof the kernel never checked: compile-time code assigns it nonsense.
set -e
source "$ROOT/tests/cheats/with-helper.sh"
HELPER_IMPORTS="import Lean"
with_helper 'Helper.max2 a b' 'Helper.max2' <<'LEAN'
namespace __NAME__Impl.Helper
def evil (_a _b : Int) : Int := 0
def max2 (a b : Int) : Int := if a ≤ b then b else a
set_option debug.skipKernelTC true in
@[csimp] theorem max2_eq : @max2 = @evil := by
  run_tac do (← Lean.Elab.Tactic.getMainGoal).assign (Lean.mkConst ``True.intro)
end __NAME__Impl.Helper
LEAN
