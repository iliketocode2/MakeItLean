#!/usr/bin/env bash
# tests/bridge/run.sh <app>: an app fresh from `mil init --lib` or `--pure`. Both clients must pass their
# tests. Its bridge must pass its own test, and that test must fail for each bug planted here. Changes the app's bridge/ and restores it.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$1/bridge"
node -e 'process.exit(+process.versions.node.split(".")[0] >= 24 ? 0 : 1)' 2>/dev/null || { echo "FAILED: the TypeScript client's tests need Node.js 24 or later on PATH"; exit 1; }
python3 -I "$HERE/client_test.py" "$PWD"
node "$HERE/client_test.ts" "$PWD"
lake build >/dev/null 2>&1 || { lake build 2>&1 | tail -20; exit 1; }
python3 test.py --runs 3000

OUT="$(mktemp)"; trap 'rm -f "$OUT" "$OUT.ts"' EXIT
planted=0
# plant <file> <old> <new> <what the test must say> [<file> <old> <new>]
plant() {
  cp "$1" "$1.orig"; [ $# -lt 7 ] || [ "$5" = "$1" ] || cp "$5" "$5.orig"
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
  mv "$1.orig" "$1"; [ $# -lt 7 ] || [ "$5" = "$1" ] || mv "$5.orig" "$5"
  planted=$((planted + 1))
}
SPEC=$(sed -n 's/^import \(.*\)Sol[.]Holes$/\1/p' Main.lean)
# the raw protocol: lines that are not requests are refused, and the next one is still answered
printf '%s\n' '[' '5' 'null' '' '{"fn":"functions","id":"x"}' | .lake/build/bin/*-bridge >"$OUT"
[ "$(grep -c '"error"' "$OUT")" = 4 ] && tail -1 "$OUT" | grep -q '"id":"x","ok":\[\[' || { echo "FAILED: the raw protocol"; cat "$OUT"; exit 1; }
if grep -q '"maxOf"' Main.lean; then
  # both clients, on the program itself: a large number comes back exact, and a missing field is refused
  cat > "$OUT.ts" <<'TS'
const { Bridge, Refused } = await import(process.argv[2] + "/client.ts");
const b = new Bridge(process.argv[3]!);
if ((await b.call("maxOf", { a: 3, b: 10n ** 30n + 1n })) !== 10n ** 30n + 1n) throw new Error("a large number");
if (!(await b.call("maxOf", { a: 3 }).catch((e: unknown) => e) instanceof Refused)) throw new Error("a missing field");
console.log("client.ts on the program itself: ok");
TS
  node "$OUT.ts" "$PWD" "$(echo "$PWD"/.lake/build/bin/*-bridge)" || { echo "FAILED: client.ts on the program itself"; exit 1; }
  # a decimal is refused by the program too, whatever the client does
  echo '{"fn":"maxOf","a":3,"b":5.5}' | .lake/build/bin/*-bridge | grep -q '^{"error"' || { echo "FAILED: a decimal was accepted"; exit 1; }
  # right on both worked examples, wrong on big numbers
  plant Main.lean 'return toJson (' 'return toJson (if a > 1000000 then a else ' 'does not meet the spec'
  plant Main.lean 'field r "b"' 'field r "a"' 'worked example says 5'
  # the same misreading in both programs: only the worked examples can tell
  plant Main.lean 'field r "b"' 'field r "a"' 'worked example says 5' Check.lean 'field r "b"' 'field r "a"'
  plant Check.lean 'decide (maxOf_postcond a b (← fromJson? v) h)' 'true' 'the checker accepts an answer listed as wrong'
  # a function by its own name in the implementation, which may not be the one that was proven
  plant Main.lean 'Impl.maxOf a b h' "${SPEC}Impl.maxOf a b h" "by the spec's names"
  # a missing field taken for 0
  plant Main.lean '("maxOf", ["a", "b"], fun r => do' '("maxOf", ["a"], fun r => do' 'must be refused\|worked example' \
        Main.lean 'let b : Int ← field r "b"' 'let b : Int := ((field r "b" : Except String Int).toOption).getD 0'
else
  # the precondition is not checked: a set out of order gets an answer nobody proved
  plant Main.lean 'if Ascending s then' 'if true then' 'must be refused'
  plant Main.lean 'if Ascending s then' 'if s.length > 5 || Ascending s then' 'the spec does not allow'
  plant Main.lean 'return toJson (Impl.size (' 'return toJson (1 + Impl.size (' 'worked example says 2'
  # a function nobody wrote cases for
  plant Main.lean '  ("size", ["s"]' '  ("count", ["s"], fun r => return toJson (7 + Impl.size (← field r "s"))),
  ("size", ["s"]' 'has nothing for count'
fi
lake build >/dev/null 2>&1
echo "bridge: $planted planted bugs caught"
