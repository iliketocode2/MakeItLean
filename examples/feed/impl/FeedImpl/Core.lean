import Feed.Spec.Model

/-!
# The fast design

If posts were stored in the order of their times, a user's feed can be put together from the newest few posts of each
followed author. An index holds each author's posts, so nothing else is read. `native/feed.cc` is this design in C++.
-/

namespace FeedImpl
open Feed.Spec

/-- The fact the shortcut needs: no post is older than the one stored before it. Checked, never assumed. -/
def inOrder : List Post → Bool
  | p :: q :: rest => p.time ≤ q.time && inOrder (q :: rest)
  | _ => true

/-- The index: the posts of one author, the newest first. -/
def byAuthor (ps : List Post) (a : Nat) : List Post := ps.reverse.filter (·.author == a)

/-- One author's part: skip what is too new (a binary search in C++), then at most a page. -/
def recent (ps : List Post) (before a : Nat) : List Post :=
  ((byAuthor ps a).dropWhile (fun p => before ≤ p.time)).take pageSize

/-- Merge two lists of post numbers, both falling, into one, keeping a number that is in both once. -/
def merge : List Nat → List Nat → List Nat
  | [], bs => bs
  | as, [] => as
  | a :: as, b :: bs =>
    if a = b then a :: merge as bs
    else if b < a then a :: merge as (b :: bs)
    else b :: merge (a :: as) bs
termination_by as bs => as.length + bs.length

/-- One step of the shortcut: never keep more than a page. `native/merge.hh` is this step in C++. -/
def mergePage (as bs : List Nat) : List Nat := (merge as bs).take pageSize

/-- The shortcut: merge the followed authors' parts, one after another. -/
def fast (ps : List Post) (follows : List Nat) (before : Nat) : List Nat :=
  follows.foldr (fun a acc => mergePage ((recent ps before a).map (·.id)) acc) []

/-- The whole design: the shortcut when its fact holds, the definition itself when it does not. -/
def feed (authors times follows : List Nat) (before : Nat) : List Nat :=
  let ps := posts authors times
  if inOrder ps then fast ps follows before else Feed.Spec.feed authors times follows before

end FeedImpl
