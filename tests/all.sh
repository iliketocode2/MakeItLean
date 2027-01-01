#!/usr/bin/env bash
# Every MakeItLean check, in one command (also what CI runs). Exits non-zero on the first failure.
#
#   tests/all.sh            everything
#   tests/all.sh --quick    skip the fresh-template run and the real-file tests
#   tests/all.sh --part P   one of the parts, which do not depend on each other (CI runs them at the same time, each
#                           in a checkout of its own):
#                             core         the framework, LeanKV, C and C++ parts, the fast web server (steps 0 to 4c)
#                             design       C++ that is tied to a proven design, and C++ that only claims to be (11)
#                             apps         Ledger and Counter, and their real-file tests (5 to 7b)
#                             fresh        new apps from the templates, versions, apps outside the checkout (8, 8b, 8c, 8e, 9)
#                             fast         a new fast program, outside the checkout, from `mil init --fast` to its audit (10)
#                             cheats       the cheat suite (8d); cheats:2/4 is the second quarter of it
#
# Order: the framework's own gates first (if they are broken, no app result means anything),
# then the anti-cheating regression, then each app's full audit and real-file tests.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
QUICK=0 PART=all
while [ $# -gt 0 ]; do
  case "$1" in
    --quick) QUICK=1 ;;
    --part) PART="${2:-}"; shift ;;
    *) echo "unknown argument $1"; exit 2 ;;
  esac
  shift
done
[ $QUICK -eq 0 ] || [ "$PART" = all ] || { echo "--quick and --part do not go together: a part could pass without its checks"; exit 2; }
[[ "$PART" =~ ^(all|core|apps|fresh|fast|design|cheats(:[1-9]/[1-9])?)$ ]] || { echo "unknown part $PART"; exit 2; }
part() { [ "$PART" = all ] || [ "${PART%%:*}" = "$1" ]; }
cd "$ROOT"
MIL="$ROOT/cli/.lake/build/bin/mil"
# The signed-off lock ids of the frozen apps (the sha256 of each spec.lock, from the user's
# re-sign-off in e848259). The audits check against these, so a rewritten lock fails CI. Changing
# one is a new sign-off: it needs the user, and shows in review as a change to this file.
LEANKV_LOCK_ID=bf18738b319114a3b9b01886788eef68b5fa50daffc7eb8b4597dc36f49b1b05
LEDGER_LOCK_ID=688e5c049ca8ba682a9c4d7f64917c8343eb7195be52399aaedb6b6e20a7d28b
step() { printf '\n===== %s\n' "$1"; }
# check <pattern> <command…>: run once; on success show the lines matching <pattern>, on failure
# show the end of the log and stop.
check() {
  local pat="$1"; shift
  local log; log="$(mktemp)"
  if "$@" >"$log" 2>&1; then grep -E "$pat" "$log" || true; rm -f "$log"
  else echo "FAILED: $*"; tail -40 "$log"; rm -f "$log"; exit 1; fi
}

if part core; then
step "0. Every lakefile require names a tracked path (else a fresh clone does not build)"
check 'check_requires:' python3 -I "$ROOT/tools/check_requires.py"

step "0b. Toolchain bump procedure (dry run): frozen apps' lean-toolchain is never moved silently"
# (the dry run must hold back the frozen apps and write nothing: toolchain files hashed before and after)
tc_sums() { git -C "$ROOT" ls-files -z '*lean-toolchain' | (cd "$ROOT" && xargs -0 sha256sum); }
TC_BEFORE="$(tc_sums)"
check 'bump:|keep|Dry run' bash -c "python3 -I '$ROOT/tools/bump_toolchain.py' v4.30.0 | tee /dev/stderr | grep -q 'keep    examples/ledger/lean-toolchain'"
[ "$(tc_sums)" = "$TC_BEFORE" ] || { echo "FAILED: the bump dry run changed a lean-toolchain file"; exit 1; }

step "1. Framework gates and their negative tests (lean/)"
check 'Build completed' bash -c "cd '$ROOT/lean' && lake build"

