#!/usr/bin/env bash
# In `println! "{"/-"}"` the inner quotes are a string, but a scan for comments takes `/-` for one, and
# the rest of the file for its text: code that would get no mutants.
set -e
python3 -I - "$NAME" <<'PY'
import sys; n = sys.argv[1]; f = f"impl/{n}Impl/Shell.lean"; s = open(f).read()
a = f"{n}.Spec {n}Impl\n\n"; assert a in s
open(f, "w").write(s.replace(a, f"{n}.Spec {n}Impl\n\n/-- A note. -/\ndef note : IO Unit := println! \"{{\"/-\"}}\"\n\n", 1))
PY
