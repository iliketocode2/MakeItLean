import Mil.Config

/-! `mil`: an app's packages, the checks on its build scripts, and the sandbox its code runs in. -/

open Lean System

namespace Mil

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

/-- The framework's own packages that an app may require by path. -/
def frameworkPackages : IO (List FilePath) := do
  let home ← IO.FS.realPath (← milHome)
  return [home / "lean", home / "examples" / "kvstore"]

/-- An app's dependencies by path, except those inside its clones of git dependencies. Only the framework's
own packages may be required by path: a folder of the app, or any other, is in no lock. -/
def frameworkDeps (base : FilePath) : IO (List FilePath) := do
  let j ← IO.ofExcept (Json.parse (← IO.FS.readFile (base / "lake-manifest.json")))
  let own ← frameworkPackages
  let mut out := []
  for p in (j.getObjValAs? (Array Json) "packages").toOption.getD #[] do
    let s (k : String) := (p.getObjValAs? String k).toOption.getD ""
    if s "type" != "path" || (comps (s "dir")).take 2 == [".lake", "packages"] then continue
    let some d ← (try some <$> IO.FS.realPath (base / s "dir") catch _ => Pure.pure none)
      | die s!"package `{s "name"}`: {base / s "dir"} not found"
    unless own.any fun o => (comps o).isPrefixOf (comps d) do
      die s!"spec lock: the spec depends on {d} by path, so the lock cannot cover it. Require it by git, at a commit"
    out := out ++ [d]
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
second source for a module could be checked while the first is compiled into the program. A package's
clones of its dependencies are in `packagesDir` and nowhere else: `mil` fills that folder. -/
def lakefileOddLines (src packagesDir : String) : List String := Id.run do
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
    ("exeName", str), ("root", name), ("packagesDir", (· == "\"" ++ packagesDir ++ "\"")), ("supportInterpreter", bool),
    ("version", version), ("description", str), ("keywords", array str), ("leanOptions", array option)]
  let ok (l : String) : Bool :=
    let ws := (l.splitOn " ").filter (· != "")
    l == "import Lake" ||
    (match ws with
      | "open" :: ns => !ns.isEmpty && ns.all (["Lake", "DSL", "System"].contains ·)
      | [k, n] | [k, n, "where"] => ["package", "lean_lib", "lean_exe"].contains k && word (unquoted n)
      | ["require", n, "from", p] => word n && str p
      | ["require", n, "from", "git", u, "@", r] => word n && str u && str r
      | ["require", n, "from", "git", u, "@", r, "/", p] => word n && str u && str r && str p
      | ["require", o, "/", n, "@", r] | ["require", o, "/", n, "@", "git", r] => str o && str n && str r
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

/-- Refuse a build script that could run code, or take sources or dependencies from somewhere else. -/
def checkBuildScript (pkg : FilePath) (packagesDir : String) : IO Unit := do
  let f := pkg / "lakefile.lean"
  let odd := lakefileOddLines (← IO.FS.readFile f) packagesDir
  unless odd.isEmpty do
    die s!"build script check: {f} may only declare packages, libraries and executables with literal fields (roots, globs, root, exeName, supportInterpreter, leanOptions, version, description, keywords; packagesDir only as \"{packagesDir}\"), because a lakefile is a program Lake runs. Not allowed:\n  {"\n  ".intercalate odd}"

/-- The spec package's build script (signed off, but written by an agent like the rest). -/
def checkSpecLakefile (base : FilePath) : IO Unit := checkBuildScript base ".lake/packages"

/-- A package without a manifest was never built: resolve its dependencies, as its first build would. -/
def ensureManifest (base : FilePath) : IO Unit := do
  checkSpecLakefile base
  unless ← (base / "lake-manifest.json").pathExists do run "lake" #["update"] base

/-- Refuse an implementation whose build script could run code, or whose git dependencies are
clones of its own (which its build could write to). -/
def checkLakefile (impl : FilePath) : IO Unit := do
  checkBuildScript impl "../.lake/packages"
  let m := impl / "lake-manifest.json"
  if ← m.pathExists then
    let j ← IO.ofExcept (Json.parse (← IO.FS.readFile m))
    let ps := (j.getObjValAs? (Array Json) "packages").toOption.getD #[]
    let dir := (j.getObjValAs? String "packagesDir").toOption.getD ".lake/packages"
    if ps.any (fun p => (p.getObjValAs? String "type").toOption == some "git") && dir != "../.lake/packages" then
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

/-- `lake build <args>` in a spec package, while no other `mil` builds that package or one it needs. Several apps share
such a package (LeanKV, the framework), and two Lakes that compile the same file at once break each other's output. -/
def buildSpec (base : FilePath) (args : Array String := #[]) : IO Unit := do
  let base ← IO.FS.realPath base
  let others ← if ← (base / "lake-manifest.json").pathExists then pathPackages base else Pure.pure []
  -- always in the same order, so that two of them never wait for each other
  let dirs := ((base :: others).map (·.toString)).eraseDups.mergeSort (· ≤ ·)
  let held ← dirs.mapM fun (d : String) => do
    IO.FS.createDirAll (FilePath.mk d / ".lake")
    let h ← IO.FS.Handle.mk (FilePath.mk d / ".lake" / "mil-build.lock") .write
    unless ← h.tryLock do IO.println s!"waiting for another build in {d}"; h.lock
    Pure.pure h
  try run "lake" (#["build"] ++ args) base
  finally for h in held do h.unlock

/-- Build what the implementation needs from its dependencies, outside the sandbox and from the
spec package's workspace (locked, and not the implementation's code): the sandboxed build finds them
finished, and could not write them. For an app with an executable that includes the object files it links. -/
def buildDeps (cfg : Config) (base : FilePath) : IO Unit := do
  buildSpec base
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
  buildSpec base targets

end Mil
