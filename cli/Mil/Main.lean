import Lean.Data.Json

/-!
# `mil` — the MakeItLean CLI

    mil init [--pure|--lib] [--agent claude|codex] <AppName> <dir>
                                      create an app from templates/app (on the LeanKV substrate),
                                      templates/pure (one pure function) or templates/lib (a
                                      library of related functions, each equal to a reference)
    mil solution <app>/mil.json       generate the comparator solution module from the hole files
    mil judge <app>/mil.json          build, then `lake comparator` in a staged judge workspace
                                      (a temporary copy of only this app's packages)
    mil comparator [--paranoid] <impl_dir> <config.json>
                                      the staged comparator for a built package with its own config
    mil freeze <app>/mil.json <who>   record the spec's file hashes in spec.lock (after sign-off)
    mil check-lock <app>/mil.json     verify the frozen spec is unchanged
                                      (`--lock <id>`: and spec.lock is the signed-off one)
    mil review <app>/mil.json         generate SPEC_REVIEW.md from the elaborated spec
    mil contract <app>/mil.json       the spec's holes and obligations are exactly mil.json's
    mil check <app>/mil.json          the development loop: audit's checks minus the lock, --paranoid
                                      and the self-test (never a release check)
    mil build <app>/mil.json [t…]    build the implementation in the sandbox (instead of `lake build`)
    mil selftest <app>/mil.json       Stage 5: the shell against the model, with mutants mil chooses
    mil oracle <app>/mil.json         write the model oracle mil generates (impl/<App>Impl/Oracle.lean)
    mil upgrade [--apply] <app>/mil.json
                                      move an app to this framework version (dry run by default)
    mil doctor                        is this machine ready? (each check: PASS, WARN or FAIL with the fix)
    mil --version                     this framework's version and commit
    mil audit <app>/mil.json          lock (required), spec gates, spec critic, contract, comparator
                                      --paranoid, verified-code audit, self-test, trust manifest
                                      (`--lock <id>`: against the lock id `mil freeze` printed, which
                                      you keep outside the app; `--allow-unfrozen` for development runs)

Every path in `mil.json` is relative to the directory holding it (the app's spec package).
-/

open Lean System

namespace Mil

/-- A substrate app's end-to-end facts, which the generated audit pins to the frozen spec's `dec`,
`cstep`, `pickRef` and `toBytes` (names fully qualified). -/
structure SubstrateCfg where
  /-- The model's state type, e.g. `Counter.Spec.CState`. -/
  state : String
  /-- The model's command type constructor (generic in the byte type), e.g. `Counter.Spec.CCmd`. -/
  cmd : String
  /-- The implementation's `pick`, e.g. `CounterImpl.pick`. -/
  pick : String
  /-- The theorem `PickOk pick …`, e.g. `CounterImpl.pickOk`. -/
  pickOk : String
  /-- The theorem `Refines dec … …`, e.g. `CounterImpl.refines`. -/
  refines : String
  /-- The end-to-end theorem `TRUST.md` cites, e.g. `CounterImpl.crash_consistent`. -/
  crashConsistent : String
  deriving Inhabited

/-- What the verified-code audit covers (`mil.json`'s `audit` object; locked at the freeze). `mil`
generates the audit from it, so the implementation cannot narrow or remove it. -/
structure AuditCfg where
  /-- Module prefixes of the verified code (the solution's root is always added). -/
  verified : List String
  /-- Module prefixes of the trusted shell, which verified code must not import. -/
  shell : List String
  /-- A substrate app's end-to-end facts; absent for a pure app. -/
  substrate : Option SubstrateCfg := none
  deriving Inhabited

/-- Stage 5's self-test settings (`mil.json`'s optional `selftest` object; locked at the freeze).
The defaults are `mil`'s, and values below the floors in `loadConfig` are refused, so a locked
config cannot switch the gate off. -/
structure SelftestCfg where
  /-- Random command sequences per differential test. -/
  runs : Nat := 20
  /-- Commands per sequence. -/
  length : Nat := 200
  /-- Mutants sampled from the shell's sources. -/
  maxMutants : Nat := 30
  /-- The minimum mutation score (killed / built). Phase 6 D2: 0.7, provisional (Ledger, fully
  tested, reaches 0.73: its survivors are equivalent mutants or I/O-failure paths that no test can
  reach without fault injection). -/
  minScore : Float := 0.7
  deriving Inhabited

/-- Per-app configuration (`mil.json`). -/
structure Config where
  /-- Spec aggregator module, e.g. `Counter.Spec` (the comparator's challenge). -/
  specModule : String
  /-- Spec files holding implementation holes and their obligations. -/
  holeFiles : List String
  /-- Implementation package directory, relative to the spec package. -/
  implDir : String
  /-- Generated solution module, e.g. `CounterSol.Holes`. -/
  solutionModule : String
  /-- Modules the solution imports (the implementation and its proofs). -/
  solutionImports : List String
  /-- Fully qualified hole names → the term filling each (`Impl.pick` → `CounterImpl.pick`). -/
  holes : List (String × String)
  /-- Fully qualified obligation names → the proof term of each. -/
  obligations : List (String × String)
  /-- Spec files hashed into `spec.lock` (besides the lakefile and toolchain). -/
  lockFiles : List String
  /-- A pure-function app (`"kind": "pure"`): no storage substrate and no shell. -/
  pure : Bool := false
  /-- The audit's coverage (`audit` in `mil.json`). Absent: a legacy app, whose own
  `impl/audit.lean` runs only if its hash is in the framework's `lean/legacy_audits.json`. -/
  audit : Option AuditCfg := none
  /-- The self-test's settings (`selftest` in `mil.json`, optional; defaults otherwise). -/
  selftest : SelftestCfg := {}
  /-- The framework version the app was created or upgraded for (`framework_version`; locked).
  Absent: an app from before versioning (legacy rules, with a warning). -/
  frameworkVersion : Option String := none
  deriving Inhabited

def die {α} (msg : String) : IO α := throw (IO.userError msg)

def getStr (j : Json) (k : String) : IO String :=
  match j.getObjValAs? String k with | .ok s => pure s | .error e => die s!"mil.json: {k}: {e}"

def getList (j : Json) (k : String) : IO (List String) :=
  match j.getObjValAs? (Array String) k with | .ok a => pure a.toList | .error e => die s!"mil.json: {k}: {e}"

def getMap (j : Json) (k : String) : IO (List (String × String)) := do
  let some (.obj o) := (j.getObjVal? k).toOption | die s!"mil.json: {k}: expected an object"
  o.toList.mapM fun (n, v) => match v.getStr? with
    | .ok s => pure (n, s) | .error e => die s!"mil.json: {k}.{n}: {e}"

/-- Hole or obligation fills. New format: `mil.json` lists the names (an array, part of the frozen
spec) and the implementation's `fill.json` maps each name to its term, so filling them after the
freeze does not touch a locked file. Legacy format: an object of name → term inside `mil.json`. -/
def getFills (j : Json) (k : String) (fill : Option Json) (fillPath : FilePath) : IO (List (String × String)) := do
  match j.getObjVal? k with
  | .ok (.obj _) => getMap j k
  | .ok (.arr a) =>
    a.toList.mapM fun v => do
      let some n := v.getStr?.toOption | die s!"mil.json: {k}: expected names"
      let some f := fill | die s!"{fillPath} is missing: it maps each hole and obligation to its term"
      let some m := (f.getObjVal? k).toOption | die s!"{fillPath}: missing \"{k}\""
      match m.getObjValAs? String n with
      | .ok t => pure (n, t)
      | .error _ => die s!"{fillPath}: {k}.{n}: no term"
  | _ => die s!"mil.json: {k}: expected an array of names (or a legacy object)"

def loadConfig (path : FilePath) : IO Config := do
  let j ← match Json.parse (← IO.FS.readFile path) with
    | .ok j => pure j | .error e => die s!"{path}: {e}"
  let implDir ← getStr j "impl_dir"
  let fillPath := (path.parent.getD ".") / implDir / "fill.json"
  let fill ← if ← fillPath.pathExists then
      match Json.parse (← IO.FS.readFile fillPath) with
      | .ok f => pure (some f) | .error e => die s!"{fillPath}: {e}"
    else pure none
  let audit ← match j.getObjVal? "audit" with
    | .error _ => Pure.pure none
    | .ok a => do
      let substrate ← match a.getObjVal? "substrate" with
        | .error _ => Pure.pure none
        | .ok s => Pure.pure (some {
            state := ← getStr s "state", cmd := ← getStr s "cmd", pick := ← getStr s "pick",
            pickOk := ← getStr s "pick_ok", refines := ← getStr s "refines",
            crashConsistent := ← getStr s "crash_consistent" : SubstrateCfg })
      Pure.pure (some { verified := ← getList a "verified", shell := ← getList a "shell", substrate : AuditCfg })
  let isPure := (j.getObjValAs? String "kind").toOption == some "pure"
  if let some a := audit then
    if a.verified.isEmpty then die "mil.json: audit.verified: list at least one verified module prefix"
    if !isPure && a.substrate.isNone then die "mil.json: audit.substrate: a substrate app must name its end-to-end facts"
  let selftest ← match j.getObjVal? "selftest" with
    | .error _ => Pure.pure ({} : SelftestCfg)
    | .ok t => do
      let d : SelftestCfg := {}
      let nat (k : String) (dflt floor : Nat) : IO Nat := match t.getObjVal? k with
        | .error _ => Pure.pure dflt
        | .ok v => match v.getNat? with
          | .ok n => if n < floor then die s!"mil.json: selftest.{k}: {n} is below the minimum {floor}" else Pure.pure n
          | .error e => die s!"mil.json: selftest.{k}: {e}"
      let minScore ← match t.getObjVal? "min_score" with
        | .error _ => Pure.pure d.minScore
        | .ok v => match v.getNum? with
          | .ok x =>
            let f := x.toFloat
            if f < 0.5 || f > 1.0 then die s!"mil.json: selftest.min_score: {f} is outside 0.5–1" else Pure.pure f
          | .error e => die s!"mil.json: selftest.min_score: {e}"
      Pure.pure { runs := ← nat "runs" d.runs 5, length := ← nat "length" d.length 50,
                  maxMutants := ← nat "max_mutants" d.maxMutants 10, minScore }
  return { specModule := ← getStr j "spec_module", holeFiles := ← getList j "hole_files",
           implDir, solutionModule := ← getStr j "solution_module",
           solutionImports := ← getList j "solution_imports",
           holes := ← getFills j "holes" fill fillPath,
           obligations := ← getFills j "obligations" fill fillPath, lockFiles := ← getList j "lock_files",
           pure := isPure, audit, selftest,
           frameworkVersion := (j.getObjValAs? String "framework_version").toOption }

/-- Run a command, streaming its output; fail if it fails. -/
def run (cmd : String) (args : Array String) (cwd : Option FilePath := none)
    (env : Array (String × Option String) := #[]) : IO Unit := do
  let child ← IO.Process.spawn { cmd, args, cwd, env }
  let rc ← child.wait
  unless rc == 0 do die s!"`{cmd} {" ".intercalate args.toList}` failed (exit {rc})"

/-- Run a command and capture stdout. -/
def capture (cmd : String) (args : Array String) (cwd : Option FilePath := none) : IO String := do
  let out ← IO.Process.output { cmd, args, cwd }
  unless out.exitCode == 0 do die s!"`{cmd}` failed: {out.stderr}"
  return out.stdout

/-- The last component of a dotted name: `Counter.Spec.Impl.pick` ↦ `Impl.pick`, matching how
the declaration is written inside its `namespace`. -/
def shortName (full : String) (ns : String) : String :=
  if full.startsWith (ns ++ ".") then (full.drop (ns.length + 1)).toString else full

/-- Replace the body `sorry` of declaration `decl` (the first `sorry` after its `def`/`theorem`
header). Anchored on the header, not on any mention: an obligation's statement names its hole
(`Impl.f x = f x`), and that mention must not be taken for the declaration. -/
def fillSorry (src decl term : String) : IO String := do
  let keys := ["def", "theorem"].flatMap fun kw => [s!"{kw} {decl} ", s!"{kw} {decl}\n", s!"{kw} {decl} :"]
  let some key := keys.find? (fun k => (src.splitOn k).length == 2)
    | die s!"hole file: no single `def {decl}` or `theorem {decl}` declaration"
  match src.splitOn key with
  | [before, after] =>
    match after.splitOn "sorry" with
    | hd :: tl@(_ :: _) => return before ++ key ++ hd ++ term ++ "sorry".intercalate tl
    | _ => die s!"no `sorry` after `{decl}`"
  | _ => die "unreachable"

/-- `mil solution`: the hole files, verbatim, with every hole and obligation filled. -/
def solution (cfgPath : FilePath) : IO Unit := do
  let cfg ← loadConfig cfgPath
  let base := cfgPath.parent.getD "."
  let mut body := ""
  for f in cfg.holeFiles do
    let mut src ← IO.FS.readFile (base / f)
    let ns := ((src.splitOn "\nnamespace ").drop 1).head?.map (·.takeWhile (· != '\n') |>.toString) |>.getD ""
    for (n, t) in cfg.holes ++ cfg.obligations do
      if (src.splitOn s!" {shortName n ns}").length > 1 then
        src ← fillSorry src (shortName n ns) t
    body := body ++ s!"\n-- from {f}\n" ++ src
  let header := "-- GENERATED by `mil solution` from the frozen hole files. Do not edit.\n" ++
    String.join (cfg.solutionImports.map (s!"import {·}\n"))
  -- imports must come first: hoist the hole files' own imports
  let lines := body.splitOn "\n"
  let imports := lines.filter (·.startsWith "import ")
  let rest := lines.filter (fun l => !l.startsWith "import ")
  let out := header ++ String.join (imports.map (· ++ "\n")) ++ "\n".intercalate rest
  let path := base / cfg.implDir / ((cfg.solutionModule.replace "." "/") ++ ".lean")
  IO.FS.createDirAll (path.parent.getD ".")
  IO.FS.writeFile path out
  let remaining := (out.splitOn ":= sorry").length - 1
  IO.println s!"wrote {path} ({cfg.holes.length} holes, {cfg.obligations.length} obligations; `:= sorry` left: {remaining})"

/-- The MakeItLean checkout: the nearest ancestor holding `lean/MakeItLean/Gates.lean` (the same
marker the guard hooks use). Needed only by `mil init`, for the templates. -/
partial def findRoot (d : FilePath) : IO FilePath := do
  if ← (d / "lean" / "MakeItLean" / "Gates.lean").pathExists then return d
  match d.parent with
  | some p => if p == d then die "no MakeItLean checkout found" else findRoot p
  | none => die "no MakeItLean checkout found (a directory with lean/MakeItLean/Gates.lean above this one)"

/-- The framework checkout (`MIL_HOME`): the environment variable if set, else the checkout this
`mil` binary was built in (`<home>/cli/.lake/build/bin/mil`), else the nearest enclosing checkout. -/
def milHome : IO FilePath := do
  let ok (h : FilePath) : IO Bool := (h / "lean" / "MakeItLean" / "Gates.lean").pathExists
  if let some h ← IO.getEnv "MIL_HOME" then
    let h ← IO.FS.realPath h
    if ← ok h then return h
    die s!"MIL_HOME={h} is not a MakeItLean checkout (no lean/MakeItLean/Gates.lean)"
  -- the binary's own path can fail to resolve (a rebuilt `mil` leaves a running one "(deleted)")
  if let some exe ← (try some <$> IO.FS.realPath (← IO.appPath) catch _ => Pure.pure none) then
    if let some h := exe.parent >>= (·.parent) >>= (·.parent) >>= (·.parent) >>= (·.parent) then
      if ← ok h then return h
  findRoot (← IO.currentDir)

/-- A version `a.b.c` as numbers, for comparison (missing parts are 0). -/
def parseVersion (v : String) : List Nat :=
  let ns := (v.trimAscii.toString.splitOn ".").map (·.toNat?.getD 0)
  ns ++ List.replicate (3 - min 3 ns.length) 0

/-- `a < b` for versions. -/
def versionLt (a b : String) : Bool :=
  let rec go : List Nat → List Nat → Bool
    | x :: xs, y :: ys => x < y || (x == y && go xs ys)
    | _, _ => false
  go (parseVersion a) (parseVersion b)

/-- The oldest app framework version this `mil` audits. Raised when the audit contract changes in
a way older apps do not meet (docs/COMPATIBILITY.md); such apps move forward with `mil upgrade`. -/
def minSupported : String := "0.6.0"

/-- This framework's version (`MIL_HOME/VERSION`). -/
def milVersion : IO String := do
  let f := (← milHome) / "VERSION"
  unless ← f.pathExists do die s!"{f} is missing: this framework checkout has no version"
  return (← IO.FS.readFile f).trimAscii.toString

/-- The path components of an absolute path. -/
def comps (p : FilePath) : List String := p.toString.splitOn "/" |>.filter (· != "")

/-- The path packages a Lake package depends on (transitively), from its `lake-manifest.json`, as
absolute paths. Git packages are skipped: Lake clones them into the package's own
`.lake/packages`, which the staged judge copies along and uses as its packages directory. -/
def pathPackages (pkg : FilePath) : IO (List FilePath) := do
  let j ← match Json.parse (← IO.FS.readFile (pkg / "lake-manifest.json")) with
    | .ok j => pure j | .error e => die s!"{pkg}/lake-manifest.json: {e}"
  let ps ← match j.getObjValAs? (Array Json) "packages" with
    | .ok a => pure a | .error e => die s!"{pkg}/lake-manifest.json: packages: {e}"
  let mut out := []
  for p in ps do
    let name := (p.getObjValAs? String "name").toOption.getD "?"
    match (p.getObjValAs? String "type").toOption with
    | some "path" =>
      let some d := (p.getObjValAs? String "dir").toOption | die s!"package `{name}`: no dir in the manifest"
      out := out ++ [← IO.FS.realPath (pkg / d)]
    | some "git" => pure ()  -- cloned under `pkg/.lake/packages`, which is copied with `pkg`
    | t => die s!"package `{name}`: unsupported dependency type {t}"
  return out

/-- A package name without its quotes (`"foo"`, `«foo»`). -/
def unquotedName (n : String) : String := String.ofList (n.toList.filter fun c => !['"', '«', '»'].contains c)

/-- The package name a lakefile declares (`package foo` or `package foo where`). -/
def packageName (lakefile : FilePath) : IO String := do
  let some n := ((← IO.FS.readFile lakefile).splitOn "\n").findSome? (fun l =>
      if l.startsWith "package " then some ((l.drop 8).takeWhile (· != ' ')).toString else none)
    | die s!"{lakefile}: no `package` line"
  return unquotedName n

/-- Each package a `lake-manifest.json` resolves, with its identity: `path:<real path>` or
`git:<url>@<rev>/<subDir>`. Path packages are resolved against the manifest's directory. -/
def manifestIds (dir : FilePath) : IO (List (String × String)) := do
  let j ← match Json.parse (← IO.FS.readFile (dir / "lake-manifest.json")) with
    | .ok j => pure j | .error e => die s!"{dir}/lake-manifest.json: {e}"
  let ps ← match j.getObjValAs? (Array Json) "packages" with
    | .ok a => pure a | .error e => die s!"{dir}/lake-manifest.json: packages: {e}"
  ps.toList.mapM fun p => do
    let name := (p.getObjValAs? String "name").toOption.getD "?"
    let s (k : String) := (p.getObjValAs? String k).toOption.getD ""
    match s "type" with
    | "path" =>
      let d := dir / s "dir"
      unless ← d.pathExists do die s!"package `{name}`: directory {d} not found"
      pure (name, s!"path:{← IO.FS.realPath d}")
    | "git" => pure (name, s!"git:{s "url"}@{s "rev"}/{s "subDir"}")
    | t => die s!"package `{name}`: unsupported dependency type {t}"

/-- Top-level module roots the implementation package must not define: the framework's, the
substrate's, the spec's and the Lean toolchain's (whose modules the audit trusts without checking
them). A module of the same name would let the implementation replace them or pass for them. -/
def reservedRoots (cfg : Config) : List String :=
  ["MakeItLean", "MakeItLeanTest", "LeanKV", "LeanKVImpl", "LeanKVSol", "Mil", "MilPins", "MilRec",
   "Init", "Std", "Lean", "Lake",
   (cfg.specModule.takeWhile (· != '.')).toString]

/-- The implementation builds against exactly the frozen spec's dependencies:
- its lakefile's only `require` is the spec package (`require <spec> from ".."`);
- it defines no module under a framework, substrate or spec root;
- its manifest resolves the spec package to the spec directory, and every other package to the
  same place (path) or commit (git) as the spec's manifest, and nothing else.
Otherwise an implementation could build the spec, the gates or the substrate from its own copy:
`spec.lock` covers files, not what they import. -/
def checkDeps (cfg : Config) (base : FilePath) : IO Unit := do
  let base ← IO.FS.realPath base
  let impl ← IO.FS.realPath (base / cfg.implDir)
  let specPkg ← packageName (base / "lakefile.lean")
  let want := s!"require {specPkg} from \"..\""
  let reqs := ((← IO.FS.readFile (impl / "lakefile.lean")).splitOn "\n").filterMap fun l =>
    let t := l.trimAscii.toString
    if t.startsWith "require " || t.startsWith "require\t" then some t else none
  unless reqs == [want] do
    die s!"dependency check: {impl}/lakefile.lean must require only the spec package (`{want}`); found {reqs}"
  for e in ← impl.readDir do
    let stem := (e.path.fileStem.getD e.fileName)
    if (reservedRoots cfg).contains stem then
      die s!"dependency check: {e.path} would define modules under `{stem}`, which belongs to the framework, the substrate or the spec"
  let spec ← manifestIds base
  let got ← manifestIds impl
  let expected := (specPkg, s!"path:{base}") :: spec
  let fmt (l : List (String × String)) := l.map (fun (n, i) => s!"{n} ({i})")
  let missing := expected.filter (!got.contains ·)
  let extra := got.filter (!expected.contains ·)
  unless missing.isEmpty && extra.isEmpty do
    die s!"dependency check: the implementation's dependencies differ from the frozen spec's (run `lake update` in {impl} after restoring its lakefile).\n  expected but missing: {fmt missing}\n  unexpected: {fmt extra}"

/-- Directories a sandbox covers with an empty one: other people's files, and `/run`, whose sockets lead
out of any sandbox (`docker.sock`; WSL's interop socket starts Windows programs). A read-only bind
does not stop a process from talking to a socket. -/
def coveredDirs : IO (List String) :=
  ["/home", "/root", "/mnt", "/media", "/run", "/tmp", "/var/tmp", "/srv"].filterM fun d => do
    let some m ← (try some <$> (d : FilePath).symlinkMetadata catch _ => Pure.pure none) | return false
    return m.type == .dir

/-- The Lean toolchain of the spec package in `base` (its `lean-toolchain` is locked). -/
def toolchain (base : FilePath) : IO FilePath := do
  IO.FS.realPath (← capture "lean" #["--print-prefix"] base).trimAscii.toString

/-- `bwrap` arguments (up to the command) for running code `mil` does not trust, or a program that
reads what such code produced. The file system is read-only and without the directories above; `ro`
paths are put back, `rw` paths are the only writable ones. No network, no other processes, an empty
environment. Mounts apply in order. -/
def sandboxArgs (tc : FilePath) (ro rw : List FilePath) (cwd : FilePath) (env : List (String × String) := []) :
    IO (Array String) := do
  let bind (flag : String) (p : FilePath) := [flag, p.toString, p.toString]
  return (["--ro-bind", "/", "/"] ++ (← coveredDirs).flatMap (["--tmpfs", ·]) ++
    ["--dev", "/dev", "--proc", "/proc", "--dir", "/tmp/home", "--unshare-all", "--die-with-parent",
     "--new-session", "--clearenv", "--setenv", "HOME", "/tmp/home",
     "--setenv", "PATH", s!"{tc}/bin:/usr/local/bin:/usr/bin:/bin"] ++
    env.flatMap (fun (k, v) => ["--setenv", k, v]) ++
    (tc :: ro).flatMap (bind "--ro-bind") ++ rw.flatMap (bind "--bind") ++ ["--chdir", cwd.toString, "--"]).toArray

/-- Lean source without its comments (nested block comments and strings as Lean reads them). -/
partial def stripComments (src : String) : String :=
  let rec go (out : List Char) (inStr : Bool) (depth : Nat) : List Char → List Char
    | [] => out
    | '\\' :: c :: r => if inStr then go (c :: '\\' :: out) true 0 r
        else if depth > 0 then go out false depth (c :: r) else go ('\\' :: out) false 0 (c :: r)
    | '/' :: '-' :: r => if inStr then go ('-' :: '/' :: out) true 0 r else go out false (depth + 1) r
    | '-' :: '/' :: r => if depth > 0 then go (if depth == 1 then ' ' :: out else out) false (depth - 1) r
        else go ('-' :: out) inStr 0 ('/' :: r)
    | '-' :: '-' :: r => if inStr then go ('-' :: out) true 0 ('-' :: r)
        else if depth > 0 then go out false depth ('-' :: r) else go out false 0 (r.dropWhile (· != '\n'))
    | c :: r => if depth > 0 then go out false depth r else go (c :: out) (if c == '"' then !inStr else inStr) 0 r
  String.ofList (go [] false 0 src.toList).reverse

/-- An identifier or string of a lakefile without its quotes: `foo`, `«foo-bar»`, `"foo-bar"`. -/
def unquoted (s : String) : String :=
  let cut (a b : String) := if s.length > 2 && s.startsWith a && s.endsWith b then some ((s.drop 1).dropEnd 1).toString else none
  ((cut "«" "»") <|> (cut "\"" "\"")).getD s

/-- A lakefile's declarations and fields, one per element: no comments, no blank lines, a value on
several lines joined to one, attributes dropped, every space a plain one. -/
def lakefileLines (src : String) : List String := Id.run do
  let mut out := []
  let mut open? := ""
  for raw in (stripComments src).splitOn "\n" do
    let l := (open? ++ raw.map fun c => if c.isWhitespace then ' ' else c).trimAscii.toString
    -- (`f #["-O2"] "cc"` is complete: joining it to what follows would hide the next declaration)
    let openArray := match (l.splitOn "#[").reverse with
      | last :: _ :: _ => !last.contains ']'
      | _ => false
    if l.endsWith ":=" || openArray then open? := l ++ " " else
    open? := ""
    let l := if l.startsWith "@[default_target]" then (l.drop 17).trimAscii.toString else l
    unless l.isEmpty do out := out ++ [l]
  return if open?.isEmpty then out else out ++ [open?]

/-- The lines of an implementation's lakefile that are not plain declarations. A lakefile is a Lean
program that Lake runs whenever it opens the package, so `mil` accepts only what cannot compute:
packages, libraries and executables whose fields are literals. `srcDir` is not among them: with it, a
second source for a module could be checked while the first is compiled into the program. -/
def lakefileOddLines (src : String) : List String := Id.run do
  let word (s : String) := (s.take 1).toString.all (fun c => c.isAlphanum || c == '_') && !s.isEmpty &&
    s.all fun c => c.isAlphanum || "_-.".any (· == c)
  let name (s : String) := s.startsWith "`" && word (s.drop 1).toString
  -- any plain string (no escapes); an interpolated one starts with `s!`
  let str (s : String) := s.length ≥ 2 && s.startsWith "\"" && s.endsWith "\"" &&
    ((s.drop 1).dropEnd 1).toString.all fun c => c != '"' && c != '\\'
  let glob (s : String) := name s || [".submodules ", ".andSubmodules ", ".one "].any fun p =>
    s.startsWith p && name (s.drop p.length).toString
  let array (elem : String → Bool) (s : String) := s.startsWith "#[" && s.endsWith "]" &&
    (((s.drop 2).dropEnd 1).toString.splitOn ",").all fun e => e.trimAscii.isEmpty || elem e.trimAscii.toString
  let bool (s : String) := s == "true" || s == "false"
  let literal (s : String) := name s || str s || bool s || (!s.isEmpty && s.all Char.isDigit)
  -- `⟨`autoImplicit, false⟩`, taken apart at its comma
  let option (s : String) := literal (((if s.startsWith "⟨" then s.drop 1 else s.drop 0).toString.dropEndWhile (· == '⟩')).toString)
  let version (s : String) := str s || (s.startsWith "v!" && str (s.drop 2).toString)
  let fields : List (String × (String → Bool)) := [("roots", array glob), ("globs", array glob),
    ("exeName", str), ("root", name), ("packagesDir", str), ("supportInterpreter", bool),
    ("version", version), ("description", str), ("keywords", array str), ("leanOptions", array option)]
  let ok (l : String) : Bool :=
    let ws := (l.splitOn " ").filter (· != "")
    l == "import Lake" ||
    (match ws with
      | "open" :: ns => !ns.isEmpty && ns.all (["Lake", "DSL", "System"].contains ·)
      | [k, n] | [k, n, "where"] => ["package", "lean_lib", "lean_exe"].contains k && word (unquoted n)
      | ["require", n, "from", p] => word n && str p
      | _ => false) ||
    (match l.splitOn " := " with
      | [k, v] => fields.any fun (n, value) => n == k.trimAscii.toString && value v.trimAscii.toString
      | _ => false)
  return (lakefileLines src).filter (!ok ·)

/-- The `lean_exe`s a (checked) lakefile declares: target, root module, binary name. A field given
twice shows as a root no module has. -/
def executables (src : String) : List (String × String × String) := Id.run do
  let mut out := []
  let mut cur : Option (String × Option String × Option String) := none
  let done (e : String × Option String × Option String) := (e.1, e.2.1.getD e.1, e.2.2.getD e.1)
  for l in lakefileLines src do
    match l.splitOn " := " with
    | [k, v] =>
      let (k, v) := (k.trimAscii.toString, v.trimAscii.toString)
      if k == "root" then cur := cur.map fun (t, r, e) => (t, some (if r.isSome then "(two roots)" else (v.drop 1).toString), e)
      if k == "exeName" then cur := cur.map fun (t, r, e) => (t, r, some (if e.isSome then "(two names)" else unquoted v))
    | _ =>
      out := out ++ (cur.map done).toList
      cur := match (l.splitOn " ").filter (· != "") with
        | "lean_exe" :: n :: _ => some (unquoted n, none, none)
        | _ => none
  return out ++ (cur.map done).toList

/-- The one executable built from module `root`, as `target:binary name`. The self-test runs these
programs, so which they are is `mil`'s to decide: exactly one executable has that root, and no two
write the same file. -/
def executableOf (impl : FilePath) (root : String) : IO String := do
  let exes := executables (← IO.FS.readFile (impl / "lakefile.lean"))
  let bins := exes.map (·.2.2)
  if bins.eraseDups.length != bins.length then
    die s!"self-test: two executables of {impl}/lakefile.lean have the same `exeName` ({bins}): one would overwrite the other"
  if bins.any fun b => b.isEmpty || !b.all (fun c => c.isAlphanum || c == '-' || c == '_') then
    die s!"self-test: an `exeName` in {impl}/lakefile.lean is not a plain file name ({bins})"
  match exes.filter (·.2.1 == root) with
  | [(target, _, bin)] => return s!"{target}:{bin}"
  | found => die s!"self-test: {impl}/lakefile.lean must declare exactly one `lean_exe` with root `{root}`; found {found.map (·.1)}"

/-- Refuse an implementation whose build script could run code, or whose git dependencies are
clones of its own (which its build could write to). -/
def checkLakefile (impl : FilePath) : IO Unit := do
  let f := impl / "lakefile.lean"
  let odd := lakefileOddLines (← IO.FS.readFile f)
  unless odd.isEmpty do
    die s!"build script check: {f} may only declare packages, libraries and executables with literal fields (roots, globs, root, exeName, supportInterpreter, packagesDir, leanOptions, version, description, keywords), because a lakefile is a program Lake runs. Not allowed:\n  {"\n  ".intercalate odd}"
  let m := impl / "lake-manifest.json"
  if ← m.pathExists then
    let j ← IO.ofExcept (Json.parse (← IO.FS.readFile m))
    let ps := (j.getObjValAs? (Array Json) "packages").toOption.getD #[]
    let dir := (j.getObjValAs? String "packagesDir").toOption.getD ".lake/packages"
    if ps.any (fun p => (p.getObjValAs? String "type").toOption == some "git") && !dir.startsWith "../" then
      die s!"build script check: {impl} keeps its own clones of its dependencies in {dir}. Share the spec package's: `packagesDir := \"../.lake/packages\"` in its lakefile, then `lake update`"

/-- Resolve the implementation's dependencies (`lake update`). Outside the sandbox: it writes the
manifest and may fetch, and with a declarative lakefile (checked first, and read from its text, not
from a compiled copy an earlier build could have planted) it runs no code of the implementation. -/
def implUpdate (impl : FilePath) : IO Unit := do
  checkLakefile impl
  let compiled := impl / ".lake" / "config"
  if ← compiled.pathExists then IO.FS.removeDirAll compiled
  run "lake" #["update"] impl

/-- The `bwrap` arguments for a Lake command on the implementation: everything read-only except its
`.lake`, so building it cannot change the spec, the sources, a dependency, `mil` or anything else. -/
def implSandbox (cfg : Config) (base : FilePath) : IO (Array String) := do
  let base ← IO.FS.realPath base
  let impl ← IO.FS.realPath (base / cfg.implDir)
  checkLakefile impl
  let out := impl / ".lake"
  if (← (try some <$> out.symlinkMetadata catch _ => Pure.pure none)).any (·.type != .dir) then
    die s!"{out} is not a directory"
  IO.FS.createDirAll out
  unless ← (impl / "lake-manifest.json").pathExists do implUpdate impl  -- a fresh app
  sandboxArgs (← toolchain base) ((← pathPackages base) ++ [base]) [out] impl

/-- Run Lake on the implementation, in the sandbox. -/
def implLake (cfg : Config) (base : FilePath) (args : Array String) : IO Unit := do
  let box ← implSandbox cfg base
  let child ← IO.Process.spawn { cmd := "bwrap", args := box ++ #["lake"] ++ args }
  let rc ← child.wait
  unless rc == 0 do
    die s!"`lake {" ".intercalate args.toList}` failed (exit {rc}) in the implementation's sandbox (only impl/.lake is writable, no network; `mil doctor` checks the sandbox itself)"

/-- The libraries a package's build file declares (`lakefile.lean` or `lakefile.toml`), and its
`extern_lib`s. -/
def librariesOf (buildFile : FilePath) : IO (List String × List String) := do
  let src ← IO.FS.readFile buildFile
  if buildFile.extension == some "toml" then
    -- `[[lean_lib]]` tables, each with a `name = "…"`
    let mut libs := []
    let mut inLib := false
    for l in src.splitOn "\n" do
      let l := ((l.map fun c => if c.isWhitespace then ' ' else c).trimAscii).toString
      if l.startsWith "[" then inLib := l.replace " " "" |>.startsWith "[[lean_lib]]"
      if inLib then if let k :: v :: _ := l.splitOn "=" then
        if k.trimAscii.toString == "name" then
          libs := libs ++ [((v.trimAscii.toString.drop 1).takeWhile (fun c => c != '"' && c != '\'')).toString]
    return (libs, [])
  let mut libs := []
  let mut ext := []
  for l in lakefileLines src do
    -- an attribute on the same line: `@[default_target] lean_lib Foo`
    let l := if l.startsWith "@[" then ((l.dropWhile (· != ']')).drop 1).trimAscii.toString else l
    match (l.splitOn " ").filter (· != "") with
    | "lean_lib" :: n :: _ => libs := libs ++ [unquoted n]
    | "extern_lib" :: n :: _ => ext := ext ++ [unquoted n]
    | _ => Pure.pure ()
  return (libs, ext)

/-- Build what the implementation needs from its dependencies, outside the sandbox and from the
spec package's workspace (locked, and not the implementation's code): the sandboxed build finds them
finished, and could not write them. For an app with an executable that includes the object files it links. -/
def buildDeps (cfg : Config) (base : FilePath) : IO Unit := do
  run "lake" #["build"] base
  let j ← IO.ofExcept (Json.parse (← IO.FS.readFile (base / "lake-manifest.json")))
  let pkgsDir := (j.getObjValAs? String "packagesDir").toOption.getD ".lake/packages"
  let deps := ((j.getObjValAs? (Array Json) "packages").toOption.getD #[]).toList.map fun p =>
    let s (k : String) := (p.getObjValAs? String k).toOption.getD ""
    let dir := if s "type" == "git" then base / pkgsDir / s "name" / s "subDir" else base / s "dir"
    (s "name", dir / (if s "configFile" == "" then "lakefile.lean" else s "configFile"))
  let links := !cfg.pure || !(executables (← IO.FS.readFile (base / cfg.implDir / "lakefile.lean"))).isEmpty
  let mut targets := #[]
  for (pkg, file) in (← packageName (base / "lakefile.lean"), base / "lakefile.lean") :: deps do
    let (libs, ext) ← librariesOf file
    for n in libs do
      unless n.endsWith "Test" || n.endsWith "Tools" do
        targets := targets.push s!"{pkg}/{n}{if links then ":static" else ""}"
    if links then targets := targets ++ (ext.map (s!"{pkg}/{·}")).toArray
  run "lake" (#["build"] ++ targets) base

/-- Run `lake comparator` on a built implementation package in a **staged judge workspace**: a
fresh temporary directory holding copies (sources and prebuilt `.lake`) of only the packages this
implementation needs, at their paths relative to their common ancestor. Locked relative `require`s
resolve unchanged, the comparator's sandbox sees only these copies, and judge runs share nothing,
so they can run in parallel. `MIL_KEEP_JUDGE=1` keeps the directory for inspection. -/
def stagedComparator (implDir : FilePath) (judgeCfg : Json) (paranoid : Bool) : IO Unit := do
  let impl ← IO.FS.realPath implDir
  let pkgs := impl :: (← pathPackages impl)
  -- the common ancestor of every package
  let cs := pkgs.map comps
  let common0 := (cs.head!.zip (List.range cs.head!.length)).takeWhile (fun (c, i) =>
    cs.all fun l => l[i]? == some c) |>.map (·.1)
  -- if a package *is* the common ancestor (LeanKV: `impl/` and its parent), go one level up, so
  -- every package keeps a non-empty relative path
  let common := if cs.any (·.length == common0.length) then common0.dropLast else common0
  let rel (p : FilePath) : String := "/".intercalate ((comps p).drop common.length)
  -- copy only outermost packages (a nested one, e.g. `impl/` under its spec package, comes along)
  let isUnder (a b : FilePath) : Bool := a != b && (comps b).isPrefixOf (comps a)
  let tops := (pkgs.eraseDups).filter fun p => !pkgs.any (isUnder p ·)
  let stage : FilePath := (← capture "mktemp" #["-d", "-t", "mil-judge-XXXXXX"]).trimAscii.toString
  try
    for p in tops do
      let dst := stage / rel p
      IO.FS.createDirAll (dst.parent.getD stage)
      run "cp" #["-a", p.toString, dst.toString]
    let tc := impl / "lean-toolchain"
    if ← tc.pathExists then IO.FS.writeFile (stage / "lean-toolchain") (← IO.FS.readFile tc)
    let pkgName ← packageName (impl / "lakefile.lean")
    -- the implementation's packages directory (where its git dependencies are cloned), as staged
    let pkgsDir ← do
      let j ← IO.ofExcept (Json.parse (← IO.FS.readFile (impl / "lake-manifest.json")))
      let d := (j.getObjValAs? String "packagesDir").toOption.getD ".lake/packages"
      let abs := impl / d
      if ← abs.pathExists then pure (rel (← IO.FS.realPath abs)) else pure (rel impl ++ "/" ++ d)
    IO.FS.writeFile (stage / "lakefile.lean")
      s!"import Lake\nopen Lake DSL\n\n/-! Staged judge workspace, generated by `mil`. Git dependencies are the implementation's own clones. -/\npackage milJudge where\n  packagesDir := \"{pkgsDir}\"\n\nrequire {pkgName} from \"{rel impl}\"\n"
    IO.FS.writeFile (stage / "judge.json") judgeCfg.pretty
    -- the stage's own `.lake` and manifest and the implementation's `.lake` are writable; the
    -- copies of every other package are not, so the challenge stays the frozen spec's
    let stage ← IO.FS.realPath stage
    let tcDir ← toolchain impl
    let implOut := stage / rel impl / ".lake"
    IO.FS.createDirAll implOut
    let box ← sandboxArgs tcDir [] [stage] stage
    let box := box.pop ++ (pkgs.eraseDups.flatMap fun p =>
      let d := (stage / rel p).toString; ["--ro-bind", d, d]).toArray ++
      #["--bind", implOut.toString, implOut.toString, "--"]
    let quiet (args : Array String) : IO Unit := do
      let out ← IO.Process.output { cmd := "bwrap", args := box ++ #["lake"] ++ args }
      unless out.exitCode == 0 do die s!"staged judge: `lake {" ".intercalate args.toList}` failed:\n{out.stdout}{out.stderr}"
    quiet #["update"]
    -- `lake update` resolved the staged lakefiles afresh: every package must be the staged copy
    -- of what the implementation's manifest resolved (or the same git commit), and nothing else
    let implIds ← manifestIds impl
    let stageReal ← IO.FS.realPath stage
    let restage (id : String) : String :=
      if id.startsWith "path:" then s!"path:{stageReal}/{rel ⟨(id.drop 5).toString⟩}" else id
    let expected := (pkgName, s!"path:{stageReal}/{rel impl}") :: implIds.map (fun (n, i) => (n, restage i))
    let staged ← manifestIds stage
    let odd := staged.filter (!expected.contains ·)
    unless odd.isEmpty && staged.length == expected.length do
      die s!"staged judge: the staged workspace resolved packages other than the implementation's: {odd.map (fun (n, i) => s!"{n} ({i})")}"
    let mods := ["challenge_module", "solution_module"].filterMap (judgeCfg.getObjValAs? String · |>.toOption)
    quiet (#["build"] ++ mods.toArray)
    -- the comparator reads the packages' build scripts itself: from their text, not from what the
    -- sandboxed build left compiled
    let compiled := stage / ".lake" / "config"
    if ← compiled.pathExists then IO.FS.removeDirAll compiled
    let args := #["comparator", "--config=judge.json"] ++ (if paranoid then #["--paranoid"] else #[])
    -- its own sandbox leaves `/run` and `/mnt` visible: run all of it where they are not. (It
    -- mounts the user's runtime directory, which must exist.)
    let uid := (← capture "id" #["-u"]).trimAscii.toString
    let outer ← sandboxArgs tcDir [] [stage] stage
    let outer := outer.pop ++ #["--dir", s!"/run/user/{uid}", "--"]
    let out ← IO.Process.output { cmd := "bwrap", args := outer ++ #["lake"] ++ args }
    let all := (out.stdout ++ out.stderr).splitOn "\n"
    let errs := all.filter (·.startsWith "error")
    -- a sandbox that could not start prints `bwrap: …` and a bare "Child exited": no verdict
    let envFail := errs.all (·.startsWith "error: Child exited") || all.any (·.startsWith "bwrap:")
    if out.exitCode == 0 then IO.println "ACCEPTED: all obligations proven against the spec"
    else if errs.isEmpty || envFail then
      -- no verdict lines: usually the sandbox or the environment, not the proofs (Experiment B:
      -- bubblewrap blocked inside Codex's sandbox printed only a generic child failure)
      let lines := ((out.stdout ++ out.stderr).splitOn "\n").filter (!·.isEmpty)
      die ("REJECTED, but with no verdict: the checker's sandbox or environment failed, not the proofs. Run `mil doctor`; MIL_KEEP_JUDGE=1 keeps the stage. Comparator output ends:\n"
        ++ "\n".intercalate (lines.drop (lines.length - 25)))
    else die ("REJECTED:\n" ++ "\n".intercalate errs)
  finally
    if (← IO.getEnv "MIL_KEEP_JUDGE").isSome then IO.eprintln s!"staged judge kept at {stage}"
    else IO.FS.removeDirAll stage

/-- The contract gate: the elaborated spec's holes and obligations are exactly `mil.json`'s, so no
theorem escapes the comparator by naming a hole without being listed. -/
def contract (cfgPath : FilePath) : IO Unit := do
  let cfg ← loadConfig cfgPath
  let base := cfgPath.parent.getD "."
  let names (l : List (String × String)) := " ".intercalate (l.map (·.1))
  let file := base / ".mil_contract.lean"
  IO.FS.writeFile file s!"import {cfg.specModule}\nimport MakeItLean.Gates\n#assert_contract {cfg.specModule} ({names cfg.holes}) ({names cfg.obligations})\n"
  try run "lake" #["env", "lean", ".mil_contract.lean"] base
  finally IO.FS.removeFile file

/-- The app's framework version against this `mil` (docs/COMPATIBILITY.md). An app newer than
`mil` is refused (update the framework checkout); one older than `minSupported` is refused (run
`mil upgrade`). An external app's pinned framework must be the version its `mil.json` names. An
app with no `framework_version` predates versioning: legacy rules, with a warning. -/
def frameworkCheck (cfg : Config) (base : FilePath) : IO Unit := do
  -- the implementation's file is not locked, and it says which Lean compiles, replays and judges
  let lean (dir : FilePath) : IO String := do
    let f := dir / "lean-toolchain"
    if ← f.pathExists then return (← IO.FS.readFile f).trimAscii.toString else return "(no lean-toolchain)"
  let (spec, impl) := (← lean base, ← lean (base / cfg.implDir))
  unless spec == impl do die s!"{cfg.implDir}/lean-toolchain names {impl}, but the spec is for {spec}: they must be the same"
  let mv ← milVersion
  match cfg.frameworkVersion with
  | none =>
    IO.println s!"WARNING: mil.json has no framework_version (an app from before versioning): legacy rules apply. `mil upgrade {base / "mil.json"}` moves it to framework {mv}."
  | some v =>
    if versionLt mv v then
      die s!"this app is for framework {v}, but this mil is {mv}: update the framework checkout (MIL_HOME) to {v} or later"
    if versionLt v minSupported then
      die s!"this app is for framework {v}; this mil ({mv}) audits apps for framework {minSupported} or later. Run `mil upgrade {base / "mil.json"}` (it changes locked files: a new sign-off)."
    let pinned := base / ".lake" / "packages" / "makeitlean" / "VERSION"
    if ← pinned.pathExists then
      let pv := (← IO.FS.readFile pinned).trimAscii.toString
      if pv != v then
        die s!"mil.json names framework {v}, but the app's lakefile pins framework {pv}: they must agree (`mil upgrade`)"

/-- `mil judge`: generate the solution, build, and run the comparator in a staged judge workspace. -/
def judge (cfgPath : FilePath) (paranoid : Bool) (checkVersion : Bool := true) : IO Unit := do
  let cfg ← loadConfig cfgPath
  let base ← IO.FS.realPath (cfgPath.parent.getD ".")
  if checkVersion then frameworkCheck cfg base
  checkLakefile (base / cfg.implDir)
  buildDeps cfg base
  -- before the builds too, for a clear message: the sandbox stops Lake from building any other dependency
  if ← (base / cfg.implDir / "lake-manifest.json").pathExists then checkDeps cfg base
  contract cfgPath
  solution cfgPath
  implLake cfg base #["build"]
  -- build the solution in place too (not a default target in the pure template): the audit's
  -- verified-code check imports it, and the staged copy then replays it instead of rebuilding
  implLake cfg base #["build", cfg.solutionModule]
  -- after the builds, so the manifests checked are the ones the builds used
  checkDeps cfg base
  let judgeCfg := Json.mkObj [
    ("challenge_module", cfg.specModule), ("solution_module", cfg.solutionModule),
    ("theorem_names", toJson (cfg.obligations.map (·.1))),
    ("definition_names", toJson (cfg.holes.map (·.1))),
    ("permitted_axioms", toJson ["propext", "Quot.sound", "Classical.choice"])]
  stagedComparator (base / cfg.implDir) judgeCfg paranoid

/-- `mil comparator <impl_dir> <config.json>`: the staged comparator for a package that has its
own comparator config instead of a `mil.json` (LeanKV). The package must already be built. -/
def comparatorCmd (implDir cfgFile : String) (paranoid : Bool) : IO Unit := do
  match Json.parse (← IO.FS.readFile cfgFile) with
  | .ok j => stagedComparator implDir j paranoid
  | .error e => die s!"{cfgFile}: {e}"

/-- Files covered by the lock. -/
def lockList (cfg : Config) : List String :=
  -- an app with an `audit` section also locks the spec's resolved dependencies (the spec's
  -- meaning depends on them); legacy locks, frozen before this, cover only the files
  ["lean-toolchain", "lakefile.lean", "mil.json"] ++
    (if cfg.audit.isSome then ["lake-manifest.json"] else []) ++ cfg.lockFiles

/-- The modules a Lean source imports: its first words are `module`, `prelude` and `import`s with modifiers. -/
def importsOf (src : String) : List String :=
  let words := ((stripComments src).map fun c => if c.isWhitespace then ' ' else c).splitOn " " |>.filter (· != "")
  let rec go : List String → List String
    | "import" :: "all" :: m :: r => m :: go r
    | "import" :: m :: r => m :: go r
    | w :: r => if ["module", "prelude", "public", "meta"].contains w then go r else []
    | [] => []
  go words

/-- The lock must cover the whole spec: every source of this app that `spec_module` is built from, and no
module kept outside `spec_module`'s own names (the review and the spec gates look there). A dependency by
path is in no lock, so it may only be in the framework's own checkout, or in a clone made at a locked commit. -/
partial def lockCovers (cfg : Config) (base : FilePath) : IO Unit := do
  let file (m : String) := m.replace "." "/" ++ ".lean"
  let rec go (seen : List String) : List String → IO (List String)
    | [] => return seen
    | m :: todo => do
      if m.contains '«' then die s!"spec lock: the spec imports {m}: name modules without «…», so that mil finds their files"
      if seen.contains m || !(← (base / file m).pathExists) then go seen todo
      else go (seen ++ [m]) (importsOf (← IO.FS.readFile (base / file m)) ++ todo)
  let mods ← go [] (cfg.specModule :: cfg.lockFiles.filterMap fun f =>
    if f.endsWith ".lean" then some ((f.dropEnd 5).toString.replace "/" ".") else none)
  let outside := mods.filter fun m => m != cfg.specModule && !m.startsWith (cfg.specModule ++ ".")
  unless outside.isEmpty do
    die s!"spec lock: the spec is built from {outside}, outside {cfg.specModule}: the review and the spec's gates would not show them. Move them to {cfg.specModule.replace "." "/"}/"
  let missing := (mods.map file).filter (!(lockList cfg).contains ·)
  unless missing.isEmpty do
    die s!"spec lock: the spec is built from files that mil.json's `lock_files` leaves out: {missing}. They could change after the sign-off. Add them (a frozen app then needs a new sign-off)"
  let home := comps (← IO.FS.realPath (← milHome))
  let clones := comps ((← IO.FS.realPath base) / ".lake" / "packages")
  for p in ← pathPackages base do
    unless home.isPrefixOf (comps p) || clones.isPrefixOf (comps p) do
      die s!"spec lock: the spec depends on {p} by path, so the lock cannot cover it. Require it by git, at a commit"

/-- The lock id: the sha256 of spec.lock itself (sign-off line included). The user keeps it
outside the app directory; `--lock <id>` checks the directory's spec.lock against it. -/
def lockId (base : FilePath) : IO String := do
  let out ← capture "sha256sum" #["spec.lock"] base
  return (out.trimAscii.toString.splitOn " ").head!

/-- `mil freeze`: write spec.lock (refuses if one exists). -/
def freeze (cfgPath : FilePath) (who : String) : IO Unit := do
  let cfg ← loadConfig cfgPath
  let base := cfgPath.parent.getD "."
  if ← (base / "spec.lock").pathExists then die "spec.lock exists: the spec is frozen; changes need a new sign-off"
  run "lake" #["build"] base
  lockCovers cfg base
  let sums ← capture "sha256sum" (lockList cfg).toArray base
  IO.FS.writeFile (base / "spec.lock") s!"# Frozen spec. Signed off by: {who}\n{sums}"
  let id ← lockId base
  IO.println s!"Frozen ({(lockList cfg).length} files).\nSpec lock id: {id}\n\
    Keep this id outside the app directory (your notes, CI settings): anyone who can write the \
    directory can rewrite spec.lock, so only `mil audit --lock {id} <mil.json>` shows the spec is \
    the one signed off."

/-- A lock id: 64 lowercase hex digits. -/
def isLockId (s : String) : Bool :=
  s.length == 64 && s.all fun c => c.isDigit || ('a' ≤ c && c ≤ 'f')

/-- `mil check-lock`: the frozen files are byte-for-byte what was signed off. With `expected`,
also that spec.lock itself is the signed-off one (its lock id): the hashes in spec.lock prove
only that the files match spec.lock, and an agent that can write the directory can rewrite both. -/
def checkLock (cfgPath : FilePath) (expected : Option String := none) : IO Unit := do
  let base := cfgPath.parent.getD "."
  unless ← (base / "spec.lock").pathExists do
    die s!"no spec.lock in {base}: the spec is not frozen (after the user's sign-off: `mil freeze`)"
  let lock ← IO.FS.readFile (base / "spec.lock")
  let body := "\n".intercalate (lock.splitOn "\n" |>.filter (!·.startsWith "#"))
  let spawnArgs : IO.Process.SpawnArgs :=
    { cmd := "sha256sum", args := #["--check", "--quiet"], cwd := some base, stdin := .piped }
  let child ← IO.Process.spawn spawnArgs
  let (stdin, child) ← child.takeStdin
  stdin.putStr body; stdin.flush
  let rc ← child.wait
  unless rc == 0 do die "spec.lock MISMATCH: the frozen spec was changed"
  -- `sha256sum --check` verifies only the lines present. Deleting a file's line from spec.lock
  -- and then editing that file would pass it, so the lock must also cover exactly the files
  -- mil.json declares. mil.json itself is always in that set, and its hash was just checked, so
  -- its `lock_files` cannot have been shortened.
  let cfg ← loadConfig cfgPath
  let listed := (body.splitOn "\n").filterMap fun l =>
    match (l.trimAscii.toString.splitOn " ").filter (· != "") with
    | _ :: f :: _ => some ((if f.startsWith "*" then (f.drop 1).toString else f))
    | _ => none
  let want := lockList cfg
  let missing := want.filter (!listed.contains ·)
  let extra := listed.filter (!want.contains ·)
  unless missing.isEmpty && extra.isEmpty do
    die s!"spec.lock MISMATCH: the lock does not cover exactly mil.json's files (missing: {missing}; unexpected: {extra})"
  lockCovers cfg base
  let id ← lockId base
  match expected with
  | some want =>
    unless id == want do
      die s!"spec lock id {id} differs from the signed-off id {want}: spec.lock was rewritten \
        after sign-off (the frozen spec may have been changed and re-hashed)"
    IO.println s!"spec.lock OK (lock id {id}, the signed-off id)"
  | none => IO.println s!"spec.lock OK (lock id {id}, not checked against a signed-off id: pass --lock <id>)"

/-- `mil review`: SPEC_REVIEW.md generated from the elaborated spec (`#spec_review`). -/
def review (cfgPath : FilePath) : IO Unit := do
  let cfg ← loadConfig cfgPath
  let base := cfgPath.parent.getD "."
  let pfx := cfg.specModule
  lockCovers cfg base
  -- from the sources shown, not from compiled files that might say something else
  if ← (base / ".lake").isDir then
    let built := base / ".lake" / "build"
    if ((← (try some <$> built.symlinkMetadata catch _ => Pure.pure none)).any (·.type == .dir)) then IO.FS.removeDirAll built
  IO.FS.writeFile (base / ".mil_review.lean") s!"import {pfx}\nimport MakeItLean.Review\n#spec_review {pfx} \"SPEC_REVIEW.md\"\n"
  -- An external app's build never imports MakeItLean.Review, so its git copy is not built yet.
  run "lake" #["build", pfx, "MakeItLean.Review"] base
  run "lake" #["env", "lean", ".mil_review.lean"] base
  IO.FS.removeFile (base / ".mil_review.lean")
  -- The evidence a reviewer most wants: the executable examples and the spec critic's checks.
  -- Shown verbatim from source; each line is checked by `lake build` (a failing `#guard` fails it).
  let guards (f : FilePath) : IO (List String) := do
    -- each `#guard` with its indented continuation lines, and the `-- ` comments that label them
    let (out, _) := ((← IO.FS.readFile f).splitOn "\n").foldl (init := (([] : List String), false))
      fun (acc, inGuard) l =>
        if l.startsWith "#guard" then (l :: acc, true)
        else if inGuard && l.startsWith " " then (l :: acc, true)
        else if l.startsWith "-- " then (l :: acc, false)
        else (acc, false)
    return out.reverse
  let mut extra := "\n## Executable examples (`#guard`, checked at build time)\n"
  for f in cfg.lockFiles.filter (·.endsWith ".lean") do
    let ls ← guards (base / f)
    if ls.any (·.startsWith "#guard") then
      extra := extra ++ s!"\n### `{f}`\n\n```lean\n" ++ "\n".intercalate ls ++ "\n```\n"
  let critic := base / ((pfx.takeWhile (· != '.')).toString) / "SpecCritic"
  if ← critic.isDir then
    extra := extra ++ "\n## Spec critic (wrong implementations and models the spec must reject)\n"
    for e in ← critic.readDir do
      if e.path.extension == some "lean" then
        extra := extra ++ s!"\n### `{e.fileName}`\n\n```lean\n" ++ "\n".intercalate (← guards e.path) ++ "\n```\n"
  else extra := extra ++ "\n## Spec critic\n\nNo `SpecCritic/` directory: the spec critic's checks are missing.\n"
  extra := extra ++ "\n## The frozen files in full\n\nWhat the sign-off covers, word for word. Anything the lists above leave out \
    (private definitions, instances, notation) is here.\n"
  for f in cfg.lockFiles do
    extra := extra ++ s!"\n### `{f}` (all of it)\n\n`````{if f.endsWith ".lean" then "lean" else ""}\n{(← IO.FS.readFile (base / f)).trimAsciiEnd}\n`````\n"
  IO.FS.writeFile (base / "SPEC_REVIEW.md") ((← IO.FS.readFile (base / "SPEC_REVIEW.md")) ++ extra)

/-- Where an app outside the checkout fetches the framework from: `MIL_GIT_URL` / `MIL_GIT_REV`,
else the checkout's `origin` URL and its `HEAD` commit (pinned, so the build is reproducible). -/
def gitSource (home : FilePath) : IO (String × String) := do
  let g (args : Array String) : IO String := do
    return (← capture "git" (#["-C", home.toString] ++ args)).trimAscii.toString
  let url ← match ← IO.getEnv "MIL_GIT_URL" with
    | some u => pure u
    | none => g #["remote", "get-url", "origin"]
  let rev ← match ← IO.getEnv "MIL_GIT_REV" with
    | some r => pure r
    | none => g #["rev-parse", "HEAD"]
  if (← g #["status", "--porcelain", "--untracked-files=no"]) != "" then
    IO.eprintln s!"warning: {home} has uncommitted changes; the app pins commit {rev}, which does not have them"
  -- nested, not `a && (← b)`: a `←` inside the condition would run even when `a` is false
  if (← IO.getEnv "MIL_GIT_URL").isNone then
    if (← g #["branch", "-r", "--contains", rev]) == "" then
      IO.eprintln s!"warning: commit {rev} is on no remote branch; push it, or `lake update` cannot fetch it"
  return (url, rev)

/-- Rewrite every `"MIL_ROOT/<sub>"` (a template's path `require`) into a pinned git require
`git "<url>" @ "<rev>" / "<sub>"`. -/
def gitRequires (s url rev : String) : String :=
  match s.splitOn "\"MIL_ROOT/" with
  | first :: rest@(_ :: _) => first ++ String.join (rest.map fun chunk =>
      match chunk.splitOn "\"" with
      | sub :: tl => s!"git \"{url}\" @ \"{rev}\" / \"{sub}\"" ++ "\"".intercalate tl
      | [] => chunk)
  | _ => s

/-- `mil init --agent claude|codex` (apps outside the checkout): the agent's instructions. The
framework docs are written for apps inside the checkout; a preamble maps their paths onto
`MIL_HOME` and this app, and the docs themselves are used unchanged. -/
def agentSetup (agent : String) (home app : FilePath) : IO Unit := do
  let h := home.toString
  let preamble := s!"# MakeItLean app outside the framework checkout

`mil init` created this app outside the MakeItLean checkout. The framework is at
`MIL_HOME = {h}`, and `mil` is `{h}/cli/.lake/build/bin/mil`. The framework's instructions are
written for apps inside the checkout; read them with this mapping:

- `agents/`, `knowledge/`, `templates/`, `tools/`, `lean/`, `cli/` and the worked examples
  (`examples/counter/`, `examples/ledger/`, `examples/kvstore/`) are under `MIL_HOME`. They are
  read-only to every role.
- `examples/<app>/` means this app: `{app}`.
- The app fetches the framework by a git require pinned to a commit (see `lakefile.lean`). That pin
  is part of the frozen spec once `spec.lock` exists; changing it needs a new sign-off.

"
  match agent with
  | "codex" =>
    let doc ← IO.FS.readFile (home / "agents" / "AGENTS.md")
    IO.FS.writeFile (app / "AGENTS.md") (preamble ++ "---\n\n" ++ doc)
    IO.println s!"wrote {app}/AGENTS.md (Codex reads it from the directory it starts in: start Codex in the app directory). No hooks: enforcement is `mil check-lock` and `mil audit`."
  | _ =>
    IO.FS.createDirAll (app / ".claude" / "agents")
    for e in ← (home / ".claude" / "agents").readDir do
      if e.fileName.startsWith "mil-" && e.path.extension == some "md" then
        let s ← IO.FS.readFile e.path
        let s := match s.splitOn "\n---\n" with
          | fm :: rest@(_ :: _) => fm ++ "\n---\n\n" ++ preamble ++ "\n---\n".intercalate rest
          | _ => preamble ++ s
        IO.FS.writeFile (app / ".claude" / "agents" / e.fileName) s
    let hook (script msg : String) : String :=
      "          {\n            \"type\": \"command\",\n            \"command\": \"python3 -I \\\"" ++ h ++
      "/tools/hooks/" ++ script ++ "\\\"\",\n            \"timeout\": 20,\n            \"statusMessage\": \"" ++ msg ++ "\"\n          }"
    IO.FS.writeFile (app / ".claude" / "settings.json")
      ("{\n  \"hooks\": {\n    \"PreToolUse\": [\n      {\n        \"matcher\": \"Edit|Write|MultiEdit|NotebookEdit|Bash\",\n        \"hooks\": [\n" ++
       hook "guard_locked.py" "Checking frozen spec files" ++ ",\n" ++
       hook "guard_role.py" "Checking agent role permissions" ++ "\n        ]\n      }\n    ]\n  }\n}\n")
    IO.FS.writeFile (app / "CLAUDE.md") (preamble ++
      s!"Follow `{h}/agents/AGENTS.md`. The role agents are in `.claude/agents/`; the guard hooks in `.claude/settings.json` enforce frozen files and role areas.\n")
    IO.println s!"wrote {app}/CLAUDE.md, .claude/settings.json (guard hooks) and .claude/agents/ (roles). Start Claude Code in the app directory so they apply."

/-- The implementation's module root (`CounterImpl`), from the solution's imports. -/
def implRoot (cfg : Config) : String :=
  (cfg.solutionImports.head?.getD "").takeWhile (· != '.') |>.toString

/-- The spec's module root (`Counter`). -/
def specRoot (cfg : Config) : String := (cfg.specModule.takeWhile (· != '.')).toString

/-- The model oracle `mil` generates for a substrate app: one call to `MakeItLean.Oracle.run` with
the frozen spec's `cstep`, started from `dec []` (the model of the empty store, where
`crash_consistent` starts too). Only the line protocol is the app's (`parseCmd`, `words`,
`render` in `Text.lean`, shared with the shell). Every name is fully qualified, so nothing the
implementation declares can stand in for the spec's. -/
def oracleSource (cfg : Config) (s : SubstrateCfg) : String :=
  let root := implRoot cfg
  let spec := cfg.specModule
  s!"-- GENERATED by mil from mil.json's `audit.substrate`. Do not edit: `mil check`, `mil selftest`
-- and `mil audit` require exactly this text. Regenerate it with `mil oracle <app>/mil.json`.
import {root}.Text
import MakeItLean.Oracle

/-!
# The model oracle (generated)

Answers protocol lines with the frozen spec's `cstep`, from `dec []` (the model of the empty
store). Only the line protocol (`{root}.parseCmd`, `{root}.words`, `{root}.render`) is the app's.
-/

def main : IO UInt32 :=
  MakeItLean.Oracle.run (fun l => {root}.parseCmd ({root}.words l)) {root}.render
    (fun (s : {s.state}) (c : {s.cmd} ByteArray) => {spec}.cstep s (c.map LeanKV.Spec.toBytes))
    ({spec}.dec []) (fun c => c.ctorIdx) (fun r => r.ctorIdx)
"

/-- Where the generated oracle lives: `impl/<Root>/Oracle.lean` (the template's `lean_exe` root). -/
def oraclePath (cfg : Config) (base : FilePath) : FilePath :=
  base / cfg.implDir / implRoot cfg / "Oracle.lean"

/-- `mil oracle <app>/mil.json`: write the generated oracle. -/
def oracleCmd (cfgPath : FilePath) : IO Unit := do
  let cfg ← loadConfig cfgPath
  let base := cfgPath.parent.getD "."
  let some s := cfg.audit.bind (·.substrate)
    | die "mil oracle: only a substrate app (mil.json with `audit.substrate`) has a generated oracle"
  IO.FS.writeFile (oraclePath cfg base) (oracleSource cfg s)
  IO.println s!"wrote {oraclePath cfg base} (the frozen spec's model as a process)"

/-- The oracle a differential test compares the shell with must be the one `mil` generates (apps
with `audit.substrate`); an app before that (legacy) keeps its own, with a warning. -/
def oracleCheck (cfg : Config) (base : FilePath) : IO Unit := do
  unless cfg.pure do
    for m in ["Shell", "Oracle"] do let _ ← executableOf (base / cfg.implDir) s!"{implRoot cfg}.{m}"
  match cfg.audit.bind (·.substrate) with
  | none =>
    unless cfg.pure do
      IO.println "WARNING: legacy app (no `audit.substrate`): its own oracle is used, not one mil generates"
  | some s =>
    let f := oraclePath cfg base
    let cur ← if ← f.pathExists then IO.FS.readFile f else Pure.pure ""
    unless cur == oracleSource cfg s do
      die s!"{f}: Oracle.lean is generated by mil from mil.json, and this file differs from it. The oracle must be the frozen spec's model, not code the implementation wrote. Restore it: mil oracle {base / "mil.json"}"
    IO.println "Oracle: generated by mil (the frozen spec's cstep, from dec [])"

/-- `mil init [--pure]`: copy templates/app (an app on the LeanKV substrate) or templates/pure (a
pure function) into `dir`, renaming `AppName`/`appname`. Inside the framework checkout the app
reaches the framework by relative paths (`MIL_ROOT` ↦ `../..`, as the examples do); anywhere else
by git requires pinned to a commit. -/
def init (name dir : String) (template : String := "app") (agent : Option String := none) : IO Unit := do
  let root ← milHome
  let tmpl := root / "templates" / template
  if ← (FilePath.mk dir).pathExists then die s!"{dir} already exists"
  -- it becomes module, package, program and GitHub variable names
  unless name.toList.head?.any Char.isAlpha && name.toList.all Char.isAlphanum do
    die s!"{name}: an app's name is made of letters and digits, a letter first (such as InvoiceSplit)"
  if ["Lean", "Lake", "Init", "Std", "Main", "Serve", "Check", "MakeItLean", "LeanKV", "LeanKVImpl", "AppName"].contains name then
    die s!"{name} is the name of a module the app uses: choose another"
  IO.FS.createDirAll ((FilePath.mk dir).parent.getD ".")
  run "cp" #["-r", tmpl.toString, dir]
  -- the parts of `bridge/` that are the same for every app
  if ← (tmpl / "bridge").pathExists then
    run "cp" #["-r", (root / "templates" / "bridge").toString ++ "/.", (FilePath.mk dir / "bridge").toString]
  let absDir ← IO.FS.realPath dir
  let inside := (comps root).isPrefixOf (comps absDir)
  let up := "/".intercalate (((comps absDir).drop (comps root).length).map fun _ => "..")
  let (url, rev) ← if inside then Pure.pure ("", "") else gitSource root
  -- GitHub's check of the app, for the repository it is in (it needs a framework commit to fetch)
  unless inside do run "cp" #["-r", (root / "templates" / "ci").toString, dir]
  let inRepo ← IO.Process.output { cmd := "git", args := #["-C", dir, "rev-parse", "--show-prefix"] }
  let appPath := if inRepo.exitCode != 0 || inRepo.stdout.trimAscii.isEmpty then "."
    else (inRepo.stdout.trimAscii.toString.dropEndWhile (· == '/')).toString
  let files := (← capture "find" #[dir, "-type", "f"]).splitOn "\n" |>.filter (· != "")
  let lower := name.decapitalize
  for f in files do
    let s := ((← IO.FS.readFile f).replace "AppName" name).replace "appname" lower
    -- MIL_TOOLS: the framework's tools/ directory, as seen from the app's impl/ directory
    let s := if inside then (s.replace "MIL_TOOLS" ("../" ++ up ++ "/tools")).replace "MIL_ROOT" up
      else gitRequires (s.replace "MIL_TOOLS" ("${MIL_HOME:-" ++ root.toString ++ "}/tools")) url rev
    let s := ((s.replace "MIL_FRAMEWORK_URL" url).replace "MIL_FRAMEWORK_REV" rev).replace "APP_PATH" appPath
    IO.FS.writeFile f s
  for d in (← capture "find" #[dir, "-depth", "-name", "*AppName*"]).splitOn "\n" |>.filter (· != "") do
    run "mv" #[d, d.replace "AppName" name]
  -- the framework version this app is created for (locked at the freeze with the rest of mil.json)
  let mj := FilePath.mk dir / "mil.json"
  let src ← IO.FS.readFile mj
  unless src.startsWith "{\n" do die s!"{mj}: expected a JSON object"
  IO.FS.writeFile mj (s!"\{\n  \"framework_version\": \"{← milVersion}\"," ++ (src.drop 1).toString)
  -- a substrate app's oracle is generated, never written by hand
  let cfg ← loadConfig mj
  if let some s := cfg.audit.bind (·.substrate) then
    IO.FS.writeFile (oraclePath cfg dir) (oracleSource cfg s)
  let how := if inside then "framework by relative path" else s!"framework from {url} at {rev.take 12}"
  IO.println s!"created {dir} (spec package; implementation in {dir}/impl; {how}). Next: write REQUIREMENTS.md (Stage 0)."
  if let some a := agent then
    if inside then IO.println "--agent: inside the checkout the repository's own AGENTS.md and .claude/ apply; nothing written"
    else agentSetup a root absDir

/-- `mil init [--pure|--lib] [--agent claude|codex] <AppName> <dir>`, flags in any order. -/
partial def initArgs (args : List String) (template : String := "app") (agent : Option String := none) : IO Unit :=
  match args with
  | "--pure" :: r => initArgs r "pure" agent
  | "--lib" :: r => initArgs r "lib" agent
  | "--agent" :: a :: r =>
    if a == "claude" || a == "codex" then initArgs r template (some a) else die s!"--agent: claude or codex, not {a}"
  | [n, d] => init n d template agent
  | _ => die "usage: mil init [--pure|--lib] [--agent claude|codex] <AppName> <dir>"

/-- Run the audit's checks (`lean/MakeItLean/AuditCore.lean`) on the compiled implementation in a
**clean process**: a Lean program that imports only Lean and loads the implementation's modules as
data. Nothing the implementation declares (an elaborator, a macro, an initializer) runs in it, so the
implementation cannot replace a check. The spec's search path comes from the spec package (locked),
the toolchain's own library is searched first and the implementation last.

Two steps around it: before, `RecProofs.lean` (untrusted, in its own sandbox) proves that recursive functions
equal their compiled code; after, the kernel replays every module of the implementation the check
loaded, and those proofs. -/
def cleanAudit (cfg : Config) (base : FilePath) (modules shell : List String)
    (checks : List (String × Json)) (extraPath : List String := []) (strict : Bool := false) : IO Unit := do
  let base ← IO.FS.realPath base
  let implLib := base / cfg.implDir / ".lake" / "build" / "lib" / "lean"
  -- wherever the implementation's lakefile keeps its sources, its compiled modules end up here
  for e in ← implLib.readDir do
    let stem := (e.fileName.takeWhile (· != '.')).toString
    if (reservedRoots cfg).contains stem then
      die s!"dependency check: {e.path} would define modules under `{stem}`, which belongs to the framework, the substrate, the spec or Lean"
  let core := (← capture "lean" #["--print-libdir"] base).trimAscii.toString
  let specPath := ((← capture "lake" #["env", "printenv", "LEAN_PATH"] base).trimAscii.toString.splitOn ":").filter (· != "")
  let src ← IO.FS.readFile ((← milHome) / "lean" / "MakeItLean" / "AuditCore.lean")
  let recSrc ← IO.FS.readFile ((← milHome) / "lean" / "MakeItLean" / "RecProofs.lean")
  IO.FS.withTempDir fun recDir => IO.FS.withTempDir fun tmp => do
    let recDir ← IO.FS.realPath recDir
    let prog := tmp / "CleanAudit.lean"
    let req := tmp / "request.json"
    IO.FS.writeFile prog (src ++ "\ndef main (args : List String) : IO UInt32 := MakeItLean.cleanMain args\n")
    IO.FS.writeFile req (Json.mkObj ([("core", toJson core), ("path", toJson (specPath ++ extraPath)),
      ("impl", toJson implLib.toString), ("rec", toJson recDir.toString), ("modules", toJson modules),
      ("shell", toJson shell), ("strict", toJson strict)] ++ checks)).pretty
    IO.FS.writeFile (tmp / "RecProofs.lean") recSrc
    -- read-only, in case a malformed compiled module does more than fail to load
    let tmp ← IO.FS.realPath tmp
    let tc ← toolchain base
    let ro := (← pathPackages base) ++ [base, tmp] ++ extraPath.map FilePath.mk
    -- untrusted: a failure here shows as a missing proof below
    let recs ← IO.Process.output { cmd := "bwrap", args := (← sandboxArgs tc ro [recDir] base) ++
      #["lean", "--run", (tmp / "RecProofs.lean").toString, (tmp / "request.json").toString, (recDir / "MilRec.olean").toString] }
    unless recs.stderr.trimAscii.isEmpty do IO.eprintln recs.stderr.trimAscii
    let out ← IO.Process.output { cmd := "bwrap", args := (← sandboxArgs tc (recDir :: ro) [] base) ++
      #["lean", "--run", (tmp / "CleanAudit.lean").toString, (tmp / "request.json").toString] }
    let (mods, lines) := (out.stdout.splitOn "\n").partition (·.startsWith "module: ")
    IO.print ("\n".intercalate lines); (← IO.getStdout).flush
    unless out.stderr.trimAscii.isEmpty do IO.eprintln out.stderr.trimAscii
    unless out.exitCode == 0 do die s!"the audit of {implLib} failed: see above"
    -- a declaration put into a compiled module without the kernel's check is rejected here
    let mods := mods.map fun l => (l.drop 8).toString
    let box ← sandboxArgs tc (recDir :: ro) [] base
      [("LEAN_PATH", ":".intercalate (core :: specPath ++ extraPath ++ [implLib.toString, recDir.toString]))]
    let out ← IO.Process.output { cmd := "bwrap", args := box ++ #["leanchecker"] ++ mods.toArray }
    unless out.exitCode == 0 do die s!"kernel replay of {mods} failed:\n{out.stdout}{out.stderr}"
    IO.println s!"Kernel replay: OK ({mods.length} modules)"

/-- Module name of a source path: `Ledger/Spec/Model.lean` ↦ `Ledger.Spec.Model`. -/
def moduleOfPath (p : String) : String := ((p.take (p.length - 5)).toString).replace "/" "."

/-- The frozen spec's modules without implementation holes (and without the aggregator). -/
def specModules (cfg : Config) : List String :=
  let specFile := (cfg.specModule.replace "." "/") ++ ".lean"
  (cfg.lockFiles.filter fun f => f.endsWith ".lean" && !cfg.holeFiles.contains f && f != specFile).map moduleOfPath

/-- A substrate app's end-to-end facts as statements, generated from `mil.json`'s locked `audit`
section: `refines` and `pickOk` (what LeanKV's `app_crash_consistent` needs) and the statement of the
`crash_consistent` theorem `TRUST.md` cites, about the frozen spec's `dec`, `cstep`, `pickRef` and
`toBytes`. It imports the spec (its hole-free modules: the solution redefines the holes) and the
substrate only, never the implementation; the clean process
then has the kernel check the implementation's theorems against it. -/
def pinsSource (cfg : Config) (s : SubstrateCfg) : String :=
  let step := s!"(fun (s : {s.state}) (c : {s.cmd} ByteArray) => (cstep s (c.map toBytes)).1)"
  let pr := s!"(fun st (c : {s.cmd} ByteArray) => pickRef st (c.map toBytes))"
  s!"-- GENERATED by `mil audit` from mil.json's `audit` section. Do not edit.
{String.join ((specModules cfg).map (s!"import {·}\n"))}import LeanKVImpl.Proofs

open LeanKV.Spec LeanKV.Proofs {cfg.specModule}

def MilPins.refines : Prop := Refines dec {step} {pr}

def MilPins.pickOk (pick : LeanKV.Spec.Tree → {s.cmd} ByteArray → LeanKV.Spec.Cmd ByteArray) : Prop := PickOk pick {pr}

def MilPins.crash_consistent (pick : LeanKV.Spec.Tree → {s.cmd} ByteArray → LeanKV.Spec.Cmd ByteArray) : Prop :=
  ∀ \{c0 : Bytes} \{s0 : Store} (_ : logState c0 = some s0)
    (cs : List ({s.cmd} ByteArray)) (φ : List Fault) (ch : CrashChoice),
    let out := (do
        match ← (LeanKV.Core.openStore : FsM _) with
        | .error r => pure (Except.error r)
        | .ok h => Except.ok <$> LeanKV.Core.execPick pick h cs : FsM _).run (startState c0 φ)
    AppOutcome dec {step} {pr} s0 cs out.1 (crashOutcome out.2.disk ch)
"

/-- The verified-code check of `mil.json`'s `audit` section, for the clean process. -/
def verifiedCheck (prefixes shell : List String) : String × Json :=
  ("verified", Json.mkObj [("prefixes", toJson prefixes), ("shell", toJson shell)])

/-- The module prefixes the audit covers: `mil.json`'s, plus the generated solution's root. -/
def auditPrefixes (cfg : Config) (a : AuditCfg) : List String :=
  a.verified ++ [(cfg.solutionModule.takeWhile (· != '.')).toString]

/-- The shell's prefixes, or a name nothing has (a pure app has no shell). -/
def auditShell (cfg : Config) (a : AuditCfg) : List String :=
  if a.shell.isEmpty then [s!"{(cfg.solutionModule.takeWhile (· != '.')).toString}.NoShell"] else a.shell

/-- A legacy app (no `audit` section, frozen before the audit was generated): its own
`impl/audit.lean` runs only if its sha256 is listed in the framework's `lean/legacy_audits.json`,
so the implementation cannot change it. -/
def legacyAudit (cfg : Config) (base : FilePath) : IO Unit := do
  let impl := base / cfg.implDir
  let f := impl / "audit.lean"
  unless ← f.pathExists do die s!"{f} is missing, and mil.json has no `audit` section to generate it from"
  let sha := ((← capture "sha256sum" #[f.toString]).takeWhile (· != ' ')).toString
  let listFile := (← milHome) / "lean" / "legacy_audits.json"
  let known ← match Json.parse (← IO.FS.readFile listFile) with
    | .ok j => match j.getObjValAs? (Array Json) "audits" with
      | .ok a => pure (a.toList.filterMap fun e => (e.getObjValAs? String "sha256").toOption)
      | .error e => die s!"{listFile}: audits: {e}"
    | .error e => die s!"{listFile}: {e}"
  unless known.contains sha do
    die s!"verified-code audit: {f} (sha256 {sha}) is not a known legacy audit, and mil.json has no `audit` section. Add the `audit` section (a spec change: new sign-off) so mil generates the audit."
  IO.println "WARNING: legacy audit (impl/audit.lean, pinned by hash in lean/legacy_audits.json); the spec's dependencies are not in the lock"
  implLake cfg base #["env", "lean", "audit.lean"]
  -- the file above is elaborated with the implementation imported, which could replace its
  -- commands: repeat its `#audit_verified` line in the clean process
  let words := ((← IO.FS.readFile f).splitOn "\n").findSome? fun l =>
    if l.startsWith "#audit_verified " then some ((l.splitOn " ").filter (· != "")) else none
  let some (_ :: ws) := words | die s!"{f}: no `#audit_verified` line"
  let prefixes := ws.takeWhile (· != "forbid_imports")
  let shell := (ws.drop prefixes.length).drop 1
  cleanAudit cfg base (cfg.solutionImports ++ [cfg.solutionModule]) shell
    [verifiedCheck prefixes shell, ("unproven", toJson true)]

/-- Stage 6's verified-code audit: generated from `mil.json` (or a hash-pinned legacy file). -/
def verifiedAudit (cfg : Config) (base : FilePath) : IO Unit := do
  match cfg.audit with
  | none => legacyAudit cfg base
  | some a =>
    if let some s := a.substrate then
      unless cfg.holes.any (·.2 == s.pick) do
        die s!"verified-code audit: audit.substrate.pick is {s.pick}, but no hole is filled with it (fill.json): the pinned facts would be about other code than the comparator checked"
    let mods := cfg.solutionImports ++ [cfg.solutionModule]
    let checks := [verifiedCheck (auditPrefixes cfg a) (auditShell cfg a), ("unproven", toJson true)]
    match a.substrate with
    | none => cleanAudit cfg base mods (auditShell cfg a) checks
    | some s => IO.FS.withTempDir fun tmp => do
      let src := tmp / "MilPins.lean"
      IO.FS.writeFile src (pinsSource cfg s)
      run "lake" #["env", "lean", "-R", tmp.toString, "-o", (tmp / "MilPins.olean").toString, src.toString] base
      let pin (st proof : String) (args : List String) := Json.mkObj
        [("statement", toJson s!"MilPins.{st}"), ("proof", toJson proof), ("args", toJson args)]
      cleanAudit cfg base (mods ++ ["MilPins"]) (auditShell cfg a) (checks ++ [("pins", Json.arr #[
        pin "refines" s.refines [], pin "pickOk" s.pickOk [s.pick],
        pin "crash_consistent" s.crashConsistent [s.pick]])]) [tmp.toString]

/-- The modules the self-test leaves alone because the audit proves things about them (a legacy app's by convention). -/
def provenPrefixes (cfg : Config) : List String :=
  match cfg.audit with
  | some a => auditPrefixes cfg a
  | none => cfg.solutionImports ++ [cfg.solutionModule, ((cfg.solutionImports.head?.getD "").takeWhile (· != '.')).toString ++ ".Core"]

/-- The trust and shell gates: `TRUST.md` exists and every Lean name it cites exists; the shell's
`main` reaches the verified `pick` and `execPick`. The names are looked up
in the implementation, its proofs, the shell, the solution and the spec's hole-free modules. -/
def trust (cfg : Config) (base : FilePath) : IO Unit := do
  let impl := base / cfg.implDir
  let root := (cfg.solutionImports.head?.getD "").takeWhile (· != '.') |>.toString
  let shell := root ++ ".Shell"
  let shellOk := !cfg.pure &&
    (← IO.Process.output { cmd := "bwrap", args := (← implSandbox cfg base) ++ #["lake", "build", shell] }).exitCode == 0
  unless cfg.pure || shellOk do die s!"cannot build the shell module {shell} (the CLI entry point the audit checks)"
  let mods := cfg.solutionImports ++ [cfg.solutionModule] ++ (if shellOk then [shell] else []) ++ specModules cfg
  let absBase ← IO.FS.realPath base
  let fills := (cfg.holes.map (·.2)).filter (fun t => !t.any (· == ' '))
  -- a legacy app's shell is named by convention
  let shells := match cfg.audit with
    | some a => auditShell cfg a
    | none => ["Shell", "Text", "Oracle"].map (s!"{root}.{·}")
  cleanAudit cfg base mods shells (
    [("trust", Json.mkObj [("path", toJson (absBase / "TRUST.md").toString), ("dir", toJson absBase.toString)]),
     -- an unproven theorem the shell is compiled with (say a `@[csimp]` lemma) could swap the
     -- compiled code of the verified functions it calls
     ("unproven", toJson true)] ++
    -- the shell must reach the filled holes (those filled by a plain name) and the substrate runner
    (if cfg.pure then [] else [("calls", Json.mkObj [("entry", toJson "main"), ("root", toJson root),
      ("want", toJson (fills ++ ["LeanKV.Core.execPick"])), ("holes", toJson (cfg.holes.map (·.1))),
      ("proven", toJson (provenPrefixes cfg))])]) ++
    -- again, now that the shell is loaded: a verified module only the shell imports counts too
    (match cfg.audit with
      | some a => [verifiedCheck (auditPrefixes cfg a) (auditShell cfg a)]
      | none => []))
  -- the same for the oracle, which is compiled with the shell's `Text.lean`
  let oracle := root ++ ".Oracle"
  if !cfg.pure && (← (impl / root / "Oracle.lean").pathExists) then
    implLake cfg base #["build", oracle]
    cleanAudit cfg base [oracle] shells [("unproven", toJson true)] (strict := true)

/-- The source files of the code the self-test must cover: `Text.lean`, `Shell.lean` and every other file of the
implementation the shell is built from, except the modules the audit proves things about. -/
partial def shellFiles (cfg : Config) (impl : FilePath) : IO (List String) := do
  let root := implRoot cfg
  let proven := provenPrefixes cfg
  let rec go (seen : List String) : List String → IO (List String)
    | [] => return seen
    | m :: todo => do
      if m.contains '«' then die s!"self-test: the shell imports {m}: name modules without «…», so that mil finds their files"
      let f := m.replace "." "/" ++ ".lean"
      if seen.contains f || proven.any (fun p => m == p || m.startsWith (p ++ ".")) || !(← (impl / f).pathExists) then go seen todo
      else go (seen ++ [f]) (importsOf (← IO.FS.readFile (impl / f)) ++ todo)
  let named := [root ++ ".Text", root ++ ".Shell"]
  go [] named

/-- `mil selftest`: Stage 5 as a gate (`tools/selftest.py`). The trusted shell (`Text.lean`,
`Shell.lean` and the files they are built from, `shellFiles`) is tested against the frozen model with the app's generator, plus its own shell tests
(`tests/*_test.sh`), and mutants `mil` chooses must be caught. A pure app has no shell and is skipped. -/
def selftestCmd (cfgPath : FilePath) : IO Unit := do
  let cfg ← loadConfig cfgPath
  if cfg.pure then IO.println "selftest: skipped (a pure app has no shell)"; return
  oracleCheck cfg (cfgPath.parent.getD ".")
  let impl := (cfgPath.parent.getD ".") / cfg.implDir
  let root := implRoot cfg
  let files ← shellFiles cfg impl
  if files.isEmpty then die s!"selftest: no shell sources ({root}/Text.lean, {root}/Shell.lean) in {impl}"
  -- the app's own shell tests (`tests/*_test.sh`): mutants they catch count as killed
  let tests ← if ← (impl / "tests").isDir then
      pure (((← (impl / "tests").readDir).map (·.fileName)).filter (·.endsWith "_test.sh") |>.qsort (· < ·))
    else pure #[]
  let tests := (tests.map fun t => #["--test", s!"tests/{t}"]).flatten
  let s := cfg.selftest
  let base := cfgPath.parent.getD "."
  buildDeps cfg base
  let build := (Json.arr ((#["bwrap"] ++ (← implSandbox cfg base) ++ #["lake", "build"]).map toJson)).compress
  run "python3" (#["-I", ((← milHome) / "tools" / "selftest.py").toString, "--impl", impl.toString, "--build", build,
    "--cli", ← executableOf impl (root ++ ".Shell"), "--oracle", ← executableOf impl (root ++ ".Oracle"), "--gen", "tests/gen_commands.py",
    "--runs", toString s.runs, "--length", toString s.length, "--max-mutants", toString s.maxMutants,
    "--min-score", toString s.minScore] ++
    (if (cfg.audit.bind (·.substrate)).isSome then #["--coverage"] else #[]) ++ (files.map (fun f => #["--file", f])).toArray.flatten ++ tests)

/-- Stage 2's spec critic, required: `<SpecRoot>/SpecCritic/` holds at least one `#guard`, and
every file in it elaborates (a planted bug the spec fails to reject fails its `#guard`). -/
def specCritic (cfg : Config) (base : FilePath) : IO Unit := do
  let rel := s!"{specRoot cfg}/SpecCritic"
  let dir := base / rel
  unless ← dir.isDir do
    die s!"spec critic: {dir} is missing. Stage 2 requires planted wrong implementations or models that the spec rejects (agents/AGENTS.md)"
  let files := ((← dir.readDir).filter (·.path.extension == some "lean")).map (·.fileName) |>.qsort (· < ·)
  let mut guards := 0
  for f in files do
    guards := guards + (((← IO.FS.readFile (dir / f)).splitOn "\n").filter (·.startsWith "#guard")).length
  if guards == 0 then die s!"spec critic: no `#guard` in {dir}: nothing shows the spec rejects a wrong implementation"
  for f in files do run "lake" #["env", "lean", s!"{rel}/{f}"] base
  IO.println s!"spec critic: OK ({files.size} files, {guards} #guard checks)"

/-- The names a Lean source declares, as written after the keyword (`maxOf_precond`, `CState.empty`). -/
def declaredNames (src : String) : List String :=
  (src.splitOn "\n").filterMap fun l =>
    let ws := (l.trimAscii.toString.splitOn " ").filter (· != "")
    let ws := ws.dropWhile fun w => w.startsWith "@[" || w.endsWith "]" ||
      ["private", "protected", "noncomputable", "partial", "nonrec"].contains w
    match ws with
    | kw :: n :: _ =>
      if ["def", "theorem", "abbrev", "structure", "inductive", "instance", "class", "lemma", "opaque"].contains kw
      then some (n.takeWhile (fun c => c != '(' && c != ':' && c != '{' && c != '[')).toString else none
    | _ => none

/-- The rows of every Markdown table in `text` whose header has a `Status` and an `Evidence`
column: (first cell, status, evidence). -/
def trustRows (text : String) : List (String × String × String) := Id.run do
  let cells (l : String) : List String :=
    ((l.splitOn "|").drop 1).dropLast.map (·.trimAscii.toString)
  let mut out := []
  let mut cols : Option (Nat × Nat) := none
  for l in text.splitOn "\n" do
    let t := l.trimAscii.toString
    unless t.startsWith "|" do cols := none; continue
    let cs := cells t
    match cols with
    | none =>
      match cs.idxOf? "Status", cs.idxOf? "Evidence" with
      | some s, some e => cols := some (s, e)
      | _, _ => pure ()
    | some (s, e) =>
      if cs.all (fun c => c.all (fun ch => ch == '-' || ch == ':')) then continue
      out := out ++ [(cs.headD "", cs.getD s "", " | ".intercalate (cs.drop e))]
  return out

/-- Stage 6 rules on `TRUST.md` (apps with an `audit` section):
- a **Proven** row cites at least one name anchored in what the audit checks: a declaration of
  the frozen spec (other than a hole), an obligation or the proof filling it, a pinned end-to-end
  theorem, or a framework (`LeanKV.`, `MakeItLean.`) name. A hole and the definition filling it
  are not evidence. Supporting lemmas may be cited alongside;
- a **Tested against the model** row cites `selftest`, and a pure app (no shell) has none;
The surviving-mutant rule is `survivorsExplained`, run after the self-test. -/
def trustRules (cfg : Config) (base : FilePath) : IO Unit := do
  let text ← IO.FS.readFile (base / "TRUST.md")
  let mut declared : List String := []
  for f in cfg.lockFiles.filter (·.endsWith ".lean") do
    declared := declared ++ declaredNames (← IO.FS.readFile (base / f))
  let last (s : String) : String := (s.splitOn ".").getLastD s
  -- a hole is a definition the implementation supplies, not evidence: neither the hole nor the
  -- definition filling it anchors a Proven claim; its obligation and the proof filling it do
  let holeShort := cfg.holes.map fun (h, _) => shortName h cfg.specModule
  let decls := declared.filter (!holeShort.contains ·)
  let declaredLast := decls.map last
  let pinned := match cfg.audit.bind (·.substrate) with
    | some s => [s.pickOk, s.refines, s.crashConsistent]
    | none => []
  let proofs := cfg.obligations.map fun (_, t) => ((t.splitOn " ").headD "")
  let named := cfg.obligations.map (·.1)
  let exact := pinned ++ proofs ++ named ++ named.map (shortName · cfg.specModule)
  let anchored (tok : String) : Bool :=
    exact.contains tok || decls.contains tok || tok.startsWith "LeanKV." || tok.startsWith "MakeItLean." ||
    ((!tok.contains '.' || tok.startsWith (specRoot cfg ++ ".")) && declaredLast.contains (last tok))
  let spans (s : String) : List String :=
    ((s.splitOn "`").zipIdx.filterMap fun (t, i) => if i % 2 == 1 then some t else none)
  let mut bad := #[]
  let rows := trustRows text
  if rows.isEmpty then bad := bad.push "no requirement table (a header with `Status` and `Evidence` columns)"
  for (req, status, ev) in rows do
    let st := (status.replace "*" "").trimAscii.toString.toLower
    if st.startsWith "proven" && !(spans ev).any anchored then
      bad := bad.push s!"row {req}: Proven, but cites no name anchored in the frozen spec, the obligations, the pinned facts or the framework"
    if (st.splitOn "tested against the model").length > 1 then
      if cfg.pure then bad := bad.push s!"row {req}: Tested against the model, but a pure app has no self-test"
      else if (ev.splitOn "selftest").length == 1 then
        bad := bad.push s!"row {req}: Tested against the model, but the evidence does not cite `selftest`"
  if bad.isEmpty then IO.println s!"Trust rules: OK ({rows.length} rows)"
  else die s!"Trust rules FAILED:\n{"\n".intercalate bad.toList}"

/-- Every mutant that survived the self-test is named in `TRUST.md` (`Shell.lean:21`), so the
auditor has explained it (apps with an `audit` section). -/
def survivorsExplained (cfg : Config) (base : FilePath) : IO Unit := do
  let text ← IO.FS.readFile (base / "TRUST.md")
  let mut bad := #[]
  unless cfg.pure do
    let f := base / cfg.implDir / ".mil" / "selftest.json"
    match Json.parse (← IO.FS.readFile f) with
    | .error e => bad := bad.push s!"{f}: {e}"
    | .ok j =>
      let surv := ((j.getObjVal? "mutants").toOption.bind (·.getObjValAs? (Array Json) "survived" |>.toOption)).getD #[]
      for m in surv do
        let file := (m.getObjValAs? String "file").toOption.getD "?"
        let line := (m.getObjValAs? Nat "line").toOption.getD 0
        let key := s!"{(FilePath.mk file).fileName.getD file}:{line}"
        -- `Shell.lean:58` is not explained by a note on `Shell.lean:580` or on `MyShell.lean:58`
        let before := text.splitOn key
        let named := (before.zip (before.drop 1)).any fun (a, b) =>
          !(a.toList.getLast?.any fun c => c.isAlphanum || c == '_') && !(b.toList.head?.any Char.isDigit)
        unless named do
          bad := bad.push s!"surviving mutant {key} ({(m.getObjValAs? String "from").toOption.getD ""} → {(m.getObjValAs? String "to").toOption.getD ""}) is not explained in TRUST.md"
  if bad.isEmpty then IO.println "Surviving mutants: all explained in TRUST.md"
  else die s!"Surviving mutants not explained in TRUST.md:\n{"\n".intercalate bad.toList}"

/-- Is the app for framework `v` or later? (Rules on an app's content apply from the version
that introduced them: docs/COMPATIBILITY.md.) -/
def atLeast (cfg : Config) (v : String) : Bool :=
  match cfg.frameworkVersion with
  | some w => !versionLt w v
  | none => false

/-- Every command and answer constructor of the model that the generator never reached in the
self-test is named in `TRUST.md` with a reason (substrate apps at 0.7.0 or later). The counts
come from the generated oracle (`.mil/selftest.json`); the constructor names from the frozen
spec's `cstep`. -/
def coverageExplained (cfg : Config) (base : FilePath) : IO Unit := do
  let some _ := cfg.audit.bind (·.substrate) | return
  unless atLeast cfg "0.7.0" do return
  let absBase ← IO.FS.realPath base
  let file := base / ".mil_coverage.lean"  -- in the spec package: nothing of the implementation is imported
  IO.FS.writeFile file (s!"import {cfg.specModule}\nimport MakeItLean.Gates\n" ++
    s!"#assert_coverage {cfg.specModule}.cstep \"{absBase / cfg.implDir / ".mil" / "selftest.json"}\" \"{absBase / "TRUST.md"}\"\n")
  try run "lake" #["env", "lean", ".mil_coverage.lean"] base
  finally IO.FS.removeFile file

/-- The steps `mil check` and `mil audit` share, in order, so the two cannot drift apart: spec
gates, spec critic, the TRUST.md table rules, contract and comparator, the verified-code audit, the
trust-name and shell-wiring gates. -/
def sharedSteps (cfg : Config) (cfgPath base : FilePath) (paranoid : Bool) : IO Unit := do
  IO.println "== spec gates"; run "lake" #["build"] base
  lockCovers cfg base
  IO.println "== spec critic"; specCritic cfg base
  unless cfg.pure do IO.println "== oracle"; oracleCheck cfg base
  if cfg.audit.isSome then IO.println "== trust manifest rules"; trustRules cfg base
  IO.println (if paranoid then "== comparator (--paranoid)" else "== comparator")
  judge cfgPath paranoid (checkVersion := false)
  IO.println "== verified-code audit"; verifiedAudit cfg base
  IO.println "== trust manifest and shell wiring"; trust cfg base

/-- What the verdict must add: the programs the implementation's lakefile declares that no step looked at
(any program of a pure app; in an app with a shell, all but the shell and the oracle). -/
def uncheckedPrograms (cfg : Config) (base : FilePath) : IO String := do
  let exes := executables (← IO.FS.readFile (base / cfg.implDir / "lakefile.lean"))
  let own := if cfg.pure then [] else [implRoot cfg ++ ".Shell", implRoot cfg ++ ".Oracle"]
  match exes.filter (!own.contains ·.2.1) with
  | [] => return ""
  | l => return s!" -- PROGRAM NOT CHECKED: {", ".intercalate (l.map (·.2.2))}. Nothing above shows that it calls the verified code or prints what that returns; test the program itself"

/-- Which code was proven to be which function of the spec: `fill.json` chooses, and it is not locked. -/
def printFills (cfg : Config) : IO Unit := do
  for (hole, code) in cfg.holes do IO.println s!"proven: {hole} is {code}"

/-- `mil check`: the development loop. Everything `mil audit` checks except the lock, the
comparator's `--paranoid` mode and the self-test (the slow part), so it is never a release check. -/
def check (cfgPath : FilePath) : IO Unit := do
  let cfg ← loadConfig cfgPath
  let base := cfgPath.parent.getD "."
  frameworkCheck cfg base
  sharedSteps cfg cfgPath base (paranoid := false)
  printFills cfg
  IO.println ("CHECK PASSED (a development check, not a release audit: no lock, no --paranoid comparator, no self-test; run `mil audit`)" ++ (← uncheckedPrograms cfg base))

/-- Git settings under which this framework's commits come from its own checkout (`mil`'s) instead of the
network: the same commits, whatever their address, because a commit's name is the hash of its content. -/
def frameworkFromHere (base : FilePath) : IO (Array (String × Option String)) := do
  let home := (← IO.FS.realPath (← milHome)).toString
  let git (args : Array String) : IO (Option String) := do
    let o ← IO.Process.output { cmd := "git", args := #["-C", home] ++ args }
    return if o.exitCode == 0 then some o.stdout.trimAscii.toString else none
  -- (Lake cannot fetch from a shallow clone)
  unless (← git #["rev-parse", "--is-shallow-repository"]) == some "false" do return #[]
  let j ← IO.ofExcept (Json.parse (← IO.FS.readFile (base / "lake-manifest.json")))
  let mut urls : List String := []
  for p in (j.getObjValAs? (Array Json) "packages").toOption.getD #[] do
    let s (k : String) := (p.getObjValAs? String k).toOption.getD ""
    if s "type" == "git" && s "url" != home && !urls.contains (s "url") then
      if (← git #["cat-file", "-e", s "rev" ++ "^{commit}"]).isSome then urls := urls ++ [s "url"]
  let old := ((← IO.getEnv "GIT_CONFIG_COUNT").bind (·.toNat?)).getD 0
  let mut env := #[("GIT_CONFIG_COUNT", some (toString (old + urls.length)))]
  for (u, i) in urls.zip (List.range urls.length) do
    env := env ++ #[(s!"GIT_CONFIG_KEY_{old + i}", some s!"url.{home}.insteadOf"), (s!"GIT_CONFIG_VALUE_{old + i}", some u)]
  return env

/-- Build from the sources the lock covers and nothing else. Lake reuses compiled files and clones it finds in
`.lake`, edited or not, so whoever can write the app's folder could put another spec, or other gates, there.
Everything in the two `.lake` folders is made again: the dependencies at the commits in the (locked) manifest. -/
def freshBuild (cfg : Config) (base : FilePath) : IO Unit := do
  checkLakefile (base / cfg.implDir)
  let outs := [base / cfg.implDir / ".lake", base / ".lake"]
  for out in outs do  -- itself, not what a link points to: a planted link must not have another folder emptied
    if let some m ← (try some <$> out.symlinkMetadata catch _ => Pure.pure none) then
      unless m.type == .dir do die s!"{out} is not a directory"
  IO.println "clean build: removing .lake and impl/.lake"
  for out in outs do if ← out.pathExists then IO.FS.removeDirAll out
  run "lake" #["build"] base (← frameworkFromHere base)

/-- `mil audit`: lock (required unless --allow-unfrozen), spec gates, spec critic, contract,
comparator (--paranoid), verified-code audit, self-test, trust manifest. -/
def audit (cfgPath : FilePath) (allowUnfrozen : Bool) (expected : Option String := none) :
    IO Unit := do
  let cfg ← loadConfig cfgPath
  let base := cfgPath.parent.getD "."
  if let some e := expected then
    unless isLockId e do die s!"--lock wants the 64-hex-digit lock id `mil freeze` printed, not `{e}`"
  frameworkCheck cfg base
  if ← (base / "spec.lock").pathExists then checkLock cfgPath expected
  else if expected.isSome then die "no spec.lock, but --lock names a signed-off lock id: the lock was removed"
  else if allowUnfrozen then IO.println "WARNING: spec not frozen (no spec.lock); this audit is not a release check"
  else die "no spec.lock: the spec was never frozen. Freeze it after sign-off (`mil freeze`), or pass --allow-unfrozen for a development run"
  freshBuild cfg base
  frameworkCheck cfg base  -- again: the framework the app pins is a fresh copy now
  sharedSteps cfg cfgPath base (paranoid := true)
  unless cfg.pure do IO.println "== self-test (Stage 5)"; selftestCmd cfgPath
  if cfg.audit.isSome then survivorsExplained cfg base; coverageExplained cfg base
  else IO.println "WARNING: legacy app (no `audit` section): the TRUST.md rules are not applied"
  let rest ← uncheckedPrograms cfg base
  printFills cfg
  if ← (base / "spec.lock").pathExists then
    let id ← lockId base
    IO.println ((if expected.isSome then s!"AUDIT PASSED (spec lock {id}, the signed-off id)"
      else s!"AUDIT PASSED (spec lock {id}; not checked against a signed-off id: \
        compare it with the id `mil freeze` printed, or pass --lock <id>)") ++ rest)
  else IO.println ("AUDIT PASSED (UNFROZEN SPEC)" ++ rest)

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
    -- the comparator's sandbox also mounts the user's runtime directory, which must exist
    match ← probe "bwrap" #["--ro-bind", "/", "/", "--unshare-user", "--dev", "/dev", "--proc", "/proc", "--dir", s!"/run/user/{uid}", "true"] with
    | some (0, _) => report "PASS" "bubblewrap sandbox" s!"can create a user namespace; /run/user/{uid} available"
    | some (_, out) =>
      report "FAIL" "bubblewrap sandbox" s!"cannot start ({out}). If /run/user/<uid> is missing (a bare container), create it for your user; on Ubuntu 24.04: sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0; in Docker: run with --security-opt seccomp=unconfined --security-opt apparmor=unconfined; inside another agent's sandbox (Codex), run mil outside it"
      failed := true
    | none => report "FAIL" "bubblewrap sandbox" "bwrap could not be run"; failed := true
  | _ => report "FAIL" "bubblewrap" "not installed (the comparator's sandbox): sudo apt-get install -y bubblewrap (Linux only; on macOS or Windows use the container, docs/GUIDE.md)"; failed := true
  -- tools the tests use
  match ← probe "python3" #["-c", "import sys; print('%d.%d' % sys.version_info[:2]); sys.exit(0 if sys.version_info >= (3, 8) else 1)"] with
  | some (0, out) => report "PASS" "python3" out
  | some (_, out) => report "FAIL" "python3" s!"{out} is too old (3.8 or later)"; failed := true
  | none => report "FAIL" "python3" "not installed (difftest, selftest, guard hooks)"; failed := true
  match ← probe "git" #["--version"] with
  | some (0, out) => report "PASS" "git" out
  | _ => report "FAIL" "git" "not installed (apps pin the framework by git commit)"; failed := true
  match ← probe "node" #["-e", "process.stdout.write(process.versions.node); process.exit(+process.versions.node.split('.')[0] >= 24 ? 0 : 1)"] with
  | some (0, out) => report "PASS" "node" s!"{out} (only for TypeScript shells)"
  | some (_, out) => report "WARN" "node" s!"{out}: TypeScript shells need Node 24 or later; nothing else does"
  | none => report "WARN" "node" "not installed: only TypeScript shells need it"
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

/-- `mil build <app>/mil.json [target…]`: build the implementation the way the audit does, in the
sandbox. For code you have not read, use this instead of `lake build` in `impl/`, which runs whatever
the code does at compile time with your permissions. -/
def buildCmd (cfgPath : FilePath) (targets : List String) : IO Unit := do
  let cfg ← loadConfig cfgPath
  let base := cfgPath.parent.getD "."
  checkLakefile (base / cfg.implDir)
  buildDeps cfg base
  -- an app from before 0.8 builds the generated solution by default: make sure there is one
  let sol := base / cfg.implDir / ((cfg.solutionModule.replace "." "/") ++ ".lean")
  unless ← sol.pathExists do solution cfgPath
  implLake cfg base (#["build"] ++ targets.toArray)

def usage : String := "usage: mil init [--pure|--lib] [--agent claude|codex] <AppName> <dir> | solution|judge|contract|check|check-lock|review|selftest|oracle|audit <mil.json> | build <mil.json> [target…] | upgrade [--apply] <mil.json> | doctor | --version | freeze <mil.json> <who> | judge --paranoid <mil.json> | audit --allow-unfrozen <mil.json> | audit|check-lock --lock <id> <mil.json> | comparator [--paranoid] <impl_dir> <config.json>"

def main (args : List String) : IO UInt32 := do
  try
    match args with
    | "init" :: r => initArgs r
    | ["solution", c] => solution c
    | ["judge", c] => judge c false
    | ["judge", "--paranoid", c] => judge c true
    | ["freeze", c, who] => freeze c who
    | ["check-lock", c] => checkLock c
    | ["check-lock", "--lock", id, c] =>
      unless isLockId id do die s!"--lock wants the 64-hex-digit lock id `mil freeze` printed, not `{id}`"
      checkLock c (some id)
    | ["review", c] => review c
    | ["audit", c] => audit c false
    | ["audit", "--lock", id, c] => audit c false (some id)
    | ["audit", "--allow-unfrozen", c] => audit c true
    | ["contract", c] => contract c
    | ["selftest", c] => selftestCmd c
    | "build" :: c :: targets => buildCmd c targets
    | ["oracle", c] => oracleCmd c
    | ["check", c] => check c
    | ["doctor"] => return (if ← doctor then 0 else 1)
    | ["upgrade", c] => upgrade c false
    | ["upgrade", "--apply", c] => upgrade c true
    | ["--version"] =>
      let home ← milHome
      let rev ← try Pure.pure (← capture "git" #["-C", home.toString, "rev-parse", "--short", "HEAD"]).trimAscii.toString
        catch _ => Pure.pure "?"
      IO.println s!"mil {← milVersion} (framework at {home}, commit {rev})"
    | ["comparator", i, c] => comparatorCmd i c false
    | ["comparator", "--paranoid", i, c] => comparatorCmd i c true
    | _ => IO.eprintln usage; return 2
    return 0
  catch e => IO.eprintln s!"mil: {e}"; return 1

end Mil

def main (args : List String) : IO UInt32 := Mil.main args
