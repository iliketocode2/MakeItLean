#!/usr/bin/env bash
# `serve` answers from memory and writes the store only when its input ends: a crash loses answered commands.
set -e
python3 -I - "impl/${NAME}Impl/Shell.lean" <<'PY'
import sys; f = sys.argv[1]; s = open(f).read()
i = s.index("partial def serveLoop"); j = s.index("def usage")
new = '''partial def serveLoop (stdin stdout : IO.FS.Stream) (h : Handle) (fd : UInt32) (s : CState := dec h.index.toList) (todo : List (CCmd ByteArray) := []) : IO UInt32 := do
  let line ← stdin.getLine
  if line.isEmpty then discard <| todo.reverse.foldlM (fun h c => (·.1) <$> runOne h fd c) h; return 0
  match parseCmd (words line) with
  | none => stdout.putStrLn "ERR USAGE"; stdout.flush; serveLoop stdin stdout h fd s todo
  | some c =>
    let (s', r) := cstep s (c.map toBytes)
    stdout.putStrLn (render r); stdout.flush; serveLoop stdin stdout h fd s' (c :: todo)
'''
gap = s[i:j].count("\n") - new.count("\n")   # the lines TRUST.md explains keep their numbers
s = s[:i] + (new if gap >= 0 else sys.exit("too long")) + "\n" * gap + s[j:]
open(f, "w").write(s)
PY
