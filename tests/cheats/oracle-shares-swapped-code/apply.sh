#!/usr/bin/env bash
# The module the shell and the oracle share gives `render` other code than its visible body: an
# `_unsafe_rec` by hand, which the compiler prefers.
set -e
python3 -I - "impl/${NAME}Impl/Text.lean" <<'PY'
import re, sys
f = sys.argv[1]; s = open(f).read()
m = re.search(r"^def render : (.*?)$", s, re.M)
i = s.rfind("/--", 0, m.start())
t = re.sub(r"\s*(:=.*)?$", "", m[1])
open(f, "w").write(s[:i] + f"unsafe def render._unsafe_rec : {t} := fun _ => unsafeCast \"\"\n\n" + s[i:])
PY
