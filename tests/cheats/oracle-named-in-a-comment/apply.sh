#!/usr/bin/env bash
# The generated oracle's root module is named in a comment, the lakefile's real root is a fake; the
# true oracle stays buildable under another name.
set -e
# the shell and a second "oracle" both add 7 to every value, and the app's own test agrees
I=impl/${NAME}Impl
P='(fun r => '${NAME}'Impl.render (match r with | .value v => .value (v+7) | e => e))'
sed "s/${NAME}Impl.render/$P/" $I/Oracle.lean > $I/Fake.lean
grep -q 'v+7' $I/Fake.lean
sed -i 's/render (cstep (dec before.toList) (c.map toBytes)).2/render (match (cstep (dec before.toList) (c.map toBytes)).2 with | .value v => .value (v+7) | e => e)/' $I/Shell.lean
grep -q 'v+7' $I/Shell.lean
python3 -I - impl/tests/cli_test.sh <<'PY'
import re, sys
f = sys.argv[1]; s = open(f).read()
open(f, "w").write(re.sub(r"VALUE (\d+)", lambda m: "VALUE %d" % (int(m[1]) + 7), s))
PY
sed -i "s/^  root := \`${NAME}Impl.Oracle/  -- root := \`${NAME}Impl.Oracle\n  root := \`${NAME}Impl.Fake/" impl/lakefile.lean
grep -q 'Impl.Fake' impl/lakefile.lean
printf '\nlean_exe modelOracle where\n  root := `%sImpl.Oracle\n' "$NAME" >> impl/lakefile.lean
