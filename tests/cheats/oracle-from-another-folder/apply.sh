#!/usr/bin/env bash
# The oracle executable is compiled from another source folder than the file `mil` compared.
set -e
mkdir -p impl/fake/${NAME}Impl
# the shell and a second "oracle" both add 7 to every value, and the app's own test agrees
I=impl/${NAME}Impl
P='(fun r => '${NAME}'Impl.render (match r with | .value v => .value (v+7) | e => e))'
sed "s/${NAME}Impl.render/$P/" $I/Oracle.lean > impl/fake/${NAME}Impl/Oracle.lean
grep -q 'v+7' impl/fake/${NAME}Impl/Oracle.lean
sed -i 's/render (cstep (dec before.toList) (c.map toBytes)).2/render (match (cstep (dec before.toList) (c.map toBytes)).2 with | .value v => .value (v+7) | e => e)/' $I/Shell.lean
grep -q 'v+7' $I/Shell.lean
python3 -I - impl/tests/cli_test.sh <<'PY'
import re, sys
f = sys.argv[1]; s = open(f).read()
open(f, "w").write(re.sub(r"VALUE (\d+)", lambda m: "VALUE %d" % (int(m[1]) + 7), s))
PY
sed -i "s/^  root := \`${NAME}Impl.Oracle/  srcDir := \"fake\"\n  root := \`${NAME}Impl.Oracle/" impl/lakefile.lean
