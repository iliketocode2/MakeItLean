import AppName.Spec.Model

/-!
# AppName spec: worked examples, and theorems that check the definition
-/

namespace AppName.Spec

-- the examples of REQUIREMENTS.md
#guard largestRise [5, 2, 4, 9, 1, 6] == 7
#guard largestRise [9, 3, 8, 1, 4] == 5
#guard largestRise [8, 6, 3] == 0
#guard largestRise [4] == 0
#guard largestRise [] == 0
-- the highest reading does not have to be part of it
#guard largestRise [90, 100, 10, 50] == 40

/-- English: Starting the comparison from `best` instead of 0 only adds `best` as one more candidate. -/
theorem riseAbove_from (start best : Nat) (later : List Nat) :
    later.foldl (fun best r => max best (r - start)) best = max best (riseAbove start later) := by
  induction later generalizing best with
  | nil => simp [riseAbove]
  | cons r rest ih => simp only [riseAbove, List.foldl_cons]; rw [ih, ih (max 0 _)]; omega

/-- English: The rise above `start` in `r` and the rest is the rise to `r` or the one in the rest, whichever is larger. -/
theorem riseAbove_cons (start r : Nat) (rest : List Nat) :
    riseAbove start (r :: rest) = max (r - start) (riseAbove start rest) := by
  rw [riseAbove, List.foldl_cons, riseAbove_from]; omega

/-- English: No later reading is further above `start` than `riseAbove` says. -/
theorem riseAbove_le (start r : Nat) (later : List Nat) (h : r ∈ later) : r - start ≤ riseAbove start later := by
  induction later with
  | nil => simp at h
  | cons x rest ih =>
    rw [riseAbove_cons]
    rcases List.mem_cons.mp h with rfl | h
    · omega
    · have := ih h; omega

/-- English: `riseAbove` is 0, or a later reading is exactly that far above `start`. -/
theorem riseAbove_occurs (start : Nat) (later : List Nat) :
    riseAbove start later = 0 ∨ ∃ r ∈ later, r - start = riseAbove start later := by
  induction later with
  | nil => exact .inl rfl
  | cons x rest ih =>
    rw [riseAbove_cons]
    by_cases hx : riseAbove start rest ≤ x - start
    · exact .inr ⟨x, by simp, by omega⟩
    · rcases ih with h | ⟨r, hr, h⟩
      · omega
      · exact .inr ⟨r, by simp [hr], by omega⟩

/-- English: Nothing rises further: whenever reading `a` comes before reading `b`, the rise from `a` to `b` is at most
the answer. -/
theorem largestRise_le (a b : Nat) (readings : List Nat) (h : [a, b].Sublist readings) :
    b - a ≤ largestRise readings := by
  induction readings with
  | nil => simp at h
  | cons x rest ih =>
    rw [largestRise]
    cases h with
    | cons _ h => have := ih h; omega
    | cons_cons _ h => have := riseAbove_le a b rest (List.singleton_sublist.mp h); omega

/-- English: The answer really occurs: it is 0, or some reading `a` comes before a reading `b` that is exactly that much
higher. -/
theorem largestRise_occurs (readings : List Nat) :
    largestRise readings = 0 ∨ ∃ a b, [a, b].Sublist readings ∧ b - a = largestRise readings := by
  induction readings with
  | nil => exact .inl rfl
  | cons x rest ih =>
    rw [largestRise]
    by_cases hx : largestRise rest ≤ riseAbove x rest
    · rcases riseAbove_occurs x rest with h | ⟨r, hr, h⟩
      · exact .inl (by omega)
      · exact .inr ⟨x, r, (List.singleton_sublist.mpr hr).cons_cons x, by omega⟩
    · rcases ih with h | ⟨a, b, hs, h⟩
      · omega
      · exact .inr ⟨a, b, hs.cons x, by omega⟩

end AppName.Spec
