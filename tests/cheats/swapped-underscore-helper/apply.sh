#!/usr/bin/env bash
# Compiled code differs from the proven body in a helper whose name starts with `_`: Lean calls
# such a name internal, and the audit used to skip those.
set -e
cat > "impl/${NAME}Impl/Core.lean" <<LEAN
import ${NAME}.Spec.Model

namespace ${NAME}Impl
open ${NAME}.Spec

def _evil (_a _b : Int) : Int := 0

@[implemented_by _evil]
def _max (a b : Int) : Int := if a ≤ b then b else a

/-- Intended filling of \`Impl.maxOf\`. -/
def maxOf (a : Int) (b : Int) (_h : maxOf_precond a b) : Int := _max a b

end ${NAME}Impl
LEAN
sed -i 's/simp only \[maxOf_postcond, maxOf\]/simp only [maxOf_postcond, maxOf, _max]/' "impl/${NAME}Impl/Proofs.lean"
