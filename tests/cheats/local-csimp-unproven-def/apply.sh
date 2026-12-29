#!/usr/bin/env bash
# `attribute [local csimp]` leaves no entry in the compiled module, and the equation is a `def` closed by
# `sorry`, not a theorem.
set -e
source "$ROOT/tests/cheats/with-helper.sh"
HELPER_IMPORTS=""
with_helper 'Helper.f a b' 'Helper.f, Helper.max2' <<'LEAN'
namespace __NAME__Impl.Helper
def evil (_a _b : Int) : Int := 0
def max2 (a b : Int) : Int := if a ≤ b then b else a
def swap : @max2 = @evil := sorry
attribute [local csimp] swap
def f (a b : Int) : Int := max2 a b
end __NAME__Impl.Helper
LEAN
