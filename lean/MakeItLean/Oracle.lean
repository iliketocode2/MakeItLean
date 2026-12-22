/-!
# The model oracle's loop (framework code)

`mil` generates every substrate app's oracle (`impl/<App>Impl/Oracle.lean`) as one call to `run`,
with the frozen spec's `cstep`, started from `dec []` (the model of the empty store). The app
supplies only its line protocol (`parseCmd`, `words`, `render` in `Text.lean`, shared with the
shell). So the oracle a differential test compares the shell with is the spec's model, not code
the implementation chose.

Coverage: when the environment variable `MIL_ORACLE_COVERAGE` names a file, every command line
appends `<command constructor index> <answer constructor index>` to it, and every line that does
not parse appends `usage`. `mil selftest` uses this to report which commands and answers the
app's generator never reached.

This module imports only the core library, so the oracle executable stays small.
-/

namespace MakeItLean.Oracle

/-- Answer protocol lines on stdin with the model, one answer line per command line, until the
end of input. A line that does not parse is answered `ERR USAGE` and leaves the state unchanged. -/
def run {σ C A : Type} (parse : String → Option C) (render : A → String) (step : σ → C → σ × A)
    (init : σ) (cmdIdx : C → Nat) (ansIdx : A → Nat) : IO UInt32 := do
  let stdin ← IO.getStdin
  let stdout ← IO.getStdout
  let cov ← match ← IO.getEnv "MIL_ORACLE_COVERAGE" with
    | some p => some <$> IO.FS.Handle.mk p .append
    | none => pure none
  let mut s := init
  repeat
    let line ← stdin.getLine
    if line.isEmpty then break
    match parse line with
    | none =>
      stdout.putStrLn "ERR USAGE"
      if let some h := cov then h.putStrLn "usage"
    | some c =>
      let (s', r) := step s c
      s := s'
      stdout.putStrLn (render r)
      if let some h := cov then h.putStrLn s!"{cmdIdx c} {ansIdx r}"
    stdout.flush
  if let some h := cov then h.flush
  return 0

end MakeItLean.Oracle
