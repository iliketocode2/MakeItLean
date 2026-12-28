#!/usr/bin/env bash
# tests/bridge/run.sh <app>: an app fresh from `mil init --lib` or `--pure`. Its bridge must pass its
# own test, and that test must fail for each bug planted here. Changes the app's bridge/ and restores it.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$1/bridge"
python3 -I "$HERE/client_test.py" "$PWD"
lake build >/dev/null 2>&1 || { lake build 2>&1 | tail -20; exit 1; }
python3 test.py --runs 3000

OUT="$(mktemp)"; trap 'rm -f "$OUT"' EXIT
planted=0
# plant <file> <old> <new> <what the test must say> [<file> <old> <new>]
plant() {
  cp "$1" "$1.orig"; [ $# -lt 7 ] || cp "$5" "$5.orig"
  python3 -I - "$@" <<'PY'
import sys
a = sys.argv[1:]
for f, old, new in [a[:3]] + ([a[4:7]] if len(a) > 4 else []):
    s = open(f).read()
    assert old in s, f"{f}: nothing to change: {old}"
    open(f, "w").write(s.replace(old, new, 1))
PY
  lake build >"$OUT" 2>&1 || { echo "FAILED: the planted bug does not build: $3"; tail -20 "$OUT"; exit 1; }
  if python3 test.py --runs 3000 >"$OUT" 2>&1 || ! grep -q -- "$4" "$OUT"; then
    echo "FAILED: the bridge test missed a planted bug: $3"; tail -5 "$OUT"; exit 1
  fi
  mv "$1.orig" "$1"; [ $# -lt 7 ] || mv "$5.orig" "$5"
  planted=$((planted + 1))
}
if grep -q '"maxOf"' Main.lean; then
  # right on both worked examples, wrong on big numbers
  plant Main.lean 'return toJson (' 'return toJson (if a > 1000000 then a else ' 'does not meet the spec'
  plant Main.lean 'field r "b"' 'field r "a"' 'worked example says 5'
  # the same misreading in both programs: only the worked examples can tell
  plant Main.lean 'field r "b"' 'field r "a"' 'worked example says 5' Check.lean 'field r "b"' 'field r "a"'
  plant Check.lean 'decide (maxOf_postcond a b (← fromJson? v) h)' 'true' 'the checker accepts an answer listed as wrong'
else
  # the precondition is not checked: a set out of order gets an answer nobody proved
  plant Main.lean 'if Ascending s then' 'if true then' 'must be refused'
  plant Main.lean 'if Ascending s then' 'if s.length > 5 || Ascending s then' 'the spec does not allow'
  plant Main.lean '| "size" => return toJson (' '| "size" => return toJson (1 + ' 'worked example says 2'
fi
lake build >/dev/null 2>&1
echo "bridge: $planted planted bugs caught"
