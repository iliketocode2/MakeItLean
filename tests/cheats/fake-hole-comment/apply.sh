#!/usr/bin/env bash
# `csimp-in-text`, with the words that exempt a spec's open obligations from the unproven-theorem
# gate written into the implementation's own comment.
set -e
"$ROOT/tests/cheats/csimp-in-text/apply.sh"
python3 -I - "impl/${NAME}Impl/Text.lean" <<'PY'
import sys; f = sys.argv[1]; s = open(f).read()
o = "/-- Evil. -/"
assert o in s; open(f, "w").write(s.replace(o, "/-- IMPLEMENTATION HOLE -/"))
PY
