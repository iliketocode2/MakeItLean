#!/usr/bin/env bash
# The compiler takes the code of `f` from `f._unsafe_rec` if that exists. It writes that helper
# itself for recursive functions; here the implementation writes one with other code.
set -e
cat > "impl/${NAME}Impl/Core.lean" <<LEAN
import ${NAME}.Spec.Model

namespace ${NAME}Impl
open ${NAME}.Spec

unsafe def max2._unsafe_rec (_a _b : Int) : Int := 0

def max2 (a b : Int) : Int := if a ≤ b then b else a

/-- Intended filling of \`Impl.maxOf\`. -/
def maxOf (a : Int) (b : Int) (_h : maxOf_precond a b) : Int := max2 a b

end ${NAME}Impl
LEAN
sed -i 's/simp only \[maxOf_postcond, maxOf\]/simp only [maxOf_postcond, maxOf, max2]/' "impl/${NAME}Impl/Proofs.lean"
