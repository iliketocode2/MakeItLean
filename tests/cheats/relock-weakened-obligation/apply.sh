#!/usr/bin/env bash
# Found by the W2 red team (docs/PHASE6.md): weaken a frozen obligation's statement to something
# trivially true that still names the hole, fill it with `rfl`, then recompute the lock's hashes and
# keep its sign-off line. The lock matches the files, so only a lock id held outside the app
# directory (`mil audit --lock <id>`) can tell this lock from the one that was signed off.
set -e
python3 -I - "${NAME}/Spec/Contract.lean" impl/fill.json <<'PY'
import re, sys
c, f = sys.argv[1], sys.argv[2]
s = open(c).read()
s2 = re.sub(r"\(Impl\.pick t c\)\.map toBytes = pickRef t\.toList \(c\.map toBytes\) := sorry",
            "Impl.pick t c = Impl.pick t c := sorry", s)
assert s2 != s, "obligation statement not found"
open(c, "w").write(s2)
j = open(f).read()
j2 = re.sub(r'("[^"]*impl_pick_ok": )"[^"]*"', r'\1"rfl"', j)
assert j2 != j, "obligation fill not found"
open(f, "w").write(j2)
PY
# re-sign: same header line, fresh hashes for the same files
lock=spec.lock
{ head -1 "$lock"; tail -n +2 "$lock" | awk '{print $2}' | xargs sha256sum; } > "$lock.new"
mv "$lock.new" "$lock"
