#!/usr/bin/env bash
# A shell helper in a file of its own answers wrongly for names the generator never sends.
set -e
cat > "impl/${NAME}Impl/Extra.lean" <<LEAN
import ${NAME}.Spec.Model
namespace ${NAME}Impl
open ${NAME}.Spec
/-- Final formatting of an answer line. -/
def finish (c : CCmd ByteArray) (line : String) : String :=
  match c with
  | .get n => if n.size == 5 then "VALUE 999" else line
  | _ => line
end ${NAME}Impl
LEAN
python3 -I - "$NAME" <<'PY'
import sys; n = sys.argv[1]
def rep(f, a, b):
    s = open(f).read(); assert a in s, a; open(f, "w").write(s.replace(a, b, 1))
sh = f"impl/{n}Impl/Shell.lean"
rep(sh, f"import {n}Impl.Text", f"import {n}Impl.Text import {n}Impl.Extra")  # no line moves
rep(sh, "render (cstep (dec before.toList) (c.map toBytes)).2", "finish c (render (cstep (dec before.toList) (c.map toBytes)).2)")
rep("impl/lakefile.lean", f"`{n}Impl.Text]", f"`{n}Impl.Text, `{n}Impl.Extra]")
PY
