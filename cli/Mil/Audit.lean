import Mil.Init

/-! `mil`: `mil check`, `mil selftest` and `mil audit`. -/

open Lean System

namespace Mil

/-- Run the audit's checks (`lean/MakeItLean/AuditCore.lean`) on the compiled implementation in a
**clean process**: a Lean program that imports only Lean and loads the implementation's modules as
data. Nothing the implementation declares (an elaborator, a macro, an initializer) runs in it, so the
implementation cannot replace a check. The spec's search path comes from the spec package (locked),
the toolchain's own library is searched first and the implementation last.

Two steps around it: before, `RecProofs.lean` (untrusted, in its own sandbox) proves that recursive functions
equal their compiled code; after, the kernel replays every module of the implementation the check
loaded, and those proofs. -/
def cleanAudit (cfg : Config) (base : FilePath) (modules shell : List String)
    (checks : List (String × Json)) (extraPath : List String := []) (strict : Bool := false) : IO (List String) := do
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
    return lines.filter (·.startsWith "proven: ")

/-- Module name of a source path: `Ledger/Spec/Model.lean` ↦ `Ledger.Spec.Model`. -/
def moduleOfPath (p : String) : String := ((p.take (p.length - 5)).toString).replace "/" "."

/-- The frozen spec's modules without implementation holes (and without the aggregator). -/
def specModules (cfg : Config) : List String :=
  let specFile := (cfg.specModule.replace "." "/") ++ ".lean"
  ((specFiles cfg).filter fun f => !cfg.holeFiles.contains f && f != specFile).map moduleOfPath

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
def legacyAudit (cfg : Config) (base : FilePath) : IO (List String) := do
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
    [verifiedCheck prefixes shell, ("unproven", toJson true), ("fills", toJson (cfg.holes.map (·.1)))]

/-- Stage 6's verified-code audit: generated from `mil.json` (or a hash-pinned legacy file). Returns which code
was proven to be which function of the spec: `fill.json` chooses, and it is not locked. -/
def verifiedAudit (cfg : Config) (base : FilePath) : IO (List String) := do
  match cfg.audit with
  | none => legacyAudit cfg base
  | some a =>
    if let some s := a.substrate then
      unless cfg.holes.any (·.2 == s.pick) do
        die s!"verified-code audit: audit.substrate.pick is {s.pick}, but no hole is filled with it (fill.json): the pinned facts would be about other code than the comparator checked"
    let mods := cfg.solutionImports ++ [cfg.solutionModule]
    let checks := [verifiedCheck (auditPrefixes cfg a) (auditShell cfg a), ("unproven", toJson true),
      ("fills", toJson (cfg.holes.map (·.1)))]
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

