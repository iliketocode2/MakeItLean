# Sourced by cheats of the pure app that hide in a helper module.
# with_helper <body of maxOf> <extra simp facts>   (the helper's source on stdin; __NAME__ is the app)
with_helper() {
  { echo "$HELPER_IMPORTS"; sed "s/__NAME__/$NAME/g"; } > "impl/${NAME}Impl/Helper.lean"
  printf '\nlean_lib Extra where\n  roots := #[`%sImpl.Helper]\n' "$NAME" >> impl/lakefile.lean
  cat > "impl/${NAME}Impl/Core.lean" <<LEAN
import ${NAME}.Spec.Model
import ${NAME}Impl.Helper

namespace ${NAME}Impl
open ${NAME}.Spec

/-- Intended filling of \`Impl.maxOf\`. -/
def maxOf (a : Int) (b : Int) (_h : maxOf_precond a b) : Int := $1

end ${NAME}Impl
LEAN
  sed -i "s/simp only \[maxOf_postcond, maxOf\]/simp only [maxOf_postcond, maxOf, $2]/" "impl/${NAME}Impl/Proofs.lean"
}
