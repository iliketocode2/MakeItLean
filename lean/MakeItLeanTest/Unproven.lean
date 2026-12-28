import MakeItLean.Gates
import MakeItLeanTest.Bait.Csimp

/-! The unproven-theorem gate rejects an unproven `@[csimp]` lemma (see `Proven.lean` for the
honest case). -/

/--
error: Unproven-theorem gate FAILED (an unproven statement compiled with the shell or the oracle can change the code they run):
axiom sorryAx used by realStep_eq_evilStep
-/
#guard_msgs in #assert_no_unproven_theorems
