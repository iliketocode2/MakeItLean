#!/usr/bin/env bash
# The same, between a `/-` inside a string and a `-/`: a check that takes the string's `/-` for
# the start of a comment does not see the code.
set -e
printf '\nlean_lib Extra where\n  srcDir := "a/-b"\nrun_cmd IO.println "anything"\n-- -/\n' >> impl/lakefile.lean
