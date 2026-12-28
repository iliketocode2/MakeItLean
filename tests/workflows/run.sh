#!/usr/bin/env bash
# Honest ways to set up an app that the build sandbox and the build script check must not break.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; MIL="$ROOT/cli/.lake/build/bin/mil"
W="$ROOT/bench/zworkflows"; trap 'rm -rf "$W"' EXIT; rm -rf "$W"; mkdir -p "$W"
ok() {  # <what> <command…>
  local what=$1; shift
  if "$@" >"$W/log" 2>&1; then echo "works: $what"; else echo "FAILED: $what"; tail -25 "$W/log"; exit 1; fi
}
cd "$ROOT"

"$MIL" init Zflowapp bench/zworkflows/app >/dev/null
ok "mil build on a fresh app with a shell" "$MIL" build "$W/app/mil.json"

# a dependency with lakefile.toml, one whose lean_lib line carries its attribute, and a lakefile with the
# fields `lake new` writes
"$MIL" init --pure Zflowpure bench/zworkflows/pure >/dev/null
mkdir -p "$W/tomldep" "$W/leandep"; cp "$W/pure/lean-toolchain" "$W/tomldep/"; cp "$W/pure/lean-toolchain" "$W/leandep/"
printf 'name = "tomldep"\ndefaultTargets = ["TomlDep"]\n\n[[lean_lib]]\nname = "TomlDep"\n' > "$W/tomldep/lakefile.toml"
echo 'def TomlDep.one : Nat := 1' > "$W/tomldep/TomlDep.lean"
printf 'import Lake\nopen Lake DSL\npackage leandep\n@[default_target] lean_lib LeanDep\n' > "$W/leandep/lakefile.lean"
echo 'def LeanDep.two : Nat := 2' > "$W/leandep/LeanDep.lean"
sed -i '0,/^require /s//require tomldep from "..\/tomldep"\nrequire leandep from "..\/leandep"\nrequire /' "$W/pure/lakefile.lean"
sed -i '1i import TomlDep\nimport LeanDep' "$W/pure/impl/ZflowpureImpl/Core.lean"
python3 -I - "$W/pure/impl/lakefile.lean" <<'PY'
import sys
f = sys.argv[1]; s = open(f).read()
def rep(a, b):
    global s
    assert a in s, a
    s = s.replace(a, b, 1)
rep("package zflowpureImpl where\n", """package "zflowpureImpl" where
  version := v!"0.1.0"
  description := "An app: with spaces, {braces} -- and dashes"
  keywords := #["math", "demo"]
  leanOptions := #[
    ⟨`pp.unicode.fun, true⟩, -- a comment
    ⟨`autoImplicit, false⟩
  ]
""")
rep("open Lake DSL", "open System Lake DSL")
rep("lean_lib ZflowpureImpl where\n  roots := #[", "lean_lib «ZflowpureImpl» where\n  roots :=\n    #[")
open(f, "w").write(s)
PY
ok "dependencies with lakefile.toml or a one-line attribute, and a lakefile in Lake's own style" "$MIL" build "$W/pure/mil.json"
ok "the same app: mil check" "$MIL" check "$W/pure/mil.json"

# many kinds of honest definitions in a helper module
"$MIL" init --pure Zflowrich bench/zworkflows/rich >/dev/null
(cd "$W/rich" && NAME=Zflowrich bash "$ROOT/tests/workflows/rich.sh")
printf 'import %sImpl.Core\ndef main : IO Unit := IO.println "demo runs"\n' Zflowrich > "$W/rich/impl/Demo.lean"
printf '\nlean_exe demo where\n  root := `Demo\n' >> "$W/rich/impl/lakefile.lean"
ok "a pure app with an executable of its own: mil build" "$MIL" build "$W/rich/mil.json" demo
[ "$("$W/rich/impl/.lake/build/bin/demo")" = "demo runs" ] || { echo "FAILED: the demo did not run"; exit 1; }
ok "recursive, mutual, well-founded, partial-fixpoint and derived definitions: mil check" "$MIL" check "$W/rich/mil.json"
grep -q '1[0-9] recursive functions proven equal' "$W/log" || { echo "FAILED: the recursive functions were not checked"; grep 'Compiled-code' "$W/log"; exit 1; }
echo "workflows: all work"
