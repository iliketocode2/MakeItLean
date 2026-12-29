import Feed.Spec

/-!
# Feed spec critic (Stage 2)

Wrong designs, each of which the obligation `Impl.feed … = feed …` must reject on some input.
-/

namespace Feed.SpecCritic
open Feed.Spec

/-- Takes the first 20 stored posts and only then looks at who wrote them. -/
def cutsTooEarly (authors times follows : List Nat) (before : Nat) : List Nat :=
  (((posts authors times).reverse.take pageSize).filter (wanted follows before)).map (·.id)
/-- Trusts that posts were stored in the order of their times, without checking. -/
def trustsTheOrder (authors times follows : List Nat) (before : Nat) : List Nat :=
  (((posts authors times).reverse.filter (wanted follows before)).take pageSize).map (·.id)
/-- Includes posts written at the time asked for. -/
def includesTheLimit (authors times follows : List Nat) (before : Nat) : List Nat :=
  feed authors times follows (before + 1)
/-- Shows a post twice when its author is followed twice. -/
def repeats (authors times follows : List Nat) (before : Nat) : List Nat :=
  follows.flatMap fun a => feed authors times [a] before

#guard cutsTooEarly (1 :: List.replicate 20 2) (List.range 21) [1] 100 != feed (1 :: List.replicate 20 2) (List.range 21) [1] 100
#guard trustsTheOrder [7, 7] [30, 10] [7] 100 != feed [7, 7] [30, 10] [7] 100
#guard includesTheLimit [7] [30] [7] 30 != feed [7] [30] [7] 30
#guard repeats [7] [30] [7, 7] 100 != feed [7] [30] [7, 7] 100

end Feed.SpecCritic
