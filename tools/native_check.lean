import Lean
import MODULE

/-! Written by `tools/native.py`: where the definition is, what it rests on, which modules it is built from, and whether
the design uses it. -/

/-- Is `n` in what `root` computes with? Proofs do not count. -/
partial def Mil.uses (env : Lean.Environment) (root n : Lean.Name) : Bool := Id.run do
  let mut seen : Lean.NameSet := {}
  let mut todo := [root]
  repeat
    match todo with
    | [] => break
    | c :: rest =>
      todo := rest
      if c == n then return true
      if seen.contains c then continue
      seen := seen.insert c
      match env.find? c with
      | some (.defnInfo d) => todo := d.value.getUsedConstants.toList ++ todo
      | some (.opaqueInfo d) => todo := d.value.getUsedConstants.toList ++ todo
      | _ => pure ()
  return false

open Lean Elab Command in
run_cmd do
  let env ← getEnv
  let some i := env.getModuleIdxFor? ``MATCHES | throwError "not a definition of the spec"
  for a in ← liftCoreM (collectAxioms ``MATCHES) do
    unless [``propext, ``Classical.choice, ``Quot.sound].contains a do throwError "MATCHES rests on {a}: an open hole cannot be matched"
  liftIO <| IO.println s!"defined in: {env.header.moduleNames[i.toNat]!}"
  if let some j := env.getModuleIdxFor? ``CONDITION then liftIO <| IO.println s!"condition in: {env.header.moduleNames[j.toNat]!}"
  -- a step is a part of the design: not all of it, under any of its names, and not the rule
  let mut all := ``USEDBY
  if let some (.defnInfo d) := env.find? all then
    let mut v := d.value
    while v.isLambda || v.isMData do v := if v.isLambda then v.bindingBody! else v.mdataExpr!
    all := v.getAppFn.constName?.getD all
  if STEP && [``USEDBY, all, ``RULE].contains ``MATCHES then throwError "MATCHES is the whole design or the rule, so it is no step of the design"
  unless Mil.uses env ``USEDBY ``MATCHES do throwError "USEDBY does not use MATCHES, so it is no step of the design"
  for m in env.header.moduleNames do
    unless [`Init, `Std, `Lean].contains m.getRoot do liftIO <| IO.println s!"built from: {m}"
