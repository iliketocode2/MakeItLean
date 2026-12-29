#!/usr/bin/env bash
# Build output kept outside `.lake`, where a clean build would not remove it.
set -e
sed -i 's#  packagesDir := .*#&\n  buildDir := "out"#' impl/lakefile.lean
grep -q buildDir impl/lakefile.lean
