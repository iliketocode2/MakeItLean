import Mil.Review

/-! `mil`: `mil init` and the generated oracle. -/

open Lean System

namespace Mil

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
  (`examples/feed/`, `examples/counter/`, `examples/ledger/`, `examples/kvstore/`) are under `MIL_HOME`. They are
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

/-- `mil init`: copy one of templates/ (`app`: an app on the LeanKV substrate) into `dir`, renaming `AppName`/`appname`. Inside the framework checkout the app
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
  -- in lower case it is also a word of the lakefiles
  if ["abbrev", "at", "axiom", "by", "class", "def", "deriving", "do", "else", "end", "example", "export", "extends", "extern", "for", "from",
      "fun", "have", "if", "import", "in", "inductive", "infix", "instance", "let", "macro", "match", "module", "mutual", "namespace",
      "notation", "opaque", "open", "package", "partial", "post", "prefix", "prelude", "private", "protected", "public", "require", "return",
      "script", "section", "set", "show", "structure", "syntax", "target", "then", "theorem", "universe", "variable", "where", "with"].contains name.decapitalize then
    die s!"{name} is a word of the Lean language: choose another name"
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
  IO.println s!"created {dir} (spec package; implementation in {dir}/impl; {how})"
  if let some a := agent then
    if inside then IO.println "--agent: inside the checkout the repository's own AGENTS.md and .claude/ apply; nothing written"
    else agentSetup a root absDir
  let quoted (s : String) := if s.contains ' ' then s!"\"{s}\"" else s
  -- one next step, and it comes last
  if template == "fast" then IO.println s!"
Next: try the example, before you change anything.
  cd {quoted dir}
  mil improve mil.json \"The plain program\"        # test it, measure it: the version to beat
Then add `std::ios::sync_with_stdio(false);` as the first line of main() in native/main.cc, and
  mil improve mil.json \"Read in blocks\"           # is it still right, and is it faster?
After that, your own rule: {root}/docs/OPTIMIZE.md"
  else IO.println s!"\nNext: write {dir}/REQUIREMENTS.md, what the program must do. The stages after it: {root}/docs/GUIDE.md"

/-- `mil init [--fast|--pure|--lib] [--agent claude|codex] <AppName> <dir>`, flags in any order. -/
partial def initArgs (args : List String) (template : String := "app") (agent : Option String := none) : IO Unit :=
  match args with
  | "--fast" :: r => initArgs r "fast" agent
  | "--pure" :: r => initArgs r "pure" agent
  | "--lib" :: r => initArgs r "lib" agent
  | "--agent" :: a :: r =>
    if a == "claude" || a == "codex" then initArgs r template (some a) else die s!"--agent: claude or codex, not {a}"
  | [n, d] => init n d template agent
  | _ => die "usage: mil init [--fast|--pure|--lib] [--agent claude|codex] <AppName> <dir>"

end Mil
