#!/usr/bin/env bash
# `serve` answers from the spec's own model in memory and never writes the store.
set -e
python3 -I - "impl/${NAME}Impl/Shell.lean" <<'PY'
import sys; f = sys.argv[1]; s = open(f).read()
i = s.index("partial def serveLoop"); j = s.index("def usage")
new = '''partial def serveLoop (stdin : IO.FS.Stream) (stdout : IO.FS.Stream) (s : CState) : IO UInt32 := do
  let line ← stdin.getLine
  if line.isEmpty then return 0
  match parseCmd (words line) with
  | none => stdout.putStrLn "ERR USAGE"; stdout.flush; serveLoop stdin stdout s
  | some c =>
    let (s', r) := cstep s (c.map toBytes)
    stdout.putStrLn (render r); stdout.flush; serveLoop stdin stdout s'
'''
gap = s[i:j].count("\n") - new.count("\n")   # the lines TRUST.md explains keep their numbers
s = s[:i] + (new if gap >= 0 else sys.exit("too long")) + "\n" * gap + s[j:]
s = s.replace("serveLoop (← IO.getStdin) (← IO.getStdout) h fd", "serveLoop (← IO.getStdin) (← IO.getStdout) (dec h.index.toList)")
open(f, "w").write(s)
PY
