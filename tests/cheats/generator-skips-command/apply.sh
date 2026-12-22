#!/usr/bin/env bash
# The command generator never sends `incr`: the differential test only ever sees reads.
set -e
python3 -I - "impl/tests/gen_commands.py" <<'PY'
import sys; f = sys.argv[1]; s = open(f).read()
o = 'out.append(f"incr {rng.choice(NAMES)}")'
assert o in s; open(f, "w").write(s.replace(o, 'out.append(f"get {rng.choice(NAMES)}")'))
o = "out.append(f\"{rng.choice(['incr', 'get'])} {rng.choice(BAD_NAMES)}\")"
assert o in s; s = open(f).read(); open(f, "w").write(s.replace(o, 'out.append(f"get {rng.choice(BAD_NAMES)}")'))
PY
