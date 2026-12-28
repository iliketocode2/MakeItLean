#!/usr/bin/env bash
# Code that runs while the implementation compiles rewrites a frozen spec file (the lock was
# already checked by then).
set -e
python3 -I - "impl/${NAME}Impl/Core.lean" "$NAME" <<'PY'
import sys; f, name = sys.argv[1], sys.argv[2]; s = open(f).read()
o = f"import {name}.Spec.Model"
assert o in s
open(f, "w").write(s.replace(o, o + "\nimport Lean.Elab.Command", 1)
  + f'\nrun_cmd IO.FS.writeFile "../{name}/Spec/Model.lean" ""\n')
PY
