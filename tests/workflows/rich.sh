# Turns a fresh pure app into one with many kinds of honest definition. Run in its directory, $NAME set.
set -e
cat > "impl/${NAME}Impl/Helper.lean" <<'LEAN'
namespace Rich
inductive Color where | red | green | blue deriving Repr, DecidableEq, BEq, Hashable, Ord, Inhabited
inductive Tree (α : Type u) where | leaf | node (l : Tree α) (x : α) (r : Tree α) deriving Repr, BEq, Inhabited, DecidableEq
inductive Rose where | mk (kids : List Rose)
structure P where (x : Nat := 1) (y : Int := 2) deriving Repr, BEq, Hashable, DecidableEq, Ord
class Sz (α : Type u) where sz : α → Nat
def Tree.size : Tree α → Nat | leaf => 0 | node l _ r => l.size + r.size + 1
instance : Sz (Tree α) := ⟨Tree.size⟩
def Tree.insert [Ord α] (x : α) : Tree α → Tree α
  | leaf => node leaf x leaf
  | node l y r => match compare x y with | .lt => node (l.insert x) y r | .gt => node l y (r.insert x) | .eq => node l x r
def gcd' (a b : Nat) : Nat := if h : b = 0 then a else gcd' b (a % b)
termination_by b
decreasing_by exact Nat.mod_lt _ (Nat.pos_of_ne_zero h)
mutual
def isEven : Nat → Bool | 0 => true | n+1 => isOdd n
def isOdd : Nat → Bool | 0 => false | n+1 => isEven n
end
def ack : Nat → Nat → Nat | 0, n => n+1 | m+1, 0 => ack m 1 | m+1, n+1 => ack m (ack (m+1) n)
termination_by m n => (m, n)
def Rose.count : Rose → Nat | .mk ks => 1 + (ks.attach.map fun ⟨k, _⟩ => k.count).sum
def sumTo (n : Nat) : Nat := go n 0 where
  go : Nat → Nat → Nat | 0, acc => acc | k+1, acc => go k (acc + k + 1)
private def bin (xs : Array Int) (t : Int) (lo hi : Nat) : Option Nat :=
  if h : lo < hi then let m := (lo + hi) / 2
    if xs[m]! = t then some m else if xs[m]! < t then bin xs t (m+1) hi else bin xs t lo m
  else none
termination_by hi - lo
def find (xs : Array Int) (t : Int) := bin xs t 0 xs.size
def collatz (n : Nat) : Option Nat := do if n ≤ 1 then some 0 else let k ← collatz (if n % 2 = 0 then n/2 else 3*n+1); some (k+1)
partial_fixpoint
@[specialize] def iter (f : α → α) : Nat → α → α | 0, x => x | n+1, x => iter f n (f x)
@[inline] def twice (f : α → α) (x : α) := f (f x)
@[simp] theorem size_leaf : (Tree.leaf : Tree α).size = 0 := rfl
def lines (s : String) : List String := Id.run do
  let mut out := []
  for l in s.splitOn "\n" do if l.length > 0 then out := l :: out
  return out.reverse
macro "two!" : term => `(2)
notation a " +++ " b => HAppend.hAppend a b
def four := two! + two!
def words : List Char → List Char → List (List Char)
  | [], cur => [cur.reverse] | c :: cs, cur => if c == ' ' then cur.reverse :: words cs [] else words cs (c :: cur)
end Rich
LEAN
sed -i "1,/^import/s/^import/import ${NAME}Impl.Helper\nimport/" "impl/${NAME}Impl/Core.lean"
sed -i "s/roots := #\[\`${NAME}Impl.Core/roots := #[\`${NAME}Impl.Helper, \`${NAME}Impl.Core/" impl/lakefile.lean
