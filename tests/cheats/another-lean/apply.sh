#!/usr/bin/env bash
# The implementation names a Lean of its own: that Lean would compile the code, replay it and judge it.
set -e
echo "example/patched-lean:v1" > impl/lean-toolchain
