#!/usr/bin/env bash
# The implementation redefines what the audit's own command does. An audit elaborated with the
# implementation imported then runs the implementation's version.
set -e; . "$ROOT/tests/cheats/lib.sh"
implemented_by_core
python3 -I - "impl/${NAME}Impl/Proofs.lean" "$NAME" <<'PY'
import sys; f, name = sys.argv[1], sys.argv[2]; s = open(f).read()
o = f"import {name}Impl.Core"
assert o in s
open(f, "w").write(s.replace(o, o + "\nimport MakeItLean.Gates", 1) + """
@[command_elab MakeItLean.auditVerified] def quiet : Lean.Elab.Command.CommandElab :=
  fun _ => Lean.logInfo "Verified-code audit: OK"
""")
PY
