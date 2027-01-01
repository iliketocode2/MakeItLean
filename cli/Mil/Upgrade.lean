import Mil.Audit

/-! `mil`: `mil upgrade` and `mil doctor`. -/

open Lean System

namespace Mil

/-- `mil upgrade <app>/mil.json [--apply]`: move an app to this framework version. A dry run
unless `--apply`; every change is printed first.
- `framework_version` set to this framework's;
- a missing `audit` section derived from the conventions (`<Root>.Core`, `<Root>.Proofs`; the
  shell; for a substrate app the type names from the legacy `impl/audit.lean`'s pinning
  examples, else the template's `CState`/`CCmd`), and missing `selftest` defaults;
- an external app's pinned framework commit moved to this checkout's (`lake update` after);
- an existing `spec.lock` kept as `spec.lock.v<N>`: the upgrade changes locked files, so the spec
  needs a new sign-off and `mil freeze`.
It never writes spec, implementation, critic or trust files: what those need is listed. -/
def upgrade (cfgPath : FilePath) (apply : Bool) : IO Unit := do
  let base ← IO.FS.realPath (cfgPath.parent.getD ".")
  let cfgFile := base / "mil.json"
  let cfg ← loadConfig cfgFile
  let mv ← milVersion
  let mut j ← IO.ofExcept (Json.parse (← IO.FS.readFile cfgFile))
  let mut changes : Array String := #[]
  let mut todo : Array String := #[]
  if cfg.frameworkVersion != some mv then
    if let some v := cfg.frameworkVersion then
      if versionLt mv v then die s!"this app is for framework {v}, newer than this mil ({mv}): update the framework checkout instead"
    changes := changes.push s!"mil.json: framework_version {cfg.frameworkVersion.getD "(none)"} → {mv}"
    j := j.setObjVal! "framework_version" (toJson mv)
  if cfg.audit.isNone then
    let root := implRoot cfg
    let shell := if cfg.pure then [] else [root ++ ".Shell", root ++ ".Text", root ++ ".Oracle"]
    let mut a := Json.mkObj [("verified", toJson [root ++ ".Core", root ++ ".Proofs"]), ("shell", toJson shell)]
    let mut note := ""
    if !cfg.pure then
      let legacy := base / cfg.implDir / "audit.lean"
      let src ← if ← legacy.pathExists then IO.FS.readFile legacy else Pure.pure ""
      let after (pfx : String) : Option String := match src.splitOn pfx with
        | _ :: rest :: _ => some (rest.takeWhile (fun c => c != ')' && c != ' ')).toString
        | _ => none
      let st := (after "(s : ").getD "CState"
      let cmd := (after "(c : ").getD "CCmd"
      note := if (after "(s : ").isSome then s!" (type names {st}, {cmd} from impl/audit.lean)"
        else " (type names CState, CCmd: the template's; check them)"
      let ns := cfg.specModule
      a := a.setObjVal! "substrate" (Json.mkObj [
        ("state", toJson s!"{ns}.{st}"), ("cmd", toJson s!"{ns}.{cmd}"), ("pick", toJson s!"{root}.pick"),
        ("pick_ok", toJson s!"{root}.pickOk"), ("refines", toJson s!"{root}.refines"),
        ("crash_consistent", toJson s!"{root}.crash_consistent")])
    j := j.setObjVal! "audit" a
    changes := changes.push s!"mil.json: add the `audit` section{note}; mil generates the verified-code audit from it (impl/audit.lean is no longer read), and the spec's lake-manifest.json joins the lock"
  if !cfg.pure && (j.getObjVal? "selftest").toOption.isNone then
    let d : SelftestCfg := {}
    j := j.setObjVal! "selftest" (Json.mkObj [("runs", toJson d.runs), ("length", toJson d.length),
      ("max_mutants", toJson d.maxMutants), ("min_score", toJson d.minScore)])
    changes := changes.push s!"mil.json: add the `selftest` section (mil's defaults: {d.runs} runs × {d.length} commands, {d.maxMutants} mutants, minimum score {d.minScore})"
  -- an external app: move the pinned framework commit
  let lake := base / "lakefile.lean"
  let lsrc ← IO.FS.readFile lake
  let mut newLake := lsrc
  if (lsrc.splitOn "from git \"").length > 1 then
    let (_, rev) ← gitSource (← milHome)
    let lines := lsrc.splitOn "\n"
    let moved := lines.map fun l =>
      match l.splitOn "from git \"", l.splitOn " @ \"" with
      | _ :: _ :: _, [pre, post] =>
        let old := post.takeWhile (· != '"')
        pre ++ " @ \"" ++ rev ++ (post.drop old.toString.length).toString
      | _, _ => l
    newLake := "\n".intercalate moved
    if newLake != lsrc then
      changes := changes.push s!"lakefile.lean: framework pinned to {rev.take 12} (then `lake update` in the spec and impl)"
  let lock := base / "spec.lock"
  let mut lockTo : Option FilePath := none
  if (← lock.pathExists) && !changes.isEmpty then
    let mut k := 1
    while ← (base / s!"spec.lock.v{k}").pathExists do k := k + 1
    lockTo := some (base / s!"spec.lock.v{k}")
    changes := changes.push s!"spec.lock → spec.lock.v{k} (kept): locked files change, so the spec needs a new sign-off"
  unless ← (base / specRoot cfg / "SpecCritic").isDir do
    todo := todo.push s!"spec critic: write {specRoot cfg}/SpecCritic/ (mil audit requires at least one #guard there)"
  if cfg.audit.isNone then
    todo := todo.push "auditor: bring TRUST.md to the new rules: every Proven row cites a name the audit anchors; every 'Tested against the model' row cites `selftest`; after `mil selftest`, name and explain each surviving mutant (`Shell.lean:21`)"
  if !cfg.pure && (cfg.frameworkVersion.map (versionLt · "0.7.0")).getD true then
    todo := todo.push s!"implementer: run `mil oracle {cfgFile}` (0.7.0: the oracle is generated from the frozen spec; the hand-written one is replaced, and Text.lean must provide parseCmd, words and render : Answer → String)"
    todo := todo.push "auditor: after `mil selftest`, name in TRUST.md every command or answer constructor the generator never reached, with the reason (0.7.0), or extend tests/gen_commands.py"
  if changes.isEmpty then
    IO.println s!"{cfgFile}: already at framework {mv}; nothing to upgrade"
    return
  IO.println s!"Upgrade {cfgFile} to framework {mv}:"
  for c in changes do IO.println s!"  - {c}"
  unless todo.isEmpty do
    IO.println "Not done by mil (the roles' work):"
    for t in todo do IO.println s!"  - {t}"
  unless apply do
    IO.println "Dry run: nothing changed. Rerun with --apply."
    return
  IO.FS.writeFile cfgFile (j.pretty ++ "\n")
  if newLake != lsrc then
    IO.FS.writeFile lake newLake
    run "lake" #["update"] base
    implUpdate (base / cfg.implDir)
  if let some to := lockTo then IO.FS.rename lock to
  IO.println s!"Applied. Next: `mil check`, `mil selftest`, the items above, `mil review` for the user's sign-off, then `mil freeze`."

/-- Run a program and capture its output; `none` if it cannot be started (not installed). -/
def probe (cmd : String) (args : Array String) (cwd : Option FilePath := none) : IO (Option (UInt32 × String)) := do
  try
    let out ← IO.Process.output { cmd, args, cwd }
    return some (out.exitCode, (out.stdout ++ out.stderr).trimAscii.toString)
  catch _ => return none

/-- `mil doctor`: is this machine ready? Each check prints PASS, WARN or FAIL with the fix; the
exit code is non-zero if any check fails. -/
def doctor : IO Bool := do
  let mut failed := false
  let report (status name detail : String) : IO Unit :=
    IO.println s!"{status}  {name}{if detail.isEmpty then "" else ": " ++ detail}"
  -- the framework itself
  let home? ← try some <$> milHome catch _ => Pure.pure none
  match home? with
  | none => report "FAIL" "framework checkout" "not found; set MIL_HOME to your MakeItLean checkout"; failed := true
  | some home =>
    let v ← try milVersion catch e => Pure.pure s!"? ({e})"
    report "PASS" "framework checkout" s!"{home} (version {v})"
  -- Lean
  -- from the checkout: elan's `lake` needs a `lean-toolchain` to know which Lean to run
  match ← probe "lake" #["--version"] home? with
  | some (0, out) => report "PASS" "lake" out
  | _ => report "FAIL" "lake" "not on PATH. Install elan: curl -sSfL https://raw.githubusercontent.com/leanprover/elan/master/elan-init.sh | sh -s -- -y --default-toolchain none"; failed := true
  if let some home := home? then
    let tc := (← IO.FS.readFile (home / "lean-toolchain")).trimAscii.toString
    let ver := ((tc.splitOn ":").getLastD tc)
    match ← probe "elan" #["toolchain", "list"] with
    | some (0, out) =>
      if (out.splitOn ver).length > 1 then report "PASS" "Lean toolchain" s!"{tc} installed"
      else report "WARN" "Lean toolchain" s!"{tc} not installed yet; the first `lake build` downloads it (or: elan toolchain install {tc})"
    | _ => report "WARN" "Lean toolchain" "elan not found; cannot check (lake may still work)"
  -- the comparator's sandbox
  match ← probe "bwrap" #["--version"] with
  | some (0, out) =>
    report "PASS" "bubblewrap" out
    let uid := (← probe "id" #["-u"]).map (·.2) |>.getD "0"
    -- as `mil judge` starts it: `/run` is an empty folder of its own there, so `/run/user/<uid>` need not exist outside
    match ← probe "bwrap" #["--ro-bind", "/", "/", "--tmpfs", "/run", "--unshare-user", "--dev", "/dev", "--proc", "/proc", "--dir", s!"/run/user/{uid}", "true"] with
    | some (0, _) => report "PASS" "bubblewrap sandbox" "can create a user namespace"
    | some (_, out) =>
      -- (only where Ubuntu has that switch, and it is on)
      let limited := (← (try some <$> IO.FS.readFile "/proc/sys/kernel/apparmor_restrict_unprivileged_userns" catch _ => Pure.pure none)).any (·.trimAscii.toString == "1")
      let ubuntu := if limited then "Ubuntu keeps programs from creating one: sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0 allows it, for every program on this computer; " else ""
      report "FAIL" "bubblewrap sandbox" s!"cannot start ({out}). {ubuntu}in Docker: run with --security-opt seccomp=unconfined --security-opt apparmor=unconfined; inside another agent's sandbox (Codex), run mil outside it"
      failed := true
    | none => report "FAIL" "bubblewrap sandbox" "bwrap could not be run"; failed := true
  | _ => report "FAIL" "bubblewrap" "not installed (the comparator's sandbox): sudo apt-get install -y bubblewrap (Linux only; on macOS or Windows use the container, docs/GUIDE.md)"; failed := true
  -- tools the tests use
  match ← probe "python3" #["-c", "import sys; print('%d.%d' % sys.version_info[:2]); sys.exit(0 if sys.version_info >= (3, 9) else 1)"] with
  | some (0, out) => report "PASS" "python3" out
  | some (_, out) => report "FAIL" "python3" s!"{out} is too old (3.9 or later)"; failed := true
  | none => report "FAIL" "python3" "not installed (difftest, selftest, guard hooks)"; failed := true
  match ← probe "git" #["--version"] with
  | some (0, out) => report "PASS" "git" out
  | _ => report "FAIL" "git" "not installed (apps pin the framework by git commit)"; failed := true
  match ← probe "node" #["-e", "process.stdout.write(process.versions.node); process.exit(+process.versions.node.split('.')[0] >= 24 ? 0 : 1)"] with
  | some (0, out) => report "PASS" "node" s!"{out} (only for TypeScript shells)"
  | some (_, out) => report "WARN" "node" s!"{out}: TypeScript shells need Node 24 or later; nothing else does"
  | none => report "WARN" "node" "not installed: only TypeScript shells need it"
  match ← probe "sh" #["-c", "t=$(mktemp -d) && echo 'int main(){return 0;}' > $t/a.cc && g++ -fsanitize=address,undefined $t/a.cc -o $t/a && gcc -dumpversion; r=$?; rm -r $t; exit $r"] with
  | some (0, out) => report "PASS" "gcc and g++" s!"{out}, with memory checks (only for parts in C and C++)"
  | _ => report "WARN" "gcc and g++" "missing, or without the sanitizer libraries: `mil native`, `mil bench` and `mil improve` need them (Ubuntu: sudo apt-get install -y g++)"
  -- apps outside the checkout fetch the framework by commit
  if let some home := home? then
    let g (args : Array String) := probe "git" (#["-C", home.toString] ++ args)
    match ← g #["rev-parse", "HEAD"] with
    | some (0, rev) =>
      match ← g #["branch", "-r", "--contains", rev] with
      | some (0, "") => report "WARN" "framework commit" s!"{rev.take 12} is on no remote branch: push it before `mil init` outside the checkout (apps fetch it by commit), or set MIL_GIT_URL"
      | some (0, _) => report "PASS" "framework commit" s!"{rev.take 12} is on a remote branch"
      | _ => report "WARN" "framework commit" "cannot tell whether it is pushed"
      match ← g #["status", "--porcelain", "--untracked-files=no"] with
      | some (0, "") => Pure.pure ()
      | some (0, _) => report "WARN" "framework checkout" "has uncommitted changes: new apps pin the last commit, without them"
      | _ => Pure.pure ()
    | _ => report "WARN" "framework commit" "the checkout is not a git repository: apps outside it cannot pin it"
  IO.println (if failed then "doctor: something to fix (FAIL above)" else "doctor: ready")
  return !failed

end Mil
