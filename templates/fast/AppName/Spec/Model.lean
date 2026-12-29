/-!
# AppName spec: the rule

> TEMPLATE: a working example, the largest rise in a series of readings. Replace it with your own rule.

Written to be read and checked, not to be fast. This one compares every reading with every later one.
-/

namespace AppName.Spec

/-- English: How far the highest of the later readings is above `start`, or 0 if none is higher. (`r - start` is 0
when `r` is lower.) -/
def riseAbove (start : Nat) (later : List Nat) : Nat := later.foldl (fun best r => max best (r - start)) 0

/-- English: The largest rise from a reading to a later one, or 0 if the readings never rise. -/
def largestRise : List Nat → Nat
  | [] => 0
  | r :: later => max (riseAbove r later) (largestRise later)

end AppName.Spec