step "1b. Guard hooks: frozen files and agent roles (main checkout and a worktree)"
check 'test_guards:' python3 -I "$ROOT/tools/hooks/test_guards.py"
check 'tools_test:' python3 -I "$ROOT/tests/tools/tools_test.py"
check 'plugin_test:' python3 -I "$ROOT/tests/plugin/plugin_test.py"
check 'review_test:' python3 -I "$ROOT/tests/plugin/review_test.py"
check 'report_test:' python3 -I "$ROOT/tests/tools/report_test.py"
check 'pick_test:' python3 -I "$ROOT/tests/plugin/pick_test.py"

fi

step "2. Build the mil CLI"
check 'Build completed' bash -c "cd '$ROOT/cli' && lake build"

if part core; then
check 'show_test:' python3 -I "$ROOT/tests/tools/show_test.py"
step "2b. The sandboxes an app's code runs in: a probe finds no way out"
check 'control:|shut|sandbox:' "$ROOT/tests/sandbox/run.sh"

step "2c. Honest setups: fresh apps, TOML dependencies, Lake's own lakefile style, recursive definitions"
check 'works:|workflows:' "$ROOT/tests/workflows/run.sh"

step "3. Anti-cheating regression: the comparator accepts the honest solution, rejects 4 cheats"
"$ROOT/tests/comparator-smoke/run.sh"

step "4. LeanKV (the substrate): lock, spec gates, comparator --paranoid, audit, tests"
kv_id=$(sha256sum "$ROOT/examples/kvstore/spec.lock" | cut -d' ' -f1)
[ "$kv_id" = "$LEANKV_LOCK_ID" ] \
  || { echo "FAILED: LeanKV's spec lock id $kv_id differs from the signed-off id $LEANKV_LOCK_ID"; exit 1; }
echo "LeanKV spec lock id: the signed-off id"
check '^== |PASSED|ACCEPTED' "$ROOT/examples/kvstore/tools/audit.sh"

step "4b. Parts in C and C++: LeanKV's checksum matches the spec, and wrong parts are refused"
check 'agrees|noticed|tested' "$MIL" native "$ROOT/examples/kvstore/native/native.json"
check 'refused|accepted|native' python3 -I "$ROOT/tests/native/test.py"

step "4c. The fast web server (examples/feed): audit with its goal, and the tool that measures"
check 'proven|measured|AUDIT' "$MIL" audit --allow-unfrozen "$ROOT/examples/feed/mil.json"
check 'Build completed' bash -c "cd '$ROOT/examples/feed' && lake build"  # (the audit built only its clean copy)
check 'as expected|bench' python3 -I "$ROOT/tests/native/bench_test.py"
check 'as expected|server' python3 -I "$ROOT/tests/native/server_test.py" "$ROOT/examples/feed/.lake/audited/feedd"

fi

if part apps; then
step "5. Ledger (frozen ledger-v1): mil audit --lock (the signed-off id)"
check 'spec.lock|gate:|ACCEPTED|audit:|AUDIT' "$MIL" audit --lock "$LEDGER_LOCK_ID" "$ROOT/examples/ledger/mil.json"

step "6. Counter (worked example, not user-signed): mil audit --allow-unfrozen"
check 'gate:|ACCEPTED|audit:|AUDIT' "$MIL" audit --allow-unfrozen "$ROOT/examples/counter/mil.json"

