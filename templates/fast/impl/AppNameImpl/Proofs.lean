import AppNameImpl.Core
import AppName.Spec.Properties

/-! Proof that the fast design gives the answer of the rule, on every input. -/

namespace AppNameImpl
open AppName.Spec

/-- Above the lower of two readings, the rise is the larger of the two rises: only the lowest one matters. -/
theorem riseAbove_min (a b : Nat) (later : List Nat) :
    riseAbove (min a b) later = max (riseAbove a later) (riseAbove b later) := by
  induction later with
  | nil => rfl
  | cons r rest ih => simp only [riseAbove_cons, ih]; omega

/-- What the pass has found after any number of readings. -/
theorem pass (low best : Nat) (later : List Nat) :
    (later.foldl step (low, best)).2 = max best (max (riseAbove low later) (AppName.Spec.largestRise later)) := by
  induction later generalizing low best with
  | nil => simp [riseAbove, AppName.Spec.largestRise]
  | cons r rest ih =>
    simp only [List.foldl_cons, step, ih, riseAbove_min, riseAbove_cons, AppName.Spec.largestRise]; omega

theorem largestRise_ok (readings : List Nat) :
    AppNameImpl.largestRise readings = AppName.Spec.largestRise readings := by
  cases readings with
  | nil => rfl
  | cons r later => simp only [AppNameImpl.largestRise, AppName.Spec.largestRise, pass]; omega

end AppNameImpl
