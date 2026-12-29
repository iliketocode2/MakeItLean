import Mil.Lock

/-! `mil`: the clean copy that `mil audit` works in. -/

open Lean System

namespace Mil

/-- The files of an app below `dir`, relative to `root`. Build output and version control are not files
of the app. A link is refused: what it points to is not in the app. -/
partial def appFiles (root : FilePath) (dir : String) : IO (Array String) := do
  let mut out := #[]
  for e in ← (root / dir).readDir do
    if [".lake", ".git", ".mil", "node_modules", "__pycache__"].contains e.fileName then continue
    let rel := s!"{dir}/{e.fileName}"
    match (← e.path.symlinkMetadata).type with
    | .dir => out := out ++ (← appFiles root rel)
    | .file => out := out.push rel
    | _ => die s!"clean copy: {root / rel} is a link or a special file. The audit covers the files of the app, so replace it with the file itself"
  return out

/-- What an audit reads of an app: the locked files and the lock, the documents beside them, the spec critic,
the implementation, the bridge and the parts in other languages. Anything else (another folder, build output) is not copied, so a
passing audit cannot depend on it. -/
def auditedFiles (cfg : Config) (base : FilePath) : IO (Array String) := do
  let isDir (d : String) : IO Bool := do
    let some m ← (try some <$> (base / d).symlinkMetadata catch _ => Pure.pure none) | return false
    unless m.type == .dir do die s!"clean copy: {base / d} is not a folder (a link?)"
    return true
  if (comps cfg.implDir).length != 1 || cfg.implDir.startsWith "." || cfg.implDir.startsWith "/" then
    die s!"mil.json: impl_dir: {cfg.implDir}: expected the name of a folder beside mil.json"
  let mut out := (lockList cfg).toArray
  for e in ← base.readDir do
    -- (a legacy lock does not cover the manifest)
    if e.fileName == "spec.lock" || e.fileName == "lake-manifest.json" || e.path.extension == some "md" then
      if (← e.path.symlinkMetadata).type == .file then out := out.push e.fileName
  for d in [s!"{(cfg.specModule.takeWhile (· != '.'))}/SpecCritic", cfg.implDir, "bridge", "native"] do
    if ← isDir d then out := out ++ (← appFiles base d)
  return (out.toList.eraseDups).toArray

/-- Run `act` on a fresh copy of the app: only the files above, and beside them, at the same relative places,
copies of the framework packages the app requires by path (from `mil`'s own checkout). An app that requires the
framework by git gets it fetched again, at the locked commit. The app's own folder is only read.
`MIL_KEEP_AUDIT=1` keeps the copy. -/
def withCleanCopy {α : Type} (cfg : Config) (base : FilePath) (act : FilePath → IO α) : IO α := do
  let app ← IO.FS.realPath base
  let home ← IO.FS.realPath (← milHome)
  let files ← auditedFiles cfg app
  let under (a b : FilePath) : Bool := (comps b).isPrefixOf (comps a)
  let deps ← frameworkDeps app
  let beside := (← frameworkPackages).filter fun p => deps.any (under · p)
  let beside := beside ++ (if under app home then [home / "tools"] else [])
  let cs := (app :: beside).map comps
  let n := ((List.range app.toString.length).takeWhile fun i => cs.all fun l => i < l.length && l[i]? == cs.head![i]?).length
  let n := if cs.any (·.length == n) then n - 1 else n
  let rel (p : FilePath) : String := "/".intercalate ((comps p).drop n)
  let stage ← IO.FS.realPath (← capture "mktemp" #["-d", "-t", "mil-audit-XXXXXX"]).trimAscii.toString
  let copy := stage / rel app
  try
    for p in beside do
      IO.FS.createDirAll ((stage / rel p).parent.getD stage)
      run "cp" #["-a", p.toString, (stage / rel p).toString]
    IO.FS.createDirAll copy
    run "cp" (#["-p", "--no-dereference", "--parents", "--"] ++ files ++ #[copy.toString]) app
    IO.println s!"clean copy: {files.size} files of {app}, in {copy}"
    act copy
  finally
    if (← IO.getEnv "MIL_KEEP_AUDIT").isSome then IO.eprintln s!"the audit's copy is kept at {stage}"
    else IO.FS.removeDirAll stage

end Mil