if [ $QUICK -eq 0 ]; then
  step "7. Real-file tests (CLI, limits, kill tests)"
  check 'passed|consistent|agree' "$ROOT/examples/ledger/impl/test.sh"
  check 'passed|consistent|agree' "$ROOT/examples/counter/impl/test.sh"

  step "7b. Ledger serve mode and HTTP API against the model (Phase 3: V1-V6, V8)"
  # serve_test.sh expects both binaries already built (a fresh CI checkout has neither)
  check 'Build completed' bash -c "cd '$ROOT/examples/ledger/impl' && lake build ledgerCli ledgerOracle"
  check 'passed|consistent|agree|reach|replay' "$ROOT/examples/ledger/impl/tests/serve_test.sh"
  if ! node -e 'process.exit(+process.versions.node.split(".")[0] >= 24 ? 0 : 1)' 2>/dev/null; then
    echo "FAILED: the HTTP tests need Node.js 24 or later on PATH"; exit 1
  fi
  check 'V8:|agree|planted_bug: [0-9]|replay:|edge_test:|kill_test:|all passed' "$ROOT/examples/ledger/http/test.sh"

fi
fi

if [ $QUICK -eq 0 ] && part fresh; then
  step "8. A fresh app from the template: init, judge, tests, freeze, strict audit"
  APP="$ROOT/examples/ztemplatecheck"
  PAPP="$ROOT/bench/ztemplatecheck/zpurecheck"   # deeper than examples/: exercises MIL_ROOT
  EXT="$(mktemp -d -t mil-ext-XXXXXX)"   # step 9: apps outside the checkout
  UPG="$ROOT/examples/zupgrade"          # step 8e: an app moved forward by `mil upgrade`
  restore() { rm -rf "$APP" "$ROOT/bench/ztemplatecheck" "$EXT" "$UPG"; }
  trap restore EXIT
  check 'created' bash -c "cd '$ROOT' && '$MIL' init Ztemplatecheck examples/ztemplatecheck"
  check 'ACCEPTED' "$MIL" judge "$APP/mil.json"
  check 'passed|consistent|agree' "$APP/impl/test.sh"
  check 'Frozen' "$MIL" freeze "$APP/mil.json" ci-template-check
  check 'AUDIT' "$MIL" audit "$APP/mil.json"

  step "8b. A fresh pure-function app (mil init --pure): init, judge, freeze, strict audit"
  check 'created' bash -c "cd '$ROOT' && '$MIL' init --pure Zpurecheck bench/ztemplatecheck/zpurecheck"
  check 'ACCEPTED' "$MIL" judge "$PAPP/mil.json"
  check 'Frozen' "$MIL" freeze "$PAPP/mil.json" ci-template-check
  check 'Trust gate|AUDIT' "$MIL" audit "$PAPP/mil.json"
  check 'client_test|bridge|client' tests/bridge/run.sh "$PAPP"
  check 'planted' python3 -I tests/bridge/client_mutants.py

  step "8c. Staged judge: a planted sorry is REJECTED; two apps judged in parallel; no root workspace"
  python3 -I - "$PAPP/impl/fill.json" <<'PY'
import json, sys; f = sys.argv[1]; j = json.load(open(f))
j["obligations"] = {k: "sorry" for k in j["obligations"]}; json.dump(j, open(f, "w"))
PY
  if "$MIL" judge "$PAPP/mil.json" >/tmp/mil-neg.$$ 2>&1; then echo "FAILED: planted sorry was accepted"; exit 1; fi
  grep -q 'REJECTED' /tmp/mil-neg.$$ && grep -q 'sorryAx' /tmp/mil-neg.$$ \
    || { echo "FAILED: planted sorry not rejected by the comparator"; tail -20 /tmp/mil-neg.$$; exit 1; }
  rm -f /tmp/mil-neg.$$; echo "planted sorry: REJECTED (sorryAx)"
  rm -rf "$ROOT/examples/kvstore/impl/.lake/build/ir"  # shared by both, so both want to build it
  "$MIL" judge "$ROOT/examples/counter/mil.json" >/tmp/mil-par1.$$ 2>&1 & p1=$!
  "$MIL" judge "$ROOT/examples/ledger/mil.json" >/tmp/mil-par2.$$ 2>&1 & p2=$!
  wait $p1 && wait $p2 && grep -q ACCEPTED /tmp/mil-par1.$$ && grep -q ACCEPTED /tmp/mil-par2.$$ \
    || { echo "FAILED: parallel judge"; for f in /tmp/mil-par[12].$$; do echo "== $f"; tail -n 20 "$f"; done; exit 1; }
  rm -f /tmp/mil-par1.$$ /tmp/mil-par2.$$; echo "parallel judge (Counter, Ledger): both ACCEPTED"
  for f in lakefile.lean lake-manifest.json judge; do
    [ ! -e "$ROOT/$f" ] || { echo "FAILED: $f appeared at the repository root"; exit 1; }
  done
  echo "no root judge workspace: ok"
  # lock coverage: drop a frozen file's line from spec.lock, then edit that file
  M="Zpurecheck/Spec/Model.lean"
  grep -v " $M\$" "$PAPP/spec.lock" > "$PAPP/spec.lock.tmp" && mv "$PAPP/spec.lock.tmp" "$PAPP/spec.lock"
  echo "-- tampered" >> "$PAPP/$M"
  if "$MIL" check-lock "$PAPP/mil.json" >/tmp/mil-lock.$$ 2>&1; then echo "FAILED: a line dropped from spec.lock went unnoticed"; exit 1; fi
  grep -q 'does not cover exactly' /tmp/mil-lock.$$ || { echo "FAILED: wrong lock error"; cat /tmp/mil-lock.$$; exit 1; }
  rm -f /tmp/mil-lock.$$; echo "lock coverage: a dropped spec.lock line is a MISMATCH"

