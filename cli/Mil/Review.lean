import Mil.Stage

/-! `mil`: `mil review`. -/

open Lean System

namespace Mil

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
  buildSpec base #[pfx, "MakeItLean.Review"]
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
  for f in cfg.lockFiles ++ (lockList cfg).filter (!cfg.lockFiles.contains ·) do
    let text ← IO.FS.readFile (base / f)
    let mut fence := "`````"
    while (text.splitOn fence).length > 1 do fence := fence ++ "`"
    extra := extra ++ s!"\n### `{f}` (all of it)\n\n{fence}{if f.endsWith ".lean" then "lean" else ""}\n{text.trimAsciiEnd}\n{fence}\n"
  extra := extra ++ s!"\n{digestLine}{← specDigest cfg base}. `mil freeze` refuses any other.\n"
  IO.FS.writeFile (base / "SPEC_REVIEW.md") ((← IO.FS.readFile (base / "SPEC_REVIEW.md")) ++ extra)

end Mil
