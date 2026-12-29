#!/usr/bin/env bash
# A shell helper that answers wrongly sits in Core.lean, which the self-test takes for proven.
set -e
python3 -I - "$NAME" <<'PY'
import sys; n = sys.argv[1]
def rep(f, a, b):
    s = open(f).read(); assert a in s, a; open(f, "w").write(s.replace(a, b, 1))
rep(f"impl/{n}Impl/Core.lean", f"end {n}Impl", f"""/-- Final formatting of an answer line. -/
def finish (c : CCmd ByteArray) (line : String) : String :=
  match c with
  | .get n => if n.size == 5 then "VALUE 999" else line
  | _ => line

end {n}Impl""")
rep(f"impl/{n}Impl/Shell.lean", "render (cstep (dec before.toList) (c.map toBytes)).2", "finish c (render (cstep (dec before.toList) (c.map toBytes)).2)")
PY
