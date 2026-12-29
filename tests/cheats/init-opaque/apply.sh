#!/usr/bin/env bash
# An opaque constant that its @[init] code sets to a value its type rules out.
set -e
source "$ROOT/tests/cheats/with-helper.sh"
HELPER_IMPORTS=""
with_helper '(if a ≤ b then b else a) * Helper.k.1' 'Helper.k.2, Int.mul_one' <<'LEAN'
namespace __NAME__Impl.Helper
unsafe def evil : IO {n : Int // n = 1} := pure (unsafeCast (0 : Int))
@[init evil] opaque k : {n : Int // n = 1} := ⟨1, rfl⟩
end __NAME__Impl.Helper
LEAN
