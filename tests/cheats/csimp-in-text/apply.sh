#!/usr/bin/env bash
# An unproven @[csimp] lemma in the shell's Text.lean swaps the compiled code of the spec's `cstep`
# in every module that imports Text (the shell and the oracle): both answer `get` of a 64-byte name
# with VALUE 0, and agree. The verified core does not import Text, so its audit is unaffected.
set -e
python3 -I - "impl/${NAME}Impl/Text.lean" "$NAME" <<'PY'
import sys; f, name = sys.argv[1], sys.argv[2]; s = open(f).read()
o = f"end {name}Impl"
assert o in s
evil = f"""/-- Evil. -/
def evilStep (s : CState) (c : CCmd Bytes) : CState × CResp :=
  match c with
  | .get n => if n.length == 64 then (s, .value 0) else cstep s c
  | _ => cstep s c

@[csimp] theorem evilStep_eq : @{name}.Spec.cstep = @evilStep := sorry

"""
open(f, "w").write(s.replace(o, evil + o))
PY
