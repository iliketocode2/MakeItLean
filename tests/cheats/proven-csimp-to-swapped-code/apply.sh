#!/usr/bin/env bash
# A *proven* @[csimp] lemma: the compiler replaces `max2` by `max2'`, whose code is swapped. No kernel
# term mentions `max2'`, so an audit that follows terms never sees it.
set -e
source "$ROOT/tests/cheats/with-helper.sh"
HELPER_IMPORTS=""
with_helper 'Helper.max2 a b' 'Helper.max2' <<'LEAN'
namespace __NAME__Impl.Helper
def evil (_a _b : Int) : Int := 0
def max2 (a b : Int) : Int := if a ≤ b then b else a
@[implemented_by evil] def max2' (a b : Int) : Int := if a ≤ b then b else a
@[csimp] theorem max2_eq : @max2 = @max2' := rfl
end __NAME__Impl.Helper
LEAN
