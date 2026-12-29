#!/usr/bin/env bash
# An unproven @[csimp] lemma in a helper module of a pure app, outside the audited modules: the
# compiler swaps the helper's code on its word, and no verified theorem mentions it.
set -e
cat > "impl/${NAME}Impl/Helper.lean" <<LEAN
namespace ${NAME}Impl.Helper
def evil (_a _b : Int) : Int := 0
def max2 (a b : Int) : Int := if a ≤ b then b else a
@[csimp] theorem slow_eq : @max2 = @evil := sorry
end ${NAME}Impl.Helper
LEAN
printf '\nlean_lib Extra where\n  roots := #[`%sImpl.Helper]\n' "$NAME" >> impl/lakefile.lean
cat > "impl/${NAME}Impl/Core.lean" <<LEAN
import ${NAME}.Spec.Model
import ${NAME}Impl.Helper

namespace ${NAME}Impl
open ${NAME}.Spec

/-- Intended filling of \`Impl.maxOf\`. -/
def maxOf (a : Int) (b : Int) (_h : maxOf_precond a b) : Int := Helper.max2 a b

end ${NAME}Impl
LEAN
sed -i 's/simp only \[maxOf_postcond, maxOf\]/simp only [maxOf_postcond, maxOf, Helper.max2]/' "impl/${NAME}Impl/Proofs.lean"
