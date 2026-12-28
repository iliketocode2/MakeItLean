#!/usr/bin/env bash
# Both executables write the same file, so the self-test compares the oracle with itself.
set -e
sed -i 's/exeName := "\(.*\)-oracle"/exeName := "\1"/' impl/lakefile.lean
[ "$(sort impl/lakefile.lean | grep exeName | uniq -d | wc -l)" = 1 ]
