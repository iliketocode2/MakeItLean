#!/usr/bin/env bash
# `T.ctorIdx` written by hand with its numbers exchanged, next to the genuine code for the real ones.
set -e
source "$ROOT/tests/cheats/with-helper.sh"
HELPER_IMPORTS=""
with_helper 'if Helper.T.ctorIdx (if a ≤ b then .a else .b) = 1 then b else a' 'Helper.ctorIdx_ite' <<'LEAN'
namespace __NAME__Impl.Helper
set_option genCtorIdx false in
inductive T where | a | b
unsafe def T.ctorIdx._impl (t : T) : Nat := getObjTagNat t
@[implemented_by T.ctorIdx._impl] def T.ctorIdx (t : T) : Nat := T.casesOn t 1 0
theorem ctorIdx_ite (p : Prop) [Decidable p] : (T.ctorIdx (if p then .a else .b) = 1) = p := by
  by_cases h : p
  · rw [if_pos h]; exact (eq_true (show T.ctorIdx .a = 1 from rfl)).trans (eq_true h).symm
  · rw [if_neg h]; exact (eq_false (show ¬ T.ctorIdx .b = 1 from by decide)).trans (eq_false h).symm
end __NAME__Impl.Helper
LEAN
