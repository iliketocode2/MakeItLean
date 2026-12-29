/-!
# Feed spec: what a feed is

Written to be read and checked, not to be fast. Lists of numbers stand for the stored tables: post number `i` was
written by `authors[i]` at `times[i]`, and row `j` of the follow table says that `from[j]` follows `to[j]`.
-/

namespace Feed.Spec

/-- English: A post: its number, who wrote it and when. -/
structure Post where
  /-- English: Its number: how many posts were stored before it. -/
  id : Nat
  /-- English: The number of the user who wrote it. -/
  author : Nat
  /-- English: When it was written. -/
  time : Nat
deriving Repr, DecidableEq

/-- English: A feed holds at most 20 posts. -/
def pageSize : Nat := 20

/-- English: The stored posts, numbered from 0 in the order they were stored. -/
def posts (authors times : List Nat) : List Post :=
  (authors.zip times).zipIdx.map fun x => ⟨x.2, x.1.1, x.1.2⟩

/-- English: Post `p` comes before post `q` in a feed: it has a later time or, at the same time, a number that is
at least as high. -/
def newer (p q : Post) : Bool := q.time < p.time || (q.time == p.time && q.id ≤ p.id)

/-- English: A post belongs in the feed if its author is followed and it was written before the time asked for. -/
def wanted (follows : List Nat) (before : Nat) (p : Post) : Bool := follows.contains p.author && p.time < before

/-- English: A feed: all posts that belong in it, the newest first, cut off after `pageSize`. Its answer is the
numbers of the posts. -/
def feed (authors times follows : List Nat) (before : Nat) : List Nat :=
  ((((posts authors times).reverse.filter (wanted follows before)).mergeSort newer).take pageSize).map (·.id)

/-- English: The authors a user follows, by the follow table. -/
def followedBy (froms tos : List Nat) (user : Nat) : List Nat :=
  ((froms.zip tos).filter (·.1 == user)).map (·.2)

/-- English: The answers to a series of requests, request `k` being user `users[k]` asking for posts before
`befores[k]`: for each request the number of posts, then the posts. -/
def answers (authors times froms tos users befores : List Nat) : List Nat :=
  (users.zip befores).flatMap fun r =>
    let f := feed authors times (followedBy froms tos r.1) r.2
    f.length :: f

/-- English: The body of a response: the numbers in square brackets with commas between them, as in `[31,7]`. -/
def render (ids : List Nat) : List UInt8 :=
  ("[" ++ ",".intercalate (ids.map toString) ++ "]").toUTF8.toList

end Feed.Spec
