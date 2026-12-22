import MakeItLean.Gates
import MakeItLeanTest.Bait.Good
import MakeItLeanTest.Bait.Coverage

/-! The unproven-theorem gate accepts proven theorems and a spec's open obligation (`Bait.Good`),
and the coverage gate's cases. -/

#guard_msgs (drop info) in #assert_no_unproven_theorems

/-- info: Coverage gate: OK (3 command and 2 answer constructors; 0 unreached, explained in TRUST.md) -/
#guard_msgs in #assert_coverage BaitCov.step "MakeItLeanTest/Bait/coverage_full.json" "MakeItLeanTest/Bait/TRUST_cov_none.md"

/-- info: Coverage gate: OK (3 command and 2 answer constructors; 2 unreached, explained in TRUST.md) -/
#guard_msgs in #assert_coverage BaitCov.step "MakeItLeanTest/Bait/coverage_partial.json" "MakeItLeanTest/Bait/TRUST_cov_explained.md"

/--
error: Coverage gate FAILED:
never reached by the generator: command `Cmd.reset`. Make tests/gen_commands.py reach it, or explain in TRUST.md why no test can
never reached by the generator: answer `Ans.refused`. Make tests/gen_commands.py reach it, or explain in TRUST.md why no test can
-/
#guard_msgs in #assert_coverage BaitCov.step "MakeItLeanTest/Bait/coverage_partial.json" "MakeItLeanTest/Bait/TRUST_cov_none.md"
