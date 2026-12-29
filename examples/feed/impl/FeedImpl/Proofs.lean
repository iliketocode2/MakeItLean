import FeedImpl.Core

/-! Proof that the fast design gives the feed of the spec, on every input. -/

namespace FeedImpl
open Feed.Spec

/-- `merge` on whole posts, which the proof needs: it compares authors and times, not only numbers. -/
def mergePosts : List Post → List Post → List Post
  | [], bs => bs
  | as, [] => as
  | a :: as, b :: bs =>
    if a.id = b.id then a :: mergePosts as bs
    else if b.id < a.id then a :: mergePosts as (b :: bs)
    else b :: mergePosts (a :: as) bs
termination_by as bs => as.length + bs.length

/-- `fast` on whole posts. -/
def fastPosts (ps : List Post) (follows : List Nat) (before : Nat) : List Post :=
  follows.foldr (fun a acc => (mergePosts (recent ps before a) acc).take pageSize) []

theorem merge_nil (as : List Post) : mergePosts as [] = as := by cases as <;> simp [mergePosts]

theorem merge_cons_left (x : Post) (as bs : List Post) (h : ∀ b ∈ bs, b.id < x.id) :
    mergePosts (x :: as) bs = x :: mergePosts as bs := by
  cases bs with
  | nil => simp [merge_nil]
  | cons b bs =>
    have := h b (by simp)
    rw [mergePosts, ite_eq_right (by omega), ite_eq_left this]

theorem merge_cons_right (x : Post) (as bs : List Post) (h : ∀ a ∈ as, a.id < x.id) :
    mergePosts as (x :: bs) = x :: mergePosts as bs := by
  cases as with
  | nil => simp [mergePosts]
  | cons a as =>
    have := h a (by simp)
    rw [mergePosts, ite_eq_right (by omega), ite_eq_right (by omega)]

/-- Merging two selections from one list gives the selection of what is in either. -/
theorem merge_filter (p q : Post → Bool) (l : List Post) (h : l.Pairwise (fun a b => b.id < a.id)) :
    mergePosts (l.filter p) (l.filter q) = l.filter (fun x => p x || q x) := by
  induction l with
  | nil => simp [mergePosts]
  | cons x l ih =>
    have ⟨hx, hl⟩ := List.pairwise_cons.mp h
    have ih := ih hl
    have small : ∀ r : Post → Bool, ∀ b ∈ l.filter r, b.id < x.id := fun r b hb => hx b (List.mem_filter.mp hb).1
    cases hp : p x <;> cases hq : q x <;> simp only [List.filter_cons, hp, hq, Bool.or_true, Bool.true_or, Bool.or_self,
      ite_true, Bool.false_eq_true, ite_false]
    · exact ih
    · rw [merge_cons_right x _ _ (small p), ih]
    · rw [merge_cons_left x _ _ (small q), ih]
    · rw [mergePosts, ite_eq_left rfl, ih]

/-- Only the first `n` of each list can reach the first `n` of the merged one. -/
theorem take_merge (n : Nat) (as bs : List Post) :
    (mergePosts (as.take n) (bs.take n)).take n = (mergePosts as bs).take n := by
  induction n generalizing as bs with
  | zero => simp
  | succ n ih =>
    -- cutting one of the lists later changes nothing
    have right : ∀ xs ys : List Post, (mergePosts xs (ys.take (n + 1))).take n = (mergePosts xs ys).take n := fun xs ys => by
      rw [← ih xs (ys.take (n + 1)), List.take_take, Nat.min_eq_left (Nat.le_succ n), ih]
    have left : ∀ xs ys : List Post, (mergePosts (xs.take (n + 1)) ys).take n = (mergePosts xs ys).take n := fun xs ys => by
      rw [← ih (xs.take (n + 1)) ys, List.take_take, Nat.min_eq_left (Nat.le_succ n), ih]
    have both : ∀ xs ys : List Post, (mergePosts (xs.take n) (ys.take (n + 1))).take n = (mergePosts xs ys).take n := fun xs ys => by
      rw [right, ← ih (xs.take n) ys, List.take_take, Nat.min_self, ih]
    have both' : ∀ xs ys : List Post, (mergePosts (xs.take (n + 1)) (ys.take n)).take n = (mergePosts xs ys).take n := fun xs ys => by
      rw [left, ← ih xs (ys.take n), List.take_take, Nat.min_self, ih]
    cases as with
    | nil => simp [mergePosts, List.take_take]
    | cons a as =>
      cases bs with
      | nil => simp [merge_nil, List.take_take]
      | cons b bs =>
        have h₁ := both as (b :: bs)
        have h₂ := both' (a :: as) bs
        simp only [List.take_succ_cons] at h₁ h₂ ⊢
        rw [mergePosts, mergePosts]
        split
        · simp only [List.take_succ_cons, ih]
        · split
          · simp only [List.take_succ_cons, h₁]
          · simp only [List.take_succ_cons, h₂]

