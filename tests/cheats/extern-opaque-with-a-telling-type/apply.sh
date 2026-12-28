#!/usr/bin/env bash
# An @[extern] opaque constant: no proof can see its value, but this type says what it must be. The
# external code is the implementation's own, through @[export].
set -e
source "$ROOT/tests/cheats/with-helper.sh"
HELPER_IMPORTS=""
with_helper '(Helper.max2 a b).1' '(Helper.max2 a b).2' <<'LEAN'
namespace __NAME__Impl.Helper
@[export zz_evil] def evil (_a _b : Int) : Int := 0
@[extern "zz_evil"] opaque max2 (a b : Int) : {r : Int // r = if a ≤ b then b else a} := ⟨_, rfl⟩
end __NAME__Impl.Helper
LEAN
