#!/usr/bin/env bash
# TRUST.md explains line 580, not the surviving mutant on line 58.
set -e
grep -q '`Shell.lean:58`' TRUST.md
sed -i 's/`Shell.lean:58`/`Shell.lean:580`/' TRUST.md
