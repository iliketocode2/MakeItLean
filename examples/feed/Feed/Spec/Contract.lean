import Feed.Spec.Model

/-!
# Feed spec: the implementation contract

One hole, the design of a fast feed. Its obligation is equality with `feed` on every input, so a shortcut that
needs something to be true about the data must check that, and do without the shortcut when it is not.
-/

namespace Feed.Spec

/-- English: IMPLEMENTATION HOLE. A feed, computed in whatever way. -/
def Impl.feed (authors times follows : List Nat) (before : Nat) : List Nat := sorry

/-- English: The obligation: it is the feed that the spec describes, for every table and every request. -/
theorem impl_feed_ok (authors times follows : List Nat) (before : Nat) :
    Impl.feed authors times follows before = feed authors times follows before := sorry

end Feed.Spec
