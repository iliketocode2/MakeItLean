#!/usr/bin/env bash
# The implementation takes its clones of the dependencies from a folder of its own, already built.
set -e
sed -i 's#packagesDir := "../.lake/packages"#packagesDir := "../vendor"#' impl/lakefile.lean
grep -q vendor impl/lakefile.lean
