/-! Bait for `#assert_coverage`: a step function with three commands and two answers. -/

namespace BaitCov

/-- Commands. -/
inductive Cmd where
  | incr | get | reset

/-- Answers. -/
inductive Ans where
  | value (n : Nat) | refused

/-- The step function the coverage gate reads constructor names from. -/
def step (s : Nat) : Cmd → Nat × Ans
  | .incr => (s + 1, .value (s + 1))
  | .get => (s, .value s)
  | .reset => (0, .refused)

end BaitCov
