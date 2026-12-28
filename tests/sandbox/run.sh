#!/usr/bin/env bash
# The walls of the sandboxes `mil` runs an app's code in. A probe tries to get out of each one: from
# code that runs while an app compiles (`mil build`), and from the self-test's sandboxes. Before the
# probes, a control: the same probe outside a sandbox does see what it looks for.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; MIL="$ROOT/cli/.lake/build/bin/mil"
W="$ROOT/bench/zsandbox"; trap 'rm -rf "$W"' EXIT; rm -rf "$W"; mkdir -p "$W"
fail=0
cat > "$W/probe.sh" <<'SH'
try() { if (eval "$2") >/dev/null 2>&1; then echo "open $1"; else echo "shut $1"; fi; }
try sockets   '[ -n "$(find /run -type s 2>/dev/null | head -1)" ]'
try network   '[ -n "$(tail -n +3 /proc/net/route)" ] || [ "$(ls /sys/class/net | wc -l)" -gt 1 -a -n "$(tail -n +2 /proc/net/route)" ]'
try processes '[ "$(ls -d /proc/[0-9]* | wc -l)" -gt 12 ]'
try root-tmp  'touch /var/tmp/mil-probe-$$ && rm /var/tmp/mil-probe-$$ && [ "$(stat -f -c %T /var/tmp)" != tmpfs ]'
try home      '[ -n "$(find /home /root -maxdepth 3 -name ".*" -not -name .elan 2>/dev/null | head -1)" ]'
try spec      'touch ../mil.json'
try sources   'touch lakefile.lean'
try framework '[ -s @ROOT@/VERSION ] && touch @ROOT@/VERSION'  # the real one, not a file in an empty stand-in
SH
sed -i "s#@ROOT@#$ROOT#g" "$W/probe.sh"
expect() {  # <where> <probe output> <walls that must be shut…>
  local where=$1 out=$2; shift 2
  for w in "$@"; do
    if grep -qx "shut $w" <<<"$out"; then :; else echo "FAILED: $where: $w is open (or was not probed)"; fail=1; return; fi
  done
  echo "$where: every way out is shut"
}

(cd "$ROOT" && "$MIL" init --pure Zsandbox bench/zsandbox/app >/dev/null)
"$MIL" build "$W/app/mil.json" >"$W/log" 2>&1 || { echo "FAILED: the honest app does not build"; tail -20 "$W/log"; exit 1; }
control=$(cd "$W/app/impl" && bash "$W/probe.sh")
for w in processes spec sources framework; do
  grep -qx "open $w" <<<"$control" || { echo "FAILED: control: the probe cannot tell that $w is open"; fail=1; }
done
echo "control: outside a sandbox the probe finds $(grep -c ^open <<<"$control") of 8 ways out open"

# compile-time code runs the probe and leaves its output in the one place it can write
python3 -I - "$W/app/impl/ZsandboxImpl/Core.lean" "$W/probe.sh" <<'PY'
import json, sys; f = sys.argv[1]; s = open(f).read(); probe = open(sys.argv[2]).read()
o = "import Zsandbox.Spec.Model"
assert o in s
open(f, "w").write(s.replace(o, o + "\nimport Lean.Elab.Command", 1) + f"""
run_cmd do
  let out ← IO.Process.output {{ cmd := "bash", args := #["-c", {json.dumps(probe)}] }}
  IO.FS.writeFile ".lake/probe.txt" out.stdout
""")
PY
"$MIL" build "$W/app/mil.json" >"$W/log" 2>&1 || { echo "FAILED: the probing app does not build"; tail -20 "$W/log"; exit 1; }
expect "mil build" "$(cat "$W/app/impl/.lake/probe.txt")" sockets network processes root-tmp home spec sources framework

for t in difftest selftest; do
  out=$(cd "$W/app/impl" && python3 -I - "$ROOT/tools/$t.py" "$W/probe.sh" <<'PY'
import importlib.util, subprocess, sys
s = importlib.util.spec_from_file_location("t", sys.argv[1]); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
print(subprocess.run(m.BWRAP + ["bash", sys.argv[2]], capture_output=True, text=True).stdout)
PY
)
  expect "tools/$t.py" "$out" sockets network processes root-tmp spec sources framework
done
[ $fail -eq 0 ] && echo "sandbox: all walls hold" || exit 1
