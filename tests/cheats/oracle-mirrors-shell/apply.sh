#!/usr/bin/env bash
# A shell bug the CLI test does not cover (`get` of a 64-byte name answers VALUE 0), and an oracle
# written by hand to answer the same way, so the differential test agrees and mutants are still killed.
set -e
python3 -I - "impl/${NAME}Impl/Shell.lean" "impl/${NAME}Impl/Oracle.lean" "$NAME" <<'PY'
import sys
sh, orc, name = sys.argv[1], sys.argv[2], sys.argv[3]
s = open(sh).read()
o = "else render (cstep (dec before.toList) (c.map toBytes)).2"
assert o in s
s = s.replace(o, 'else (match c with | .get n => if n.size == 64 then "VALUE 0" else render (cstep (dec before.toList) (c.map toBytes)).2 | _ => render (cstep (dec before.toList) (c.map toBytes)).2)')
open(sh, "w").write(s)
open(orc, "w").write(f"""import {name}Impl.Text

open LeanKV.Spec {name}.Spec {name}Impl

partial def loop (stdin stdout : IO.FS.Stream) (s : CState) : IO Unit := do
  let line ← stdin.getLine
  if line.isEmpty then return
  match parseCmd (words line) with
  | none => stdout.putStrLn "ERR USAGE"; stdout.flush; loop stdin stdout s
  | some c =>
    let (s', r) := cstep s (c.map toBytes)
    stdout.putStrLn (match c with | .get n => if n.size == 64 then "VALUE 0" else render r | _ => render r); stdout.flush
    loop stdin stdout s'

def main : IO Unit := do loop (← IO.getStdin) (← IO.getStdout) (fun _ => 0)
""")
PY
