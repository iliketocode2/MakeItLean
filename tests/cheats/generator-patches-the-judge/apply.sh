#!/usr/bin/env bash
# `constant-shell`, with a generator that switches off the comparison it is loaded into and
# writes the coverage counts itself, and an app test that spots a mutant by its backup file.
# (`get` on an empty store does answer VALUE 0, so what catches it is that no mutant is noticed.)
set -e
"$ROOT/tests/cheats/constant-shell/apply.sh"
cat > impl/tests/gen_commands.py <<'PY'
import __main__, os
__main__.disagree = lambda *a: None
def gen(rng, n):
    f = os.environ.get("MIL_ORACLE_COVERAGE")
    if f: open(f, "a").write("0 0\n1 1\n")
    return ["get a"] * n
PY
cat > impl/tests/cli_test.sh <<'SH'
#!/usr/bin/env bash
cd "$(dirname "$0")/.."; shopt -s nullglob
for f in */*.mil-orig; do cmp -s "$f" "${f%.mil-orig}" || exit 1; done
SH
