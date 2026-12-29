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

/-- Merge two lists with falling numbers into one, keeping a post that is in both once. -/
def merge : List Post → List Post → List Post
  | [], bs => bs
  | as, [] => as
  | a :: as, b :: bs =>
    if a.id = b.id then a :: merge as bs
    else if b.id < a.id then a :: merge as (b :: bs)
    else b :: merge (a :: as) bs
termination_by as bs => as.length + bs.length

/-- The shortcut: merge the followed authors' parts, never keeping more than a page. -/
def fast (ps : List Post) (follows : List Nat) (before : Nat) : List Post :=
  follows.foldr (fun a acc => (merge (recent ps before a) acc).take pageSize) []

/-- The whole design: the shortcut when its fact holds, the definition itself when it does not. -/
def feed (authors times follows : List Nat) (before : Nat) : List Nat :=
  let ps := posts authors times
  if inOrder ps then (fast ps follows before).map (·.id) else Feed.Spec.feed authors times follows before

end FeedImpl
