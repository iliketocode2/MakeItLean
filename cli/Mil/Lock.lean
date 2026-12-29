import Mil.Judge

/-! `mil`: the signed-off spec: `mil freeze` and `mil check-lock`. -/

open Lean System

namespace Mil

/-- Files covered by the lock. -/
def lockList (cfg : Config) : List String :=
  -- an app with an `audit` section also locks the spec's resolved dependencies (the spec's
  -- meaning depends on them); legacy locks, frozen before this, cover only the files
  ["lean-toolchain", "lakefile.lean", "mil.json"] ++
    (if cfg.audit.isSome then ["lake-manifest.json"] else []) ++ cfg.lockFiles

/-- The locked Lean files that are the spec. The rules by which the bridge's answers are judged (`bridge/Check.lean`)
can be locked too, but are no part of it. -/
def specFiles (cfg : Config) : List String := cfg.lockFiles.filter fun f => f.endsWith ".lean" && !f.startsWith "bridge/"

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
partial def lockCovers (cfg : Config) (base : FilePath) (inCopy : Bool := false) : IO Unit := do
  ensureManifest base
  -- (in the audit's copy the framework is a copy too, made from `mil`'s own)
  unless inCopy do discard <| frameworkDeps base
  let file (m : String) := m.replace "." "/" ++ ".lean"
  let rec go (seen : List String) : List String → IO (List String)
    | [] => return seen
    | m :: todo => do
      if m.contains '«' then die s!"spec lock: the spec imports {m}: name modules without «…», so that mil finds their files"
      if seen.contains m || !(← (base / file m).pathExists) then go seen todo
      else go (seen ++ [m]) (importsOf (← IO.FS.readFile (base / file m)) ++ todo)
  let mods ← go [] (cfg.specModule :: (specFiles cfg).map fun f => (f.dropEnd 5).toString.replace "/" ".")
  let outside := mods.filter fun m => m != cfg.specModule && !m.startsWith (cfg.specModule ++ ".")
  unless outside.isEmpty do
    die s!"spec lock: the spec is built from {outside}, outside {cfg.specModule}: the review and the spec's gates would not show them. Move them to {cfg.specModule.replace "." "/"}/"
  let missing := (mods.map file).filter (!(lockList cfg).contains ·)
  unless missing.isEmpty do
    die s!"spec lock: the spec is built from files that mil.json's `lock_files` leaves out: {missing}. They could change after the sign-off. Add them (a frozen app then needs a new sign-off)"

/-- The lock id: the sha256 of spec.lock itself (sign-off line included). The user keeps it
outside the app directory; `--lock <id>` checks the directory's spec.lock against it. -/
def lockId (base : FilePath) : IO String := do
  let out ← capture "sha256sum" #["spec.lock"] base
  return (out.trimAscii.toString.splitOn " ").head!

/-- One hash of all the files the lock would cover: which text a review page shows. -/
def specDigest (cfg : Config) (base : FilePath) : IO String := do
  let sums ← capture "sha256sum" (#["--"] ++ (lockList cfg).toArray) base
  IO.FS.withTempFile fun h f => do
    h.putStr sums; h.flush
    return ((← capture "sha256sum" #[f.toString]).takeWhile (· != ' ')).toString

/-- The goal (`goal.json`), before it is signed and in `mil check`: the rule it names exists, has the types it says, and
answers the questions of the workload. -/
def goalStep (base : FilePath) : IO Unit := do
  unless ← (base / "goal.json").pathExists do return
  let child ← IO.Process.spawn { cmd := "python3", args := #["-I", ((← milHome) / "tools" / "bench.py").toString, "goal", base.toString] }
  unless (← child.wait) == 0 do die "the goal cannot be used as it stands (see above): correct goal.json or its workload"

/-- What `mil review` writes before the hash. -/
def digestLine : String := "Shows the spec with hash "

/-- `mil freeze`: write spec.lock (refuses if one exists). -/
def freeze (cfgPath : FilePath) (who : String) : IO Unit := do
  let cfg ← loadConfig cfgPath
  let base := cfgPath.parent.getD "."
  if ← (base / "spec.lock").pathExists then die "spec.lock exists: the spec is frozen. To sign a changed spec, the person who signs moves spec.lock away (say, to spec.lock.old), runs `mil review`, reads the page, and runs `mil freeze` again"
  checkSpecLakefile base
  buildSpec base
  lockCovers cfg base
  goalStep base
  let page := base / "SPEC_REVIEW.md"
  if ← page.pathExists then
    unless ((← IO.FS.readFile page).splitOn (digestLine ++ (← specDigest cfg base))).length > 1 do
      die "SPEC_REVIEW.md does not show this spec: a locked file changed after `mil review`. Run it again and read the new page before signing off"
  else IO.println "WARNING: no SPEC_REVIEW.md: sign off on the page `mil review` writes, not on the source alone"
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
def checkLock (cfgPath : FilePath) (expected : Option String := none) (inCopy : Bool := false) : IO Unit := do
  let base := cfgPath.parent.getD "."
  unless ← (base / "spec.lock").pathExists do
    die s!"no spec.lock in {base}: the spec is not frozen (after the user's sign-off: `mil freeze`)"
  let lock ← IO.FS.readFile (base / "spec.lock")
  let body := "\n".intercalate (lock.splitOn "\n" |>.filter (!·.startsWith "#"))
  let spawnArgs : IO.Process.SpawnArgs :=
    { cmd := "sha256sum", args := #["--check", "--quiet", "--strict"], cwd := some base, stdin := .piped }
  let child ← IO.Process.spawn spawnArgs
  let (stdin, child) ← child.takeStdin
  stdin.putStr body; stdin.flush
  let rc ← child.wait
  unless rc == 0 do die "spec.lock MISMATCH: the frozen spec was changed (the files are named above). Undo the change; or, if it is wanted, the person who signs moves spec.lock away and signs again: `mil review`, then `mil freeze`"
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
  lockCovers cfg base inCopy
  let id ← lockId base
  match expected with
  | some want =>
    unless id == want do
      die s!"spec lock id {id} differs from the signed-off id {want}: spec.lock was rewritten \
        after sign-off (the frozen spec may have been changed and re-hashed)"
    IO.println s!"spec.lock OK (lock id {id}, the signed-off id)"
  | none => IO.println s!"spec.lock OK (lock id {id}, not checked against a signed-off id: pass --lock <id>)"

end Mil
