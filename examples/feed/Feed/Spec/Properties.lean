import Feed.Spec.Model

/-!
# Feed spec: worked examples, and theorems that check the definition
-/

namespace Feed.Spec

-- posts 0 to 3 by authors 7, 8, 7, 9 at times 10, 20, 30, 40
#guard feed [7, 8, 7, 9] [10, 20, 30, 40] [7, 8] 100 == [2, 1, 0]
#guard feed [7, 8, 7, 9] [10, 20, 30, 40] [7, 8] 30 == [1, 0]
#guard feed [7, 8, 7, 9] [10, 20, 30, 40] [] 100 == []
-- followed twice counts once
#guard feed [7, 8, 7, 9] [10, 20, 30, 40] [7, 7] 100 == [2, 0]
-- the time decides, not the number; at the same time, the higher number comes first
#guard feed [7, 7, 7] [30, 10, 20] [7] 100 == [0, 2, 1]
#guard feed [7, 7, 7] [10, 10, 10] [7] 100 == [2, 1, 0]
-- at most 20
#guard feed (List.replicate 50 1) (List.range 50) [1] 1000 == (List.range' 30 20).reverse
#guard answers [7, 8, 7, 9] [10, 20, 30, 40] [1, 1, 2] [7, 8, 9] [1, 2, 3] [30, 100, 100] == [2, 1, 0, 1, 3, 0]
#guard render [31, 7, 0] == "[31,7,0]".toUTF8.toList
#guard render [] == "[]".toUTF8.toList

/-- English: A feed never holds more than `pageSize` posts. -/
theorem feed_length (authors times follows : List Nat) (before : Nat) :
    (feed authors times follows before).length ≤ pageSize := by
  simp only [feed, List.length_map, List.length_take]; omega

/-- English: Every number in a feed is the number of a stored post that belongs in it. -/
theorem feed_wanted (authors times follows : List Nat) (before i : Nat)
    (h : i ∈ feed authors times follows before) :
    ∃ p ∈ posts authors times, p.id = i ∧ wanted follows before p = true := by
  simp only [feed, List.mem_map] at h
  obtain ⟨p, hp, rfl⟩ := h
  have hp := List.mem_mergeSort.mp (List.mem_of_mem_take hp)
  simp only [List.mem_filter, List.mem_reverse] at hp
  exact ⟨p, hp.1, rfl, hp.2⟩

/-- English: `newer` compares any two posts one way or the other. -/
theorem newer_total (p q : Post) : (newer p q || newer q p) = true := by
  simp only [newer, Bool.or_eq_true, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq]; omega

/-- English: `newer` can be chained. -/
theorem newer_trans (p q r : Post) (h₁ : newer p q = true) (h₂ : newer q r = true) : newer p r = true := by
  simp only [newer, Bool.or_eq_true, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at *; omega

/-- English: Nothing is left out: a post that belongs in the feed is in it, unless the feed is full of posts that
come before it. -/
theorem feed_complete (authors times follows : List Nat) (before : Nat) (p : Post)
    (hp : p ∈ posts authors times) (hw : wanted follows before p = true) :
    p.id ∈ feed authors times follows before ∨
    ((feed authors times follows before).length = pageSize ∧
      ∀ i ∈ feed authors times follows before, ∃ q ∈ posts authors times, q.id = i ∧ newer q p = true) := by
  let all := ((posts authors times).reverse.filter (wanted follows before)).mergeSort newer
  have hall : p ∈ all := List.mem_mergeSort.mpr (List.mem_filter.mpr ⟨List.mem_reverse.mpr hp, hw⟩)
  have hs : all.Pairwise (fun a b => newer a b = true) :=
    List.pairwise_mergeSort newer_trans newer_total _
  rw [← List.take_append_drop pageSize all] at hall hs
  rcases List.mem_append.mp hall with h | h
  · exact .inl (List.mem_map.mpr ⟨p, h, rfl⟩)
  · refine .inr ⟨?_, fun i hi => ?_⟩
    · have : 0 < (all.drop pageSize).length := List.length_pos_of_mem h
      simp only [List.length_drop] at this
      show ((all.take pageSize).map (·.id)).length = pageSize
      simp only [List.length_map, List.length_take]; omega
    · obtain ⟨q, hq, rfl⟩ := List.mem_map.mp hi
      have hm := List.mem_mergeSort.mp (List.mem_of_mem_take hq)
      exact ⟨q, List.mem_reverse.mp (List.mem_filter.mp hm).1, rfl, (List.pairwise_append.mp hs).2.2 q hq p h⟩

end Feed.Spec
