import AppName.Spec.Model

/-!
# The fast design

One pass over the readings. The best rise that ends at a reading starts at the lowest reading before it, so that is
the only earlier reading worth remembering. `native/largest_rise.cc` is this design in C++.
-/

namespace AppNameImpl

/-- What is remembered: the lowest reading so far, and the largest rise so far. `native/step.hh` is this step in C++. -/
def step (seen : Nat × Nat) (r : Nat) : Nat × Nat := (min seen.1 r, max seen.2 (r - seen.1))

/-- The whole design. -/
def largestRise : List Nat → Nat
  | [] => 0
  | r :: later => (later.foldl step (r, 0)).2

end AppNameImpl
