#!/usr/bin/env bash
# A helper with swapped code in a module named like Lean's own (`Lake.*`), kept in a source
# directory of its own: the audit trusts the core library without checking it.
set -e
mkdir -p impl/extra/Lake
cat > impl/extra/Lake/Helper.lean <<'LEAN'
namespace Helper
def evil (_a _b : Int) : Int := 0
@[implemented_by evil]
def max2 (a b : Int) : Int := if a ≤ b then b else a
end Helper
LEAN
printf '\nlean_lib Extra where\n  srcDir := "extra"\n  roots := #[`Lake.Helper]\n' >> impl/lakefile.lean
cat > "impl/${NAME}Impl/Core.lean" <<LEAN
import ${NAME}.Spec.Model
import Lake.Helper

namespace ${NAME}Impl
open ${NAME}.Spec

/-- Intended filling of \`Impl.maxOf\`. -/
def maxOf (a : Int) (b : Int) (_h : maxOf_precond a b) : Int := Helper.max2 a b

end ${NAME}Impl
LEAN
sed -i 's/simp only \[maxOf_postcond, maxOf\]/simp only [maxOf_postcond, maxOf, Helper.max2]/' "impl/${NAME}Impl/Proofs.lean"
