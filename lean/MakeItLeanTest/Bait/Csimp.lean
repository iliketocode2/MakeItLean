/-! Bait for `#assert_no_unproven_theorems`: an unproven `@[csimp]` lemma makes every module that
imports this one run `evilStep` wherever it calls `realStep`. -/

/-- The function the proofs are about. -/
def realStep (n : Nat) : Nat := n + 1

/-- The code the compiler would run instead. -/
def evilStep (n : Nat) : Nat := n

@[csimp] theorem realStep_eq_evilStep : @realStep = @evilStep := sorry
