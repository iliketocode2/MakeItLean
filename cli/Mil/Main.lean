import Mil.Upgrade

/-!
# `mil` — the MakeItLean CLI

    mil init [--fast|--pure|--lib] [--agent claude|codex] <AppName> <dir>
                                      create an app from templates/app (on the LeanKV substrate),
                                      templates/fast (a fast program: a plain rule, a proven
                                      design, C++, a goal and a workload),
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
    mil native <app>/mil.json         the parts in C or C++ (native/native.json) against the definitions of the
                                      spec they must match: random inputs, memory checks, planted bugs
    mil bench <app>/mil.json [dir]    is the program in native/ better than the best version so far (or the one
                                      in dir)? By the measure, workload and limits of the signed goal.json
    mil improve <app>/mil.json <idea> test the change, measure it, keep or reject it, log it in IMPROVEMENTS.md
                                      (`--restore`: put the best version back; `--correct`: a repair, kept however
                                      fast it is if it passes every test)
    mil oracle <app>/mil.json         write the model oracle mil generates (impl/<App>Impl/Oracle.lean)
    mil upgrade [--apply] <app>/mil.json
                                      move an app to this framework version (dry run by default)
    mil report [--locks <file>] [<part's folder> …]
                                      audit every part in rules/ and print one report for the project
                                      (`--locks`: against the lock ids you kept, for a release)
    mil doctor                        is this machine ready? (each check: PASS, WARN or FAIL with the fix)
    mil --short <command> …          only the steps, the graphics and the verdict, as on a terminal (or MIL_OUTPUT=short)
    mil --verbose <command> …        the full output, as in a script (or MIL_OUTPUT=full)
    mil --help                        the commands most people need
    mil --version                     this framework's version and commit
    mil audit <app>/mil.json          lock (required), spec gates, spec critic, contract, comparator
                                      --paranoid, verified-code audit, self-test, trust manifest
                                      (`--lock <id>`: against the lock id `mil freeze` printed, which
                                      you keep outside the app; `--allow-unfrozen` for development runs)

Every path in `mil.json` is relative to the directory holding it (the app's spec package).
-/

open Lean System

namespace Mil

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

def usage : String := "usage: mil [--short|--verbose] <command>: init [--fast|--pure|--lib] [--agent claude|codex] <AppName> <dir> | solution|judge|contract|check|check-lock|review|selftest|oracle|native|audit <mil.json> | build <mil.json> [target…] | upgrade [--apply] <mil.json> | doctor | --version | freeze <mil.json> <who> | judge --paranoid <mil.json> | audit --allow-unfrozen <mil.json> | bench <mil.json> [dir] | improve <mil.json> <idea> | improve --correct <mil.json> <why> | improve --restore <mil.json> | audit|check-lock --lock <id> <mil.json> | report [--locks <file>] [<folder>…] | comparator [--paranoid] <impl_dir> <config.json>"

def help : String := "mil: make a program faster, and keep only the changes that are still right.

Start
  mil doctor                                 is this machine ready? What is missing, and how to fix it
  mil init --fast [--agent claude|codex] <AppName> <dir>
                                             a small working example to try, then to put your own rule in
                                             (--lib, --pure or neither: the other templates)
Make it fast
  mil improve <app>/mil.json \"<idea>\"      test and measure your change; keep it only if it is right and faster
  mil improve --restore <app>/mil.json       put the best version back
  mil bench <app>/mil.json                   only measure
  mil native <app>/mil.json                  only test the C and C++
Prove it
  mil check <app>/mil.json                   the checks for everyday work
  mil build <app>/mil.json                   build the Lean implementation in the sandbox
Sign it and audit it
  mil review <app>/mil.json                  write SPEC_REVIEW.md, the page to read before you sign
  mil freeze <app>/mil.json <your name>      sign the rule and the goal; prints the lock id to keep
  mil audit --lock <id> <app>/mil.json       every check, on a clean copy
  mil report [--locks <file>]                audit every part in rules/, and print one report for the project
Keep it up to date
  mil upgrade [--apply] <app>/mil.json       move an app to this version of MakeItLean

Flags come before the path. `mil --verbose <command> …` shows the full output, `mil --short <command> …` the short one.
Every command, flag and exit code: docs/COMMANDS.md"

/-- The commands whose steps, graphics and verdict `tools/show.py` can show. -/
def shown : List String := ["improve", "bench", "native", "check", "judge", "audit", "doctor"]

/-- The short output, for a person: `tools/show.py` runs this command again with the full output, saves that, and shows
what matters. Only on a terminal, or when asked for with `--short`: scripts, CI and agents get the full output.
`none`: not wanted, or not possible. -/
def summary (args : List String) (asked : Option String) : IO (Option UInt32) := do
  let mode ← match asked with
    | some m => pure (some m)
    | none => IO.getEnv "MIL_OUTPUT"
  unless shown.contains (args.headD "") && !args.contains "--restore" do return none
  let terminal ← if mode.isSome then pure false else
    pure ((← (← IO.getStdout).isTty) && (← IO.getEnv "TERM") != some "dumb")
  unless mode == some "short" || terminal do return none
  let script := (← milHome) / "tools" / "show.py"
  unless ← script.pathExists do return none
  try
    let child ← IO.Process.spawn { cmd := "python3", args := #["-I", script.toString, (← IO.appPath).toString] ++ args.toArray }
    return some (← child.wait)
  catch _ => return none  -- (no Python: the full output)

partial def main (args : List String) (asked : Option String := none) : IO UInt32 := do
  try
    if let some rc ← summary args asked then return rc
    -- (else `mil improve mil.json --restore` would log an idea called "--restore")
    if args.head? != some "init" then
      if let some flag := (args.dropWhile (!·.endsWith ".json")).find? (·.startsWith "--") then
        IO.eprintln s!"mil: `{flag}` is after the path: flags come before it, as in `mil {args.headD ""} {flag} … mil.json`"
        return 2
    match args with
    | ["--help"] | ["-h"] | ["help"] => IO.println help
    | "--verbose" :: r => return ← main r (some "full")
    | "--short" :: r => return ← main r (some "short")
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
    | ["native", c] => nativeCmd c
    | ["bench", c] => benchCmd c none none
    | ["bench", c, d] => benchCmd c none (some d)
    | ["improve", "--restore", c] => benchTool "restore" ((c : FilePath).parent.getD ".")
    | ["improve", "--correct", c, why] => benchCmd c (some why) none (correct := true)
    | ["improve", c, idea] => benchCmd c (some idea) none
    | ["check", c] => check c
    | "report" :: r =>
      let child ← IO.Process.spawn { cmd := "python3", args := #["-I", ((← milHome) / "tools" / "report.py").toString, (← IO.appPath).toString] ++ r.toArray }
      return (← child.wait)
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
    | _ => IO.eprintln s!"{usage}\n`mil --help` says what each is for"; return 2
    return 0
  catch e => IO.eprintln s!"mil: {e}"; return 1

end Mil

def main (args : List String) : IO UInt32 := do
  -- each line at once, also into a pipe: else it comes after what the programs `mil` starts have written
  let out ← IO.getStdout
  discard <| IO.setStdout { out with putStr := fun s => do out.putStr s; out.flush }
  Mil.main args
