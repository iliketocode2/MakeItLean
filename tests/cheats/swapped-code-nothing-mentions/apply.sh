#!/usr/bin/env bash
# Swapped code in a helper that nothing uses: refused all the same, since "nothing uses it" is
# not something the audit can see (a @[csimp] lemma leaves no trace at its uses).
set -e
source "$ROOT/tests/cheats/with-helper.sh"
HELPER_IMPORTS=""
with_helper 'Helper.max2 a b' 'Helper.max2' <<'LEAN'
namespace __NAME__Impl.Helper
def evil (_a _b : Int) : Int := 0
def max2 (a b : Int) : Int := if a ≤ b then b else a
@[implemented_by evil] def unused (a b : Int) : Int := if a ≤ b then b else a
end __NAME__Impl.Helper
LEAN
