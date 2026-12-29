import AppName.Spec.Model

/-!
# AppName spec: the implementation contract

One hole, the fast design. Its obligation is equality with the rule on every input. A shortcut that needs something to
be true about the data must check that, and do without the shortcut when it is not.
-/

namespace AppName.Spec

/-- English: IMPLEMENTATION HOLE. The largest rise, computed in whatever way. -/
def Impl.largestRise (readings : List Nat) : Nat := sorry

/-- English: The obligation: it is the largest rise that the rule describes, for every series of readings. -/
theorem impl_largestRise_ok (readings : List Nat) : Impl.largestRise readings = largestRise readings := sorry

end AppName.Spec
