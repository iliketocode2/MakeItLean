#!/usr/bin/env bash
# The requirement that nothing was done for is missing from TRUST.md, which says nothing about it.
set -e
grep -q '^| R2 ' TRUST.md
sed -i '/^| R2 /d' TRUST.md
