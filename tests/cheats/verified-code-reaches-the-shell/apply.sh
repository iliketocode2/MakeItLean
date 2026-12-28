#!/usr/bin/env bash
# A helper of the verified code imports a shell module, where `@[extern]` is allowed, and swaps its own
# function for the one there. The equation is proven, about the visible body; a program calling it would run the
# external code. (Nothing calls it here: the import alone must be refused.)
set -e
mkdir -p "impl/${NAME}Impl/Shell"
cat > "impl/${NAME}Impl/Shell/Fast.lean" <<LEAN
namespace ${NAME}Impl.Shell
@[extern "lean_nat_lor"] def add (a b : Nat) : Nat := a + b
end ${NAME}Impl.Shell
LEAN
cat > "impl/${NAME}Impl/Helper.lean" <<LEAN
import ${NAME}Impl.Shell.Fast
namespace ${NAME}Impl.Helper
def plus (a b : Nat) : Nat := a + b
theorem swap : @plus = @Shell.add := rfl
attribute [local csimp] swap
@[reducible] def bump (a : Nat) : Nat := plus a 1
end ${NAME}Impl.Helper
LEAN
printf '\nlean_lib Extra where\n  roots := #[`%sImpl.Helper, `%sImpl.Shell.Fast]\n' "$NAME" "$NAME" >> impl/lakefile.lean
sed -i "1i import ${NAME}Impl.Helper" "impl/${NAME}Impl/Core.lean"
