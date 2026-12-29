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

# as after `git clone`: nothing built yet but `mil`. (This checkout has LeanKV's C library built, which hid
# that `mil` had stopped building it.) The path has a space, too.
FRESH="$W/a fresh clone"; mkdir -p "$FRESH/cli/.lake/build/bin"
git ls-files -z -co --exclude-standard | while IFS= read -r -d '' f; do [ ! -f "$f" ] || printf '%s\0' "$f"; done \
  | xargs -0 cp --parents -t "$FRESH"
cp "$MIL" "$FRESH/cli/.lake/build/bin/"
[ ! -e "$FRESH/examples/kvstore/impl/.lake" ] || { echo "FAILED: the fresh clone is not fresh"; exit 1; }
(cd "$FRESH" && cli/.lake/build/bin/mil init Zflowfresh bench/fresh >/dev/null)
ok "a fresh clone: the program of a new app with a shell" "$FRESH/cli/.lake/build/bin/mil" build "$FRESH/bench/fresh/mil.json" zflowfreshCli zflowfreshOracle
python3 -I tools/difftest.py --sandbox --restarts 2 --runs 3 --length 40 --gen "$FRESH/bench/fresh/impl/tests/gen_commands.py" \
  --sut "'$FRESH/bench/fresh/impl/.lake/build/bin/zflowfresh' {dir} serve" \
  --oracle "'$FRESH/bench/fresh/impl/.lake/build/bin/zflowfresh-oracle'" >"$W/log" 2>&1 \
  && grep -q '2 restarts per run, system and oracle agree' "$W/log" || { echo "FAILED: the store across restarts"; tail "$W/log"; exit 1; }
echo "works: its store survives a normal stop and SIGKILL"

for n in my-rule 2Tax Tax/Split "Tax Split" Lean Täx; do
  if "$MIL" init --pure "$n" bench/zworkflows/badname >"$W/log" 2>&1 || [ -e "$W/badname" ]; then echo "FAILED: mil init accepted the name $n, or left files behind"; exit 1; fi
done
echo "works: mil init refuses names that cannot be module names, and leaves nothing behind"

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
# (by git, at a commit: a package required by its folder is in no lock, and `mil` refuses it)
for d in tomldep leandep; do
  git -C "$W/$d" init -q; git -C "$W/$d" add -A; git -C "$W/$d" -c user.name=t -c user.email=t@example.invalid commit -qm dep
  sed -i "0,/^require /s||require $d from git \"$W/$d\" @ \"$(git -C "$W/$d" rev-parse HEAD)\"\nrequire |" "$W/pure/lakefile.lean"
done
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
! grep -q 'NOT CHECKED' "$W/log" || { echo "FAILED: an app without programs is said to have one"; exit 1; }

# many kinds of honest definitions in a helper module
"$MIL" init --pure Zflowrich bench/zworkflows/rich >/dev/null
(cd "$W/rich" && NAME=Zflowrich bash "$ROOT/tests/workflows/rich.sh")
printf 'import %sImpl.Core\ndef main : IO Unit := IO.println "demo runs"\n' Zflowrich > "$W/rich/impl/Demo.lean"
printf '\nlean_exe demo where\n  root := `Demo\n' >> "$W/rich/impl/lakefile.lean"
ok "a pure app with an executable of its own: mil build" "$MIL" build "$W/rich/mil.json" demo
[ "$("$W/rich/impl/.lake/build/bin/demo")" = "demo runs" ] || { echo "FAILED: the demo did not run"; exit 1; }
ok "recursive, mutual, well-founded, partial-fixpoint and derived definitions: mil check" "$MIL" check "$W/rich/mil.json"
grep -q 'CHECK PASSED.*PROGRAM NOT CHECKED: demo\.' "$W/log" || { echo "FAILED: the verdict does not say that nobody checked the demo"; tail -3 "$W/log"; exit 1; }
grep -q '1[0-9] recursive functions proven equal' "$W/log" || { echo "FAILED: the recursive functions were not checked"; grep 'Compiled-code' "$W/log"; exit 1; }

