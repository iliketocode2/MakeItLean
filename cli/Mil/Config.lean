import Lean.Data.Json

/-! `mil`: the app's configuration (`mil.json`), running programs, and the framework's own location. -/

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
      | .error _ =>
        let has := match m with | .obj o => ", ".intercalate (o.foldl (fun (l : List String) (n : String) (_ : Json) => l ++ [n]) []) | _ => "nothing"
        die s!"mil.json lists {n} in `{k}`, but {fillPath} has no term for it (it has: {has}). Is it the old name in one of the two?"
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

end Mil
