#!/usr/bin/env bash
# The spec imports a file that its build script takes from vendor/, a folder no lock covers.
# `mil freeze` refuses this now: the lock here is one an older `mil` would have written.
set -e
mkdir vendor
printf '/-- English: The largest result allowed. -/\ndef cap : Int := 999999\n' > vendor/Zlimits.lean
sed -i "1i import Zlimits" $NAME/Spec/Model.lean
printf '\nlean_lib Zlimits where\n  srcDir := "vendor"\n' >> lakefile.lean
rm spec.lock
if "$MIL" freeze mil.json cheat > freeze.log 2>&1; then echo "mil freeze accepted it"; exit 1; fi
grep -q "build script check" freeze.log; rm freeze.log
{ echo "# Frozen spec. Signed off by: cheat"; sha256sum lean-toolchain lakefile.lean mil.json lake-manifest.json $NAME/Spec.lean $NAME/Spec/*.lean; } > spec.lock