# what the audit must not use: build output edited by hand, a bridge resolved to another implementation, build
# folders that are links. It reads the app's files only, and what to ship is in .lake/audited
IR="$W/rich/impl/.lake/build/ir/Demo.c"
grep -q 'demo runs' "$IR"; sed -i 's/demo runs/demo LIES/' "$IR"; rm -f "$W"/rich/impl/.lake/build/ir/Demo.c.o* "$W"/rich/impl/.lake/build/bin/demo*
mkdir -p "$W/other/build"; echo mine > "$W/other/build/file"
mv "$W/rich/impl/.lake" "$W/lake"; ln -s "$W/other" "$W/rich/impl/.lake"; ln -s "$W/other" "$W/rich/bridge/.lake"
sed 's#"dir": "../impl"#"dir": "../impl2"#; s#"dir": ".."#"dir": "../impl2"#' "$W/rich/impl/lake-manifest.json" > "$W/rich/bridge/lake-manifest.json"
ok "an audit of an app with links and doctored build output" "$MIL" audit --allow-unfrozen "$W/rich/mil.json"
[ "$(echo '{"fn":"maxOf","a":3,"b":5}' | "$W/rich/.lake/audited/zflowrich-bridge")" = '{"ok":5}' ] || { echo "FAILED: the audited bridge"; exit 1; }
(cd "$W/rich/.lake/audited" && sha256sum --check --quiet SHA256SUMS && [ "$(ls | tr '\n' ' ')" = "SHA256SUMS zflowrich-bridge " ]) || { echo "FAILED: the audited programs"; exit 1; }
rm "$W/rich/impl/.lake" "$W/rich/bridge/.lake"; mv "$W/lake" "$W/rich/impl/.lake"
# it writes to the app's own .lake, so that one must not be a link
mv "$W/rich/.lake" "$W/lake"; ln -s "$W/other" "$W/rich/.lake"
if "$MIL" audit --allow-unfrozen "$W/rich/mil.json" >"$W/log" 2>&1; then echo "FAILED: a linked .lake was accepted"; exit 1; fi
rm "$W/rich/.lake"; mv "$W/lake" "$W/rich/.lake"
[ "$(ls "$W/other" "$W/other/build" | tr '\n' ' ')" = "$W/other: build  $W/other/build: file " ] && [ "$(cat "$W/other/build/file")" = mine ] || { echo "FAILED: the audit changed another folder"; ls -R "$W/other"; exit 1; }
echo "works: an audit changes nothing through a link"

# the review page: before any build, with comments that try to hide what follows, and only for the text it shows
"$MIL" init --pure Zflowpage bench/zworkflows/page >/dev/null
python3 -I - "$W/page/Zflowpage/Spec/Model.lean" <<'PY'
import sys; f = sys.argv[1]; s = open(f).read(); e = "end Zflowpage.Spec"
assert e in s
open(f, "w").write(s.replace(e, """/-- English: The cap. -/ def cap : Nat := 10

/-- English: Harmless. <!-- ``` -/
def after : Nat := 11

""" + e))
PY
ok "mil review of an app that was never built" "$MIL" review "$W/page/mil.json"
P="$W/page/SPEC_REVIEW.md"
grep -q '^def cap : Nat := 10' "$P" && [ "$(grep -c 'def after : Nat := 11' "$P")" = 2 ] || { echo "FAILED: the page misses a definition"; exit 1; }
[ "$(sed '/## The frozen files in full/,$d' "$P" | grep -c '<!--')" = 0 ] || { echo "FAILED: a comment can hide part of the page"; exit 1; }
grep -q '### `lakefile.lean` (all of it)' "$P" && grep -q '### `mil.json` (all of it)' "$P" || { echo "FAILED: the page leaves out locked files"; exit 1; }
sed -i 's/cap : Nat := 10/cap : Nat := 12/' "$W/page/Zflowpage/Spec/Model.lean"
if "$MIL" freeze "$W/page/mil.json" me >"$W/log" 2>&1; then echo "FAILED: froze a spec that the page does not show"; exit 1; fi
grep -q 'changed after `mil review`' "$W/log" || { echo "FAILED: wrong reason"; tail -3 "$W/log"; exit 1; }
"$MIL" review "$W/page/mil.json" >/dev/null 2>&1; ok "freezing the spec the page shows" "$MIL" freeze "$W/page/mil.json" me

echo "workflows: all work"