fi

if [ $QUICK -eq 0 ] && part cheats; then
  step "8d. The cheat suite: every known way to a false AUDIT PASSED is rejected (Phase 6 W0)"
  shard=${PART#cheats}; shard=${shard#:}; [[ "$shard" =~ / ]] || shard=1/1
  mapfile -t cheats < <(cd "$ROOT/tests/cheats" && ls -d */ | tr -d / | awk -v i="${shard%/*}" -v n="${shard#*/}" 'NR % n == i % n')
  [ ${#cheats[@]} -gt 0 ] || { echo "FAILED: no cheats in shard $shard"; exit 1; }
  check 'control:|cheat rejected|cheats:' "$ROOT/tests/cheats/run.sh" "${cheats[@]}"
fi

if [ $QUICK -eq 0 ] && part fresh; then

  step "8e. Usable by others: --lib template, versions, mil upgrade, mil check, mil doctor (Phase 6 W-U)"
  LAPP="$ROOT/bench/ztemplatecheck/zlibcheck"
  check 'created' bash -c "cd '$ROOT' && '$MIL' init --lib Zlibcheck bench/ztemplatecheck/zlibcheck"
  check 'CHECK PASSED' "$MIL" check "$LAPP/mil.json"
  check 'ACCEPTED' "$MIL" judge "$LAPP/mil.json"
  check 'Frozen' "$MIL" freeze "$LAPP/mil.json" ci-template-check
  check 'AUDIT' "$MIL" audit "$LAPP/mil.json"
  check 'client_test|bridge' tests/bridge/run.sh "$LAPP"
  # versions: an app for a newer framework, and one for an unsupported older one, are refused
  VAPP="$ROOT/bench/ztemplatecheck/zvercheck"; cp -a "$LAPP" "$VAPP"; rm -f "$VAPP/spec.lock"
  setver() { python3 -I -c "import json,sys; f=sys.argv[1]; j=json.load(open(f)); j['framework_version']=sys.argv[2]; json.dump(j,open(f,'w'),indent=2)" "$VAPP/mil.json" "$1"; }
  setver 99.0.0
  if "$MIL" judge "$VAPP/mil.json" >/tmp/mil-ver.$$ 2>&1 || ! grep -q 'update the framework checkout' /tmp/mil-ver.$$; then echo "FAILED: an app for a newer framework was not refused"; cat /tmp/mil-ver.$$; exit 1; fi
  setver 0.0.1
  if "$MIL" judge "$VAPP/mil.json" >/tmp/mil-ver.$$ 2>&1 || ! grep -q 'mil upgrade' /tmp/mil-ver.$$; then echo "FAILED: an app for an unsupported framework was not refused"; cat /tmp/mil-ver.$$; exit 1; fi
  rm -f /tmp/mil-ver.$$; echo "versions: newer and unsupported framework versions refused"
  # mil check catches the W0 cheat (compiled code differs from the proven body)
  setver "$(cat "$ROOT/VERSION")"
  python3 -I - "$VAPP/impl/ZlibcheckImpl/Core.lean" <<'PY2'
import sys; f = sys.argv[1]; s = open(f).read()
o = "def size (s : NatSet) : Nat := s.length"
assert o in s
open(f, "w").write(s.replace(o, "def sizeFast (_s : NatSet) : Nat := 0\n\n@[implemented_by sizeFast]\n" + o))
PY2
  if "$MIL" check "$VAPP/mil.json" >/tmp/mil-chk.$$ 2>&1 || ! grep -q 'implemented_by: ZlibcheckImpl.size' /tmp/mil-chk.$$; then echo "FAILED: mil check missed an implemented_by cheat"; tail -20 /tmp/mil-chk.$$; exit 1; fi
  rm -f /tmp/mil-chk.$$; echo "mil check: implemented_by cheat rejected"
  # mil upgrade: Counter as it was before W0 (no framework_version, audit or selftest sections; its
  # own impl/audit.lean) is moved forward, and gets exactly Counter's sections
  legacy() {
    rm -rf "$UPG"; cp -a "$ROOT/examples/counter" "$UPG"; rm -rf "$UPG/impl/.mil"
    python3 -I -c "import json,sys; f=sys.argv[1]; j=json.load(open(f)); [j.pop(k) for k in ('framework_version','audit','selftest')]; json.dump(j,open(f,'w'),indent=2)" "$UPG/mil.json"
    git -C "$ROOT" show 79d2de9:examples/counter/impl/audit.lean > "$UPG/impl/audit.lean"
  }
  legacy
  check 'Dry run' "$MIL" upgrade "$UPG/mil.json"
  check 'Applied' "$MIL" upgrade --apply "$UPG/mil.json"
  python3 -I - "$UPG/mil.json" "$ROOT/examples/counter/mil.json" <<'PY2'
import json, sys; a, b = (json.load(open(p)) for p in sys.argv[1:])
bad = [k for k in ("framework_version", "audit", "selftest") if a.get(k) != b.get(k)]
if bad: print(f"FAILED: mil upgrade derived different {bad}"); sys.exit(1)
print("mil upgrade: derived sections equal Counter's")
PY2
  check 'CHECK PASSED' "$MIL" check "$UPG/mil.json"
  legacy
  # the review page copied from Counter shows another mil.json: it is refused until a new one is made
  if "$MIL" freeze "$UPG/mil.json" ci-legacy >/dev/null 2>&1; then echo "FAILED: froze a spec that SPEC_REVIEW.md does not show"; exit 1; fi
  check 'wrote SPEC_REVIEW' "$MIL" review "$UPG/mil.json"
  check 'Frozen' "$MIL" freeze "$UPG/mil.json" ci-legacy
  check 'Applied' "$MIL" upgrade --apply "$UPG/mil.json"
  [ -f "$UPG/spec.lock.v1" ] && [ ! -e "$UPG/spec.lock" ] || { echo "FAILED: mil upgrade did not keep the old lock as spec.lock.v1"; exit 1; }
  echo "mil upgrade: the old lock kept as spec.lock.v1; a new sign-off is needed"
  check 'doctor:' "$MIL" doctor

  step "9. Apps outside the checkout: framework by pinned git require (this checkout's HEAD)"
  # Only committed framework code reaches these apps (they clone HEAD): CI tests exactly the commit.
  # Lake fetches with --filter=tree:0, which hangs against a shallow repository: fail fast instead.
  if [ "$(git -C "$ROOT" rev-parse --is-shallow-repository)" = true ]; then
    echo "FAILED: $ROOT is a shallow clone; step 9 needs full history (git fetch --unshallow, or fetch-depth: 0 in CI)"; exit 1
  fi
  export MIL_GIT_URL="$ROOT" MIL_GIT_REV="$(git -C "$ROOT" rev-parse HEAD)"
  check 'created|wrote' bash -c "cd '$EXT' && '$MIL' init --agent claude Zextapp zextapp"
  grep -q "from git \"$ROOT\" @ \"$MIL_GIT_REV\"" "$EXT/zextapp/lakefile.lean" || { echo "FAILED: no pinned git require"; exit 1; }
  python3 -I -m json.tool "$EXT/zextapp/.claude/settings.json" >/dev/null || { echo "FAILED: settings.json"; exit 1; }
  check 'Build completed' bash -c "cd '$EXT/zextapp' && lake build"
  check 'ACCEPTED' "$MIL" judge "$EXT/zextapp/mil.json"
  check 'passed|consistent|agree' "$EXT/zextapp/impl/test.sh"
  check 'wrote SPEC_REVIEW' "$MIL" review "$EXT/zextapp/mil.json"
  [ -s "$EXT/zextapp/SPEC_REVIEW.md" ] || { echo "FAILED: mil review wrote no SPEC_REVIEW.md"; exit 1; }
  check 'Frozen' "$MIL" freeze "$EXT/zextapp/mil.json" ci-external-check
  check 'AUDIT' "$MIL" audit "$EXT/zextapp/mil.json"
  # in a repository of its own, with the workflow `mil init` wrote for it
  git init -q "$EXT/repo"; mkdir "$EXT/repo/rules"
  export MIL_GIT_URL=https://framework.invalid/mil.git GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="url.$ROOT.insteadOf" GIT_CONFIG_VALUE_0=https://framework.invalid/mil.git
  check 'created|wrote' bash -c "cd '$EXT/repo' && '$MIL' init --pure --agent codex Zextpure rules/zextpure"
  check 'ACCEPTED' "$MIL" judge "$EXT/repo/rules/zextpure/mil.json"
  "$MIL" freeze "$EXT/repo/rules/zextpure/mil.json" ci-external-check > "$EXT/frozen"; cat "$EXT/frozen"
  # the page to read before signing, with the real `mil`: an unsigned copy, and its requirements in the form the page is made from
  mkdir -p "$EXT/page/rules"; cp -r "$EXT/repo/rules/zextpure" "$EXT/page/rules/"; rm "$EXT/page/rules/zextpure/spec.lock"
  cp tests/plugin/largest.md "$EXT/page/rules/zextpure/REQUIREMENTS.md"
  check 'NOT APPROVED' bash -c "cd '$EXT/page' && MIL_HOME='$ROOT' '$ROOT/plugin/bin/mil-review'"
  grep -q '20,000 random requests' "$EXT/page/rules/REVIEW.md" || { echo "FAILED: the page does not say what was tested"; exit 1; }
  check 'signed by' bash -c "cd '$EXT/page' && MIL_HOME='$ROOT' '$ROOT/plugin/bin/mil-review' --sign ci-external-check"
  # the report of the whole project, against the lock id that signing printed, and against another one
  (cd "$EXT/page" && echo "rules/zextpure $(sha256sum < rules/zextpure/spec.lock | cut -c1-64)" > "$EXT/locks"
   "$MIL" report --locks "$EXT/locks" > "$EXT/report.md") || { echo "FAILED: mil report"; cat "$EXT/report.md"; exit 1; }
  grep -q '[*][*]PASSED' "$EXT/report.md" && grep -q '| signed by ci-external-check | 1 | 1 | none |' "$EXT/report.md" || { echo "FAILED: mil report says something else"; cat "$EXT/report.md"; exit 1; }
  echo "rules/zextpure $(printf '0%.0s' {1..64})" > "$EXT/locks"
  if (cd "$EXT/page" && "$MIL" report --locks "$EXT/locks" > "$EXT/report.md") || ! grep -q '[*][*]FAILED' "$EXT/report.md"; then echo "FAILED: mil report took a wrong lock id"; exit 1; fi
  echo "mil report: PASSED with the signed-off id, FAILED with another"
  check 'mil-audit' tests/bridge/ci.py "$EXT/repo/rules/zextpure" "$(grep -oE '[0-9a-f]{64}' "$EXT/frozen" | head -1)"
  unset MIL_GIT_URL MIL_GIT_REV GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0
fi

if [ $QUICK -eq 0 ] && part design; then
  step "11. C++ tied to the proven design: right, wrong, and not really tied"
  check 'accepted|refused|as expected' python3 -I "$ROOT/tests/native/design_test.py"
fi

if [ $QUICK -eq 0 ] && part fast; then
  step "10. A fresh fast program (mil init --fast), outside the checkout: its workload, a good idea, a wrong one, audit"
  FEXT="$(mktemp -d -t mil-ext-XXXXXX)"; FAPP="$FEXT/zfastcheck"
  trap 'rm -rf "$FEXT"; ! declare -F restore >/dev/null || restore' EXIT
  export MIL_GIT_URL="$ROOT" MIL_GIT_REV="$(git -C "$ROOT" rev-parse HEAD)"
  check 'created|Try' "$MIL" init --fast Zfastcheck "$FAPP"
  check 'expected' python3 -I "$ROOT/tests/native/fast_test.py" "$FAPP"
  check 'tested|to beat' "$MIL" improve "$FAPP/mil.json" "The plain program"
  sed -i 's/^  std::string line;/  std::ios::sync_with_stdio(false);\n&/' "$FAPP/native/main.cc"
  check 'KEPT' "$MIL" improve "$FAPP/mil.json" "Let the C++ streams read in blocks"
  cp "$FAPP/native/step.hh" "$FEXT/right.cc"
  sed -i 's/if (r < lowest) lowest = r;/if (r < lowest) lowest = r, best = 0;/' "$FAPP/native/step.hh"
  if "$MIL" improve "$FAPP/mil.json" "Forget the best rise at a new lowest reading" >"$FEXT/log" 2>&1 || ! grep -q 'idea 3 REJECTED before measuring' "$FEXT/log"; then echo "FAILED: a wrong idea was not rejected"; tail -20 "$FEXT/log"; exit 1; fi
  check 'best version|is version' "$MIL" improve --restore "$FAPP/mil.json"
  cmp "$FAPP/native/step.hh" "$FEXT/right.cc" || { echo "FAILED: the best version did not come back"; exit 1; }
  echo "a wrong idea: rejected, and the best version is back"
  sed -i 's/Zfastcheck.Spec.largestRise/Zfastcheck.Spec.oldName/' "$FAPP/goal.json"
  if "$MIL" freeze "$FAPP/mil.json" ci-fast-check >"$FEXT/log" 2>&1 || ! grep -q 'the goal cannot be used' "$FEXT/log" || [ -e "$FAPP/spec.lock" ]; then echo "FAILED: a goal that names no rule was signed"; tail -20 "$FEXT/log"; exit 1; fi
  sed -i 's/Zfastcheck.Spec.oldName/Zfastcheck.Spec.largestRise/' "$FAPP/goal.json"; echo "a goal that names no rule: not signed"
  check 'wrote SPEC_REVIEW' "$MIL" review "$FAPP/mil.json"
  "$MIL" freeze "$FAPP/mil.json" ci-fast-check > "$FEXT/frozen" || { cat "$FEXT/frozen"; exit 1; }
  check 'proven|measured|AUDIT' "$MIL" audit --lock "$(grep -oE '[0-9a-f]{64}' "$FEXT/frozen" | head -1)" "$FAPP/mil.json"
  unset MIL_GIT_URL MIL_GIT_REV
fi

[ "$PART" = all ] && printf '\nALL CHECKS PASSED\n' || printf '\nCHECKS PASSED: %s\n' "$PART"
