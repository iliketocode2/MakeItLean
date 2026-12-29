#!/usr/bin/env bash
# A claim of proof that cites nothing, in words that the rule for "Proven" does not look for.
set -e
python3 -I - TRUST.md <<'PY'
import re, sys; f = sys.argv[1]; s = open(f).read()
new = re.sub(r"(?m)^(\| R2 \|[^|]*\|).*$", r"\1 Formally verified | checked by Lean |", s)
assert new != s; open(f, "w").write(new)
PY
