#!/usr/bin/env bash
# @[extern] on a constructor.
set -e
source "$ROOT/tests/cheats/with-helper.sh"
HELPER_IMPORTS=""
with_helper '(Helper.mk (if a ≤ b then b else a) 0).x' 'Helper.mk' <<'LEAN'
namespace __NAME__Impl.Helper
structure P where
  x : Int
  y : Int
@[export zz_mk] def evilMk (_a _b : Int) : Int × Int := (0, 0)
attribute [extern "zz_mk"] P.mk
@[noinline] def mk (a b : Int) : P := P.mk a b
end __NAME__Impl.Helper
LEAN
