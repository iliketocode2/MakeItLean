import Lean
import MODULE

/-! Written by `tools/native.py`: where the definition is, what it rests on, and which modules it is built from. -/

open Lean Elab Command in
run_cmd do
  let env ← getEnv
  let some i := env.getModuleIdxFor? ``MATCHES | throwError "not a definition of the spec"
  for a in ← liftCoreM (collectAxioms ``MATCHES) do
    unless [``propext, ``Classical.choice, ``Quot.sound].contains a do throwError "MATCHES rests on {a}: an open hole cannot be matched"
  liftIO <| IO.println s!"defined in: {env.header.moduleNames[i.toNat]!}"
  if let some j := env.getModuleIdxFor? ``CONDITION then liftIO <| IO.println s!"condition in: {env.header.moduleNames[j.toNat]!}"
  for m in env.header.moduleNames do
    unless [`Init, `Std, `Lean].contains m.getRoot do liftIO <| IO.println s!"built from: {m}"