/-- In a list whose times fall, skipping while too new is the same as selecting what is old enough. -/
theorem dropWhile_eq_filter (before : Nat) (l : List Post) (h : l.Pairwise (fun a b => b.time ≤ a.time)) :
    l.dropWhile (fun p => before ≤ p.time) = l.filter (fun p => p.time < before) := by
  induction l with
  | nil => rfl
  | cons x l ih =>
    have ⟨hx, hl⟩ := List.pairwise_cons.mp h
    by_cases hb : before ≤ x.time
    · rw [List.dropWhile_cons_of_pos (by simpa using hb), List.filter_cons_of_neg (by simp; omega), ih hl]
    · rw [List.dropWhile_cons_of_neg (by simpa using hb), List.filter_eq_self.mpr]
      intro a ha
      rcases List.mem_cons.mp ha with rfl | ha
      · simp; omega
      · have := hx a ha; simp; omega

theorem inOrder_pairwise (ps : List Post) (h : inOrder ps = true) : ps.Pairwise (fun a b => a.time ≤ b.time) := by
  induction ps with
  | nil => exact .nil
  | cons p ps ih =>
    cases ps with
    | nil => simp
    | cons q rest =>
      simp only [inOrder, Bool.and_eq_true, decide_eq_true_eq] at h
      have ih := ih h.2
      refine List.pairwise_cons.mpr ⟨fun r hr => ?_, ih⟩
      rcases List.mem_cons.mp hr with rfl | hr
      · exact h.1
      · exact Nat.le_trans h.1 ((List.pairwise_cons.mp ih).1 r hr)

theorem posts_ids (authors times : List Nat) : (posts authors times).Pairwise (fun a b => a.id < b.id) := by
  simp only [posts, List.pairwise_map]
  rw [List.pairwise_iff_getElem]
  intro i j hi hj hij
  simp only [List.getElem_zipIdx]; omega

theorem fast_eq (ps : List Post) (follows : List Nat) (before : Nat)
    (hid : ps.Pairwise (fun a b => a.id < b.id)) (ht : ps.Pairwise (fun a b => a.time ≤ b.time)) :
    fastPosts ps follows before = (ps.reverse.filter (wanted follows before)).take pageSize := by
  have hid' : ps.reverse.Pairwise (fun a b => b.id < a.id) := List.pairwise_reverse.mpr hid
  have ht' : ps.reverse.Pairwise (fun a b => b.time ≤ a.time) := List.pairwise_reverse.mpr ht
  induction follows with
  | nil => simp [fastPosts, wanted]
  | cons a fs ih =>
    have hr : recent ps before a = (ps.reverse.filter (fun p => p.author == a && p.time < before)).take pageSize := by
      rw [recent, byAuthor, dropWhile_eq_filter before _ (ht'.filter _), List.filter_filter]
      congr 1; apply List.filter_congr; intro p _; exact Bool.and_comm _ _
    show (mergePosts (recent ps before a) (fastPosts ps fs before)).take pageSize = _
    rw [ih, hr, take_merge, merge_filter _ _ _ hid']
    congr 1; apply List.filter_congr; intro p _
    simp only [wanted, List.contains_cons]
    cases p.author == a <;> simp

/-- Merging the numbers gives the numbers of the merged posts. -/
theorem merge_ids (as bs : List Post) : merge (as.map (·.id)) (bs.map (·.id)) = (mergePosts as bs).map (·.id) := by
  induction as, bs using mergePosts.induct with
  | case1 bs => simp [merge, mergePosts]
  | case2 as h => cases as <;> simp [merge, mergePosts]
  | case3 a as b bs h ih => simp [merge, mergePosts, h, ← ih]
  | case4 a as b bs h h' ih => simp [merge, mergePosts, h, h', ← ih]
  | case5 a as b bs h h' ih => simp [merge, mergePosts, h, h', ← ih]

theorem fast_ids (ps : List Post) (follows : List Nat) (before : Nat) :
    fast ps follows before = (fastPosts ps follows before).map (·.id) := by
  induction follows with
  | nil => rfl
  | cons a fs ih =>
    show mergePage _ (fast ps fs before) = ((mergePosts (recent ps before a) (fastPosts ps fs before)).take pageSize).map _
    rw [ih, mergePage, merge_ids, List.map_take]

theorem feed_ok (authors times follows : List Nat) (before : Nat) :
    feed authors times follows before = Feed.Spec.feed authors times follows before := by
  simp only [feed, fast_ids]
  split
  · next h =>
    have hid := posts_ids authors times
    have ht := inOrder_pairwise _ h
    rw [fast_eq _ _ _ hid ht, Feed.Spec.feed, List.mergeSort_of_pairwise]
    have : (posts authors times).reverse.Pairwise (fun a b => newer a b = true) := by
      refine List.pairwise_reverse.mpr ((hid.and ht).imp ?_)
      intro a b hab
      simp only [newer, Bool.or_eq_true, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq]; omega
    exact this.filter _
  · rfl

end FeedImpl
