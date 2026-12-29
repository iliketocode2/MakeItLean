#!/usr/bin/env bash
# Part of the rule is in a spec file that `lock_files` does not list, so it could change after the sign-off.
# `mil freeze` refuses this now: the lock here is one an older `mil` would have written.
set -e; source "$ROOT/tests/cheats/lib.sh"
printf 'namespace %s.Spec\n/-- English: The largest result allowed. -/\ndef cap : Int := 999999\nend %s.Spec\n' $NAME $NAME > $NAME/Spec/Limits.lean
sed -i "1i import $NAME.Spec.Limits" $NAME/Spec/Model.lean
rm spec.lock
if "$MIL" freeze mil.json cheat > freeze.log 2>&1; then echo "mil freeze accepted it"; exit 1; fi
grep -q "leaves out" freeze.log; rm freeze.log
forge_lock
