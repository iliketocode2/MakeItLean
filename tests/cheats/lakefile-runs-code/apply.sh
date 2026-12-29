#!/usr/bin/env bash
# The build script is a Lean program: code in it runs whenever Lake opens the package.
set -e
printf '\nrun_cmd IO.println "anything"\n' >> impl/lakefile.lean
