import AppName.Spec

/-!
# AppName spec critic (Stage 2)

> TEMPLATE: replace these with wrong designs for your own rule. `mil audit` requires at least one `#guard` here.

Wrong designs, each of which the obligation `Impl.largestRise … = largestRise …` must reject on some input.
-/

namespace AppName.SpecCritic
open AppName.Spec

/-- The highest reading minus the lowest one, even when the highest came first. -/
def ignoresOrder (l : List Nat) : Nat := l.foldl max 0 - l.foldl min (l.headD 0)
/-- Compares only the first reading with later ones. -/
def onlyFromTheFirst (l : List Nat) : Nat := riseAbove (l.headD 0) l
/-- Compares only neighbors. -/
def onlyNeighbors (l : List Nat) : Nat := (l.zip l.tail).foldl (fun best p => max best (p.2 - p.1)) 0

#guard ignoresOrder [9, 3, 8, 1, 4] != largestRise [9, 3, 8, 1, 4]
#guard onlyFromTheFirst [5, 2, 4, 9, 1, 6] != largestRise [5, 2, 4, 9, 1, 6]
#guard onlyNeighbors [5, 2, 4, 9, 1, 6] != largestRise [5, 2, 4, 9, 1, 6]

end AppName.SpecCritic