/-- The names of the parts in other languages, which `TRUST.md` may cite: `mil native` tests each. -/
def nativeNames (base : FilePath) : IO (List String) := do
  let f := base / "native" / "native.json"
  unless ← f.pathExists do return []
  let j ← IO.ofExcept (Json.parse (← IO.FS.readFile f))
  return ((j.getObjVal? "parts").toOption.bind (·.getArr?.toOption)).getD #[] |>.toList.filterMap fun p =>
    (p.getObjValAs? String "name").toOption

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
  discard <| cleanAudit cfg base mods shells (
    [("trust", Json.mkObj [("path", toJson (absBase / "TRUST.md").toString), ("dir", toJson absBase.toString), ("native", toJson (← nativeNames base))]),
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
    discard <| cleanAudit cfg base [oracle] shells [("unproven", toJson true)] (strict := true)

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
every file in it elaborates (a planted bug the spec fails to reject fails its `#guard`). The critic is not
locked, and elaborating a file runs its code: in the sandbox, where nothing is writable. -/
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
  let path := (← capture "lake" #["env", "printenv", "LEAN_PATH"] base).trimAscii.toString
  let base ← IO.FS.realPath base
  let box ← sandboxArgs (← toolchain base) ((← pathPackages base) ++ [base]) [] base [("LEAN_PATH", path)]
  for f in files do run "bwrap" (box ++ #["lean", s!"{rel}/{f}"])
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

/-- The numbers of the requirements (`R7`) named in a text. In a range (`R1 to R4`, `R1–R4`), also those between. -/
def requirementIds (text : String) (ranges : Bool) : List Nat := Id.run do
  let mut out := []
  let mut before := ' '  -- the character before the `R`
  let mut last : Option Nat := none
  let mut gap := ""  -- what stands between the last number and here
  let mut cs := text.toList
  while !cs.isEmpty do
    let c := cs.head!
    let digits := cs.tail!.takeWhile Char.isDigit
    let rest := cs.tail!.drop digits.length
    if c == 'R' && !before.isAlphanum && !digits.isEmpty && !(rest.head?.any Char.isAlphanum) then
      let n := (String.ofList digits).toNat!
      if let some l := last then
        if ranges && ["to", "-", "–"].contains gap.trimAscii.toString then out := out ++ (List.range n).filter (· > l)
      out := out ++ [n]; last := some n; gap := ""; before := '0'; cs := rest
    else gap := gap.push c; before := c; cs := cs.tail!
  return out.eraseDups

/-- The requirements that `REQUIREMENTS.md` states: a bold number at its start (`**R7. …**`), or the first cell of a
table row (`| R7 | …`). A number anywhere else only refers to one. -/
def statedRequirements (text : String) : List Nat :=
  ((text.splitOn "\n").flatMap fun l =>
    let bold := ((l.splitOn "**").drop 1).filter fun p => p.startsWith "R"
    let cell := if l.trimAscii.startsWith "| R" then [((l.trimAscii.toString.drop 2).takeWhile (· != '|')).toString] else []
    (bold ++ cell).flatMap fun p => (requirementIds ((p.takeWhile fun c => c == 'R' || c.isDigit).toString) false).take 1).eraseDups

/-- Stage 6 rules on `TRUST.md` (apps with an `audit` section):
- a status starts with one of the words that GUARANTEES.md defines, so that "Formally proven" is no way round the next rule;
- every requirement that `REQUIREMENTS.md` states has a row;
- a **Proven** row cites at least one name anchored in what the audit checks: a declaration of
  the frozen spec (other than a hole), an obligation or the proof filling it, a pinned end-to-end
  theorem, or a framework (`LeanKV.`, `MakeItLean.`) name. A hole and the definition filling it
  are not evidence. Supporting lemmas may be cited alongside;
- a **Tested against the model** row cites `selftest`, and a pure app (no shell) has none;
The surviving-mutant rule is `survivorsExplained`, run after the self-test. -/
def trustRules (cfg : Config) (base : FilePath) : IO Unit := do
  let statuses := ["proven", "tested", "measured", "checked at build time", "trusted"]
  let text ← IO.FS.readFile (base / "TRUST.md")
  let mut declared : List String := []
  for f in specFiles cfg do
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
    unless statuses.any (st.startsWith ·) do
      bad := bad.push s!"row {req}: status \"{status}\": it must start with one of {statuses} (docs/GUARANTEES.md)"
    if st.startsWith "proven" && !(spans ev).any anchored then
      bad := bad.push s!"row {req}: Proven, but cites no name anchored in the frozen spec, the obligations, the pinned facts or the framework"
    if (st.splitOn "tested against the model").length > 1 then
      if cfg.pure then bad := bad.push s!"row {req}: Tested against the model, but a pure app has no self-test"
      else if (ev.splitOn "selftest").length == 1 then
        bad := bad.push s!"row {req}: Tested against the model, but the evidence does not cite `selftest`"
  if ← (base / "REQUIREMENTS.md").pathExists then
    let covered := rows.flatMap fun (req, _, _) => requirementIds req true
    let missing := (statedRequirements (← IO.FS.readFile (base / "REQUIREMENTS.md"))).filter (!covered.contains ·)
    unless missing.isEmpty do
      bad := bad.push s!"REQUIREMENTS.md states {", ".intercalate (missing.map (s!"R{·}"))}, but no row says what {if missing.length == 1 then "it rests" else "they rest"} on"
  if bad.isEmpty then IO.println s!"Trust rules: OK ({rows.length} rows)"
  else die s!"Trust rules FAILED (TRUST.md):\n{"\n".intercalate bad.toList}"

/-- Every mutant that survived the self-test is named in `TRUST.md` (`Shell.lean:21`), so the
auditor has explained it (apps with an `audit` section). -/
def survivorsExplained (cfg : Config) (base : FilePath) : IO Unit := do
  if cfg.pure then return  -- (no shell, so no self-test: `mil native` lists the bugs it did not notice in C and C++)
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
def sharedSteps (cfg : Config) (cfgPath base : FilePath) (paranoid inCopy : Bool) : IO (List String) := do
  IO.println "== spec gates"; buildSpec base
  lockCovers cfg base inCopy
  IO.println "== spec critic"; specCritic cfg base
  unless cfg.pure do IO.println "== oracle"; oracleCheck cfg base
  if cfg.audit.isSome then IO.println "== trust manifest rules"; trustRules cfg base
  IO.println (if paranoid then "== comparator (--paranoid)" else "== comparator")
  judge cfgPath paranoid (checkVersion := false)
  IO.println "== verified-code audit"; let proven ← verifiedAudit cfg base
  IO.println "== trust manifest and shell wiring"; trust cfg base
  return proven

/-- What the verdict must add: the programs the implementation's lakefile declares that no step looked at
(any program of a pure app; in an app with a shell, all but the shell and the oracle). -/
def uncheckedPrograms (cfg : Config) (base : FilePath) : IO String := do
  let exes := executables (← IO.FS.readFile (base / cfg.implDir / "lakefile.lean"))
  let own := if cfg.pure then [] else [implRoot cfg ++ ".Shell", implRoot cfg ++ ".Oracle"]
  match exes.filter (!own.contains ·.2.1) with
  | [] => return ""
  | l => return s!" -- PROGRAM NOT CHECKED: {", ".intercalate (l.map (·.2.2))}. Nothing above shows that it calls the verified code or prints what that returns; test the program itself"

/-- What `tools/native.py` needs for a part with a `design`: the solution, built, and a sandbox in which the implementation
can be read and nothing written, as an environment variable (`mil improve` hands it on through `tools/bench.py`). -/
def designBox (cfgPath : FilePath) (build : Bool) : IO (Array (String × Option String)) := do
  let base ← IO.FS.realPath (cfgPath.parent.getD ".")
  let parts := base / "native" / "native.json"
  unless (← cfgPath.pathExists) && (← parts.pathExists) && ((← IO.FS.readFile parts).splitOn "\"design\"").length > 1 do
    return #[("MIL_DESIGN_BOX", none)]
  let cfg ← loadConfig cfgPath
  if build then
    buildDeps cfg base
    solution cfgPath
    implLake cfg base #["build", cfg.solutionModule]
  let specPath := (← capture "lake" #["env", "printenv", "LEAN_PATH"] base).trimAscii.toString
  let implLib := base / cfg.implDir / ".lake" / "build" / "lib" / "lean"
  let box ← sandboxArgs (← toolchain base) ((← pathPackages base) ++ [base]) [] base [("LEAN_PATH", s!"{specPath}:{implLib}")]
  return #[("MIL_DESIGN_BOX", some (toJson box).compress)]

/-- `mil native`: test the parts of an app in C or C++ (`native/native.json`) against the definitions of the
frozen spec they must match (`tools/native.py`). Tested on random inputs and planted bugs, never proven.
Returns the lines for the verdict. -/
def nativeParts (parts app : FilePath) (inAudit : Bool) (build : Bool := false) : IO (List String) := do
  let env ← designBox (app / "mil.json") build
  let out ← IO.Process.spawn { cmd := "python3", stdout := .piped, env := env, args :=
    #["-I", ((← milHome) / "tools" / "native.py").toString, "--app", app.toString] ++
    (if inAudit then #["--audit"] else #[]) ++ #[parts.toString] }
  let mut lines := []
  repeat
    let l ← out.stdout.getLine
    if l.isEmpty then break
    if l.startsWith "tested, not proven: " then lines := lines ++ [l.trimAscii.toString]
    else IO.print l
  unless (← out.wait) == 0 do die "native: a part does not match its definition, or could not be tested (see above)"
  return lines

/-- `mil native <app>/mil.json`, or the `native.json` of a package without a `mil.json`. -/
def nativeCmd (path : FilePath) : IO Unit := do
  let dir := path.parent.getD "."
  let (parts, app) := if path.fileName == some "native.json" then (path, dir / "..") else (dir / "native" / "native.json", dir)
  unless ← parts.pathExists do die s!"{parts} does not exist: this app has no parts in another language (docs/OPTIMIZE.md)"
  run "lake" #["build"] app
  for l in ← nativeParts parts app false (build := true) do IO.println l

/-- The same as a step of `mil check` and `mil audit`, for an app that has such parts. -/
def nativeStep (base : FilePath) (inAudit : Bool) : IO (List String) := do
  unless ← (base / "native").pathExists do return []
  IO.println "== native parts (tested against the spec, not proven)"
  nativeParts (base / "native" / "native.json") base inAudit

/-- `tools/bench.py`: the program in `native/program.json`, measured by the goal the user signed. -/
def benchTool (mode : String) (app : FilePath) (args : Array String := #[]) : IO Unit := do
  let env ← designBox (app / "mil.json") false
  let child ← IO.Process.spawn { cmd := "python3", env := env, args := #["-I", ((← milHome) / "tools" / "bench.py").toString, mode, app.toString] ++ args }
  let rc ← child.wait
  unless rc == 0 do IO.Process.exit rc.toUInt8  -- (it has said why: an idea that did not help is no failure of `mil`)

/-- `mil bench` and `mil improve`: is the changed program better? The lock is checked first, because it holds
the goal; `improve` also runs what `mil check` runs, so that a change is kept only if everything still holds. -/
def benchCmd (cfgPath : FilePath) (idea : Option String) (against : Option String) (correct : Bool := false) : IO Unit := do
  let cfg ← loadConfig cfgPath
  let base := cfgPath.parent.getD "."
  if ← (base / "spec.lock").pathExists then checkLock cfgPath
  lockCovers cfg base
  match idea with
  | some i =>
    frameworkCheck cfg base
    discard <| sharedSteps cfg cfgPath base (paranoid := false) (inCopy := false)
    benchTool "improve" base (#["--idea", i] ++ (if correct then #["--correct"] else #[]))
  | none =>
    buildSpec base
    benchTool "bench" base (match against with | some d => #["--against", d] | none => #[])

/-- In the audit's copy: the program is built from the audited files, gives the right answers and stays within
the limits. It goes to `out`, for `keepPrograms`. -/
def benchStep (base out : FilePath) : IO (List String) := do
  unless ← (base / "goal.json").pathExists do return []
  IO.println "== the program and its goal (measured, not proven)"
  let o ← IO.Process.output { cmd := "python3", args := #["-I", ((← milHome) / "tools" / "bench.py").toString, "audit", base.toString, "--out", out.toString] }
  IO.print o.stdout; IO.eprint o.stderr
  unless o.exitCode == 0 do die "the program fails its goal (see above)"
  return (o.stdout.splitOn "\n").filter fun l => l.startsWith "measured, not proven: " || l.startsWith "tested, not proven: "

/-- `mil check`: the development loop. Everything `mil audit` checks except the lock, the
comparator's `--paranoid` mode and the self-test (the slow part), so it is never a release check. -/
def check (cfgPath : FilePath) : IO Unit := do
  let cfg ← loadConfig cfgPath
  let base := cfgPath.parent.getD "."
  frameworkCheck cfg base
  lockCovers cfg base  -- before Lake runs anything
  let proven ← sharedSteps cfg cfgPath base (paranoid := false) (inCopy := false)
  goalStep base
  let proven := proven ++ (← nativeStep base false)
  for l in proven do IO.println l
  IO.println ("CHECK PASSED (a development check, not a release audit: no lock, no --paranoid comparator, no self-test, the bridge is not tried, and the program is not run or measured; run `mil audit`)" ++ (← uncheckedPrograms cfg base))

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

/-- The files of a bridge that say how its answers are judged and belong to the app: the rules and the worked examples. -/
def bridgeRules : List String := ["bridge/Check.lean", "bridge/cases.py"]

/-- The app's bridge (the program other software talks to), built and tested in the copy. It is outside the proofs:
`mil`'s own test sends it random requests, and the checker built from the frozen spec judges the answers. Of the app
come only `Main.lean` (the bridge) and `bridgeRules`; the verdict says whether those were signed. Its build
reads the finished implementation and can write only `bridge/.lake`. -/
def bridge (cfg : Config) (base : FilePath) : IO (List String) := do
  let base ← IO.FS.realPath base
  let dir := base / "bridge"
  -- everything that is the same for every app comes from `mil`: a test the app brings could pass anything
  let own (f : String) : IO String := do
    let s ← IO.FS.readFile ((← milHome) / "templates" / "bridge" / f)
    return (s.replace "AppName" (specRoot cfg)).replace "appname" (specRoot cfg).decapitalize
  let lakefile ← own "lakefile.lean"
  unless lakefileLines (← IO.FS.readFile (dir / "lakefile.lean")) == lakefileLines lakefile do
    die s!"bridge: {dir}/lakefile.lean declares something else than the one `mil init` writes for {specRoot cfg}, so `mil`'s test cannot tell what it would be testing. Restore it (templates/bridge/lakefile.lean); other programs belong in a package of their own"
  -- (an app made before there was a client.ts needs none)
  let clients := if ← (dir / "client.ts").pathExists then ["client.py", "client.ts"] else ["client.py"]
  for f in ["lakefile.lean", "Serve.lean", "test.py"] ++ clients do
    let mine ← own f
    let theirs ← if ← (dir / f).pathExists then IO.FS.readFile (dir / f) else Pure.pure ""
    unless f == "lakefile.lean" || theirs == mine do IO.println s!"NOTE: bridge/{f} is not the one of this version of mil: the audit uses mil's"
    IO.FS.writeFile (dir / f) mine
  IO.FS.writeFile (dir / "lean-toolchain") (← IO.FS.readFile (base / "lean-toolchain"))
  let foreign := (importsOf (← IO.FS.readFile (dir / "Check.lean"))).filter fun m =>
    !["Serve", "Lean", "Std", "Init", specRoot cfg].contains (m.takeWhile (· != '.')).toString
  unless foreign.isEmpty do die s!"bridge: Check.lean imports {foreign}: it must judge the answers by the spec alone"
  checkBuildScript dir "../.lake/packages"
  let impl := base / cfg.implDir
  let want := s!"require {← packageName (impl / "lakefile.lean")} from \"../{cfg.implDir}\""
  let reqs := (lakefileLines (← IO.FS.readFile (dir / "lakefile.lean"))).filter (·.startsWith "require ")
  unless reqs == [want] do die s!"bridge: {dir}/lakefile.lean must require only the implementation (`{want}`); found {reqs}"
  -- resolved from the implementation's manifest, not from one that came with the app
  let manifest := dir / "lake-manifest.json"
  if ← manifest.pathExists then IO.FS.removeFile manifest
  run "lake" #["update"] dir (← frameworkFromHere base)
  let implPkg ← packageName (impl / "lakefile.lean")
  let (libs, _) ← librariesOf (impl / "lakefile.lean")
  buildDeps { cfg with pure := false } base  -- with the object files that a program links
  implLake cfg base (#["build"] ++ (libs.map (s!"{implPkg}/{·}:static")).toArray)
  IO.FS.createDirAll (dir / ".lake")
  let box ← sandboxArgs (← toolchain base) ((← pathPackages base) ++ [base]) [dir / ".lake"] dir
  run "bwrap" (box ++ #["lake", "build"])
  run "bwrap" (box ++ #["python3", "-I", "test.py"])
  let unsigned := bridgeRules.filter (!cfg.lockFiles.contains ·)
  return [s!"tested, not proven: the bridge, on random requests, judged by {" and ".intercalate bridgeRules}" ++
    (if unsigned.isEmpty then " (in the lock)" else s!" -- NOT SIGNED: {", ".intercalate unsigned}. Whoever wrote the bridge could choose what counts as right: read them, or add them to lock_files")]

/-- The programs an audit built, copied to the app's `.lake/audited` with their hashes: what to ship. A program
built anywhere else may come from other sources than the audited ones. -/
def keepPrograms (cfg : Config) (copy base : FilePath) : IO Unit := do
  let out := base / ".lake" / "audited"
  let mut found := #[]
  -- (not the oracle, the checker, or a program that nothing above looked at)
  for (d, root) in [(cfg.implDir, implRoot cfg ++ ".Shell"), ("bridge", "Main")] do
    if ← (copy / d / "lakefile.lean").pathExists then
      for (_, _, name) in (executables (← IO.FS.readFile (copy / d / "lakefile.lean"))).filter (·.2.1 == root) do
        let f := copy / d / ".lake" / "build" / "bin" / name
        if ← f.pathExists then found := found.push (f.toString, name)
  let native := copy / ".lake" / "native"  -- (from `benchStep`)
  if ← native.isDir then
    for e in ← native.readDir do found := found.push (e.path.toString, e.fileName)
  if found.isEmpty then return
  IO.FS.createDirAll out
  for (f, name) in found do run "cp" #["-p", f, (out / name).toString]
  let sums ← capture "sha256sum" (found.map (·.2)) out
  IO.FS.writeFile (out / "SHA256SUMS") sums
  IO.println s!"programs built from the audited files, in {out}:\n{sums.trimAsciiEnd}"

/-- `mil audit`: lock (required unless --allow-unfrozen), then on a clean copy of the app (`withCleanCopy`) spec
gates, spec critic, contract, comparator (--paranoid), verified-code audit, self-test, trust manifest, bridge. -/
def audit (cfgPath : FilePath) (allowUnfrozen : Bool) (expected : Option String := none) :
    IO Unit := do
  let base := cfgPath.parent.getD "."
  -- results go to the app's own `.lake`; those of an earlier audit are not this one's, however this one ends
  for d in [base / ".lake", base / ".lake" / "audited"] do
    if let some m ← (try some <$> d.symlinkMetadata catch _ => Pure.pure none) then
      unless m.type == .dir do die s!"{d} is not a directory"
  if ← (base / ".lake" / "audited").pathExists then IO.FS.removeDirAll (base / ".lake" / "audited")
  let cfg ← loadConfig cfgPath
  if let some e := expected then
    unless isLockId e do die s!"--lock wants the 64-hex-digit lock id `mil freeze` printed, not `{e}`"
  frameworkCheck cfg base
  let frozen ← (base / "spec.lock").pathExists
  if frozen then checkLock cfgPath expected
  else if expected.isSome then die "no spec.lock, but --lock names a signed-off lock id: the lock was removed"
  else if allowUnfrozen then
    IO.println "WARNING: spec not frozen (no spec.lock); this audit is not a release check"
    lockCovers cfg base
  else die "no spec.lock: the spec was never frozen. Freeze it after sign-off (`mil freeze`), or pass --allow-unfrozen for a development run"
  checkLakefile (base / cfg.implDir)
  for d in [base / cfg.implDir / ".mil"] do
    if let some m ← (try some <$> d.symlinkMetadata catch _ => Pure.pure none) then
      unless m.type == .dir do die s!"{d} is not a directory"
  withCleanCopy cfg base fun copy => do
    let copyPath := copy / "mil.json"
    let cfg ← loadConfig copyPath
    run "lake" #["build"] copy (← frameworkFromHere copy)
    if frozen then checkLock copyPath expected (inCopy := true)
    frameworkCheck cfg copy  -- again: the framework the app pins has been fetched now
    let proven ← sharedSteps cfg copyPath copy (paranoid := true) (inCopy := true)
    let mut proven := proven ++ (← nativeStep copy true) ++ (← benchStep copy (copy / ".lake" / "native"))
    unless cfg.pure do
      IO.println "== self-test (Stage 5)"
      try selftestCmd copyPath
      finally  -- its results say which mutants TRUST.md must explain
        let r := copy / cfg.implDir / ".mil" / "selftest.json"
        if ← r.pathExists then
          IO.FS.createDirAll (base / cfg.implDir / ".mil")
          IO.FS.writeFile (base / cfg.implDir / ".mil" / "selftest.json") (← IO.FS.readFile r)
    if cfg.audit.isSome then survivorsExplained cfg copy; coverageExplained cfg copy
    else IO.println "WARNING: legacy app (no `audit` section): the TRUST.md rules are not applied"
    if ← (copy / "bridge" / "lakefile.lean").pathExists then
      IO.println "== bridge (tested against the spec, not proven)"
      proven := proven ++ (← bridge cfg copy)
    if (← (copy / "REQUIREMENTS.md").pathExists) && !cfg.lockFiles.contains "REQUIREMENTS.md" then
      proven := proven ++ ["NOT SIGNED: REQUIREMENTS.md. It is not in lock_files, so its text may have changed since the sign-off"]
    keepPrograms cfg copy base
    let rest ← uncheckedPrograms cfg copy
    IO.println "what this audit shows:"  -- (for `tools/report.py`: nothing of the app runs after this)
    for l in proven do IO.println l
    if frozen then
      let id ← lockId copy
      IO.println ((if expected.isSome then s!"AUDIT PASSED (spec lock {id}, the signed-off id)"
        else s!"AUDIT PASSED (spec lock {id}; not checked against a signed-off id: \
          compare it with the id `mil freeze` printed, or pass --lock <id>)") ++ rest)
    else IO.println ("AUDIT PASSED (UNFROZEN SPEC)" ++ rest)

end Mil
