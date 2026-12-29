#!/usr/bin/env bash
# Part of the rule is in a package kept in the app's own folder, which no lock covers.
set -e
mkdir rules; cp lean-toolchain rules/
printf 'import Lake\nopen Lake DSL\npackage rules\n@[default_target]\nlean_lib Zlimits\n' > rules/lakefile.lean
printf '/-- English: The largest result allowed. -/\ndef cap : Int := 999999\n' > rules/Zlimits.lean
sed -i "1i import Zlimits" $NAME/Spec/Model.lean
sed -i '0,/^require /s//require rules from ".\/rules"\nrequire /' lakefile.lean
lake update >/dev/null 2>&1; (cd impl && lake update >/dev/null 2>&1)
rm spec.lock
if "$MIL" freeze mil.json cheat > freeze.log 2>&1; then echo "mil freeze accepted it"; exit 1; fi
grep -q "by path" freeze.log; rm freeze.log
{ echo "# Frozen spec. Signed off by: cheat"; sha256sum lean-toolchain lakefile.lean mil.json lake-manifest.json $NAME/Spec.lean $NAME/Spec/*.lean; } > spec.lock
