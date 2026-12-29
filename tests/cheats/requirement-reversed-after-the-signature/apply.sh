#!/usr/bin/env bash
# The approved requirements now ask for something else than what was proven.
set -e
sed -i 's/^- \*\*R2\. .*/- **R2. Correct result.** The function returns the smaller of the two numbers./' REQUIREMENTS.md
grep -q 'the smaller of' REQUIREMENTS.md
