import MakeItLean.AuditCore

/-!
# MakeItLean gates

Spec gates (Stage 1–2), run as commands at the end of an app's spec aggregator module:

    #assert_english_docs MyApp.Spec           -- every declaration has an `English:` doc
    #assert_holes_only_in_theorems MyApp.Spec -- no definition uses an implementation hole
    #assert_spec_axioms MyApp.Spec            -- only theorems that name a hole may be open

Verified-code audit (Stage 6), run in the implementation package:

    #audit_verified MyAppImpl.Core MyAppImpl.Proofs forbid_imports MyAppImpl.Shell MyAppImpl.Text MyAppImpl.Oracle

An **implementation hole** is a declaration whose doc comment contains `IMPLEMENTATION HOLE`.
`mil audit` does not run these commands on an implementation: it runs the same checks
(`AuditCore.lean`) in a process of its own that the implementation cannot influence.

Every gate has a negative test in `MakeItLeanTest/` (planted violations it must reject).
-/

open Lean Elab Command Meta

namespace MakeItLean

/-- Is `n`, or a name it is nested under, an instance? (Covers `deriving` helpers.) -/
def underInstance (env : Environment) : Name → Bool
  | .anonymous => false
  | n@(.str p _) | n@(.num p _) => isInstanceCore env n || underInstance env p

/-- Is `n` the auto-generated constructor of a structure? -/
def isStructureCtor (env : Environment) (n : Name) : Bool :=
  match env.find? n with
  | some (.ctorInfo ci) => isStructure env ci.induct
  | _ => false

/-- Declarations a human should see documented (not compiler-generated). -/
def isUserFacing (env : Environment) (n : Name) : Bool :=
  !n.isInternalDetail && !isAuxRecursor env n && !isNoConfusion env n && !isRecCore env n &&
  !underInstance env n && !isStructureCtor env n && !Meta.isMatcherCore env n &&
  !(`injEq).isSuffixOf n && !(`inj).isSuffixOf n && !(`sizeOf_spec).isSuffixOf n &&
  !(`ctorIdx).isSuffixOf n

/-- Constants defined in modules under `pfx`. -/
def constantsUnder (env : Environment) (pfx : Name) : List (Name × ConstantInfo) :=
  env.constants.toList.filter fun (n, _) =>
    match moduleOf env n with
    | some m => pfx.isPrefixOf m
    | none => false

/-- `#assert_english_docs Pfx`: every user-facing declaration under `Pfx` has an `English:` doc. -/
elab "#assert_english_docs " pfx:ident : command => do
  let env ← getEnv
  let mut missing := #[]
  for (n, _) in constantsUnder env pfx.getId do
    unless isUserFacing env n do continue
    let some _ ← findDeclarationRanges? n | continue
    let ok : Bool := match ← findDocString? env n with
      | some d => "English:".toList.isPrefixOf (d.toList.dropWhile Char.isWhitespace)
      | none => false
    unless ok do missing := missing.push n
  if missing.isEmpty then logInfo m!"English-doc gate: OK for modules under {pfx.getId}"
  else throwError m!"English-doc gate: {missing.size} declaration(s) lack an `English:` doc: \
    {(missing.qsort Name.lt).toList}"

/-- The implementation holes under `pfx`: declarations documented `IMPLEMENTATION HOLE`. -/
def holeNames (pfx : Name) : CommandElabM (Array Name) := do
  let env ← getEnv
  let mut hs := #[]
  for (n, _) in constantsUnder env pfx do
    if let some d ← findDocString? env n then
      if (d.splitOn "IMPLEMENTATION HOLE").length > 1 then hs := hs.push n
  return hs

/-- `#assert_holes_only_in_theorems Pfx`: no definition (including compiler-generated helpers)
uses an implementation hole. A definition that did would compile differently once the hole is
filled, and `lake comparator` would reject every solution. -/
elab "#assert_holes_only_in_theorems " pfx:ident : command => do
  let env ← getEnv
  let holes ← holeNames pfx.getId
  if holes.isEmpty then throwError "Hole gate: no implementation holes found under {pfx.getId}"
  let mut bad := #[]
  for (n, ci) in constantsUnder env pfx.getId do
    if holes.contains n then continue
    let .defnInfo d := ci | continue
    let used := d.value.getUsedConstants.filter holes.contains
    unless used.isEmpty do bad := bad.push (n, used)
  if bad.isEmpty then
    logInfo m!"Hole gate: OK ({holes.size} holes, used only in theorem statements)"
  else throwError m!"Hole gate: definitions use implementation holes: {(bad.qsort (fun a b => Name.lt a.1 b.1)).toList}"

/-- `#assert_spec_axioms Pfx`: theorems whose *statement* names a hole are the implementation's
obligations and may be open (`sorry`); every other theorem must be proven, and every definition
other than a hole must be complete, with only `propext`, `Quot.sound`, `Classical.choice`. -/
elab "#assert_spec_axioms " pfx:ident : command => do
  let env ← getEnv
  let holes ← holeNames pfx.getId
  let mut bad := #[]
  let mut obligations := #[]
  let mut n := 0
  for (nm, ci) in constantsUnder env pfx.getId do
    -- spec definitions (other than the holes) must be complete: a `sorry` in a precondition,
    -- postcondition or model would otherwise pass the gates and only fail at the comparator
    if ci matches .defnInfo _ && !holes.contains nm then
      for a in ← liftCoreM (collectAxioms nm) do
        unless standardAxioms.contains a do bad := bad.push s!"{nm} uses {a}"
      continue
    unless ci matches .thmInfo _ do continue
    if isUserFacing env nm then n := n + 1  -- report the app's own theorems, not generated lemmas
    let isObligation := ci.type.getUsedConstants.any holes.contains
    if isObligation then obligations := obligations.push nm
    let axs ← liftCoreM (collectAxioms nm)
    for a in axs do
      unless standardAxioms.contains a || (isObligation && a == ``sorryAx) do
        bad := bad.push s!"{nm} uses {a}"
  if bad.isEmpty then
    logInfo m!"Spec-axiom gate: OK ({n} theorems; {obligations.size} obligations open)"
  else throwError m!"Spec-axiom gate: {(bad.qsort (· < ·)).toList}"

syntax (name := assertContract) "#assert_contract " ident " (" ident* ")" " (" ident* ")" : command

/-- `#assert_contract Pfx (H…) (O…)`: the implementation holes under `Pfx` are
exactly `H…`, and the theorems whose statement names a hole (the obligations) are exactly `O…`.
`mil` runs this with the names in `mil.json`, so a theorem cannot dodge proof by mentioning a hole
while being left out of the list the comparator checks. It also says under which conditions each
obligation holds. -/
@[command_elab assertContract] def elabAssertContract : CommandElab := fun stx => do
  let pfx := stx[1].getId
  let declHoles := stx[3].getArgs.map (·.getId)
  let declObls := stx[6].getArgs.map (·.getId)
  let env ← getEnv
  let holes ← holeNames pfx
  let mut obls := #[]
  for (n, ci) in constantsUnder env pfx do
    if ci matches .thmInfo _ && ci.type.getUsedConstants.any holes.contains then obls := obls.push n
  let diff (a b : Array Name) := (a.filter (!b.contains ·)).qsort Name.lt |>.toList
  let mut bad := #[]
  for n in diff holes declHoles do bad := bad.push s!"hole {n} is not listed in mil.json"
  for n in diff declHoles holes do bad := bad.push s!"mil.json lists {n}, which is not an implementation hole"
  for n in diff obls declObls do bad := bad.push s!"theorem {n} names a hole but is not a listed obligation (the comparator would never check it)"
  for n in diff declObls obls do bad := bad.push s!"mil.json lists {n}, which is not a theorem naming a hole"
  -- a proof under a condition says nothing about the other inputs: whoever reads the verdict must see it
  if bad.isEmpty then for n in declObls do
    let some ci := env.find? n | continue
    let conditions ← liftTermElabM <| forallTelescope ci.type fun xs _ => do
      (← xs.filterM fun x => do isProp (← inferType x)).toList.mapM fun x => do
        let text := (← ppExpr (← inferType x)).pretty (width := 10000)
        return " ".intercalate ((text.splitOn "\n").map (·.trimAscii.toString))
    unless conditions.isEmpty do
      logInfo m!"NOTE: {n} is proven only where: {"; and ".intercalate conditions}"
  if bad.isEmpty then logInfo m!"Contract gate: OK ({holes.size} holes, {obls.size} obligations, matching mil.json)"
  else throwError m!"Contract gate FAILED:\n{"\n".intercalate bad.toList}"

/-- Log a check's verdict, or fail with its findings. -/
def report (r : Except (Array String) String) : CommandElabM Unit :=
  match r with
  | .ok m => logInfo m
  | .error es => throwError ("\n".intercalate es.toList)

/-- `#assert_trust_cites "TRUST.md" "appDir"`: every name in a code span of the trust manifest that
looks like a Lean name exists in the environment (as a full name or a namespace suffix), unless
it names a file in the app directory (`cli_test` for `tests/cli_test.sh`). A trust manifest that
cites a theorem that does not exist is claiming a proof nobody has. -/
elab "#assert_trust_cites " path:str dir:str : command => do
  report (← checkTrustCites (← getEnv) path.getString dir.getString)

syntax (name := auditVerified) "#audit_verified " (ident)+ " forbid_imports " (ident)+ : command

/-- `#audit_verified A B … forbid_imports S T …`: in modules under `A`, `B`, …, every theorem uses
only the three standard axioms; no declaration is `unsafe`, `opaque` (which is what `partial def`
compiles to), `@[implemented_by]` or `@[extern]`; and no such module imports a module under any of `S`, `T`, … (the trusted shell and the modules only it uses). -/
@[command_elab auditVerified] def elabAuditVerified : CommandElab := fun stx => do
  report (checkVerified (← getEnv) (stx[1].getArgs.map (·.getId)).toList (stx[3].getArgs.map (·.getId)).toList)

syntax (name := assertShellCalls) "#assert_shell_calls " ident " within " ident " (" ident* ")" : command

/-- `#assert_shell_calls main within Root (f g …)`: the trusted shell's entry point reaches every
listed verified function (for example the filled hole `CounterImpl.pick` and `LeanKV.Core.execPick`)
through code in modules under `Root`. Catches a shell that bypasses the verified core entirely;
it cannot show the shell uses the results correctly (that is what the CLI tests are for). -/
@[command_elab assertShellCalls] def elabAssertShellCalls : CommandElab := fun stx => do
  report (checkShellCalls (← getEnv) stx[1].getId stx[3].getId (stx[5].getArgs.map (·.getId)).toList)

syntax (name := assertNoUnproven) "#assert_no_unproven_theorems" : command

/-- `#assert_no_unproven_theorems`: every theorem in the environment outside the core library
(`Init`, `Std`, `Lean`, `Lake`) uses only the three standard axioms, and no other axiom is
declared. The obligations of a spec contract (theorems whose statement names an implementation
hole) may be open, but a theorem that *uses* one may not. `mil` runs this with the shell, and with
the oracle, imported: an unproven `@[csimp]` lemma there would swap the compiled code of a
function the shell or the oracle calls (the spec's `cstep`, the verified `pick`) for other code. -/
@[command_elab assertNoUnproven] def elabAssertNoUnproven : CommandElab := fun _ => do
  report (← checkNoUnproven (← getEnv))

/-- The inductive type at the head of `t`, and its constructors in declaration order (the order
of `ctorIdx`). -/
def ctorsOf (t : Expr) : MetaM (Name × List Name) := do
  let t ← whnf t
  let some n := t.getAppFn.constName? | throwError "not an inductive type: {t}"
  let some (.inductInfo i) := (← getEnv).find? n | throwError "not an inductive type: {n}"
  return (n, i.ctors)

/-- `CCmd.incr` for `Counter.Spec.CCmd.incr`: how `TRUST.md` names a constructor. -/
def ctorShort : Name → String
  | .str (.str _ t) c => s!"{t}.{c}"
  | n => n.toString

syntax (name := assertCoverage) "#assert_coverage " ident str str : command

/-- `#assert_coverage step "selftest.json" "TRUST.md"`: every constructor of the command type and
of the answer type of `step : σ → C → σ × A` (the frozen spec's `cstep`) was reached in the
self-test's differential test (the counts the generated oracle recorded in `selftest.json`), or is
named in `TRUST.md` (`CCmd.incr`) with the reason no test reaches it. -/
@[command_elab assertCoverage] def elabAssertCoverage : CommandElab := fun stx => do
  let step := stx[1].getId
  let jsonPath := (stx[2].isStrLit?).getD ""
  let trustPath := (stx[3].isStrLit?).getD ""
  let some ci := (← getEnv).find? step | throwError "Coverage gate: {step} not found"
  let (cmds, answers) ← liftTermElabM do
    forallTelescopeReducing ci.type fun xs body => do
      unless xs.size ≥ 2 do throwError "Coverage gate: {step} is not a step function `σ → C → σ × A`"
      let (_, cs) ← ctorsOf (← inferType xs[1]!)
      let body ← whnf body
      unless body.isAppOfArity ``Prod 2 do throwError "Coverage gate: {step} does not return a pair"
      let (_, as) ← ctorsOf body.appArg!
      return (cs, as)
  let j ← match Json.parse (← IO.FS.readFile jsonPath) with
    | .ok j => pure j
    | .error e => throwError "Coverage gate: {jsonPath}: {e}"
  let some cov := (j.getObjVal? "coverage").toOption
    | throwError "Coverage gate: {jsonPath} has no coverage (the self-test did not run with mil's generated oracle)"
  let trust ← IO.FS.readFile trustPath
  let count (kind : String) (i : Nat) : Nat :=
    ((cov.getObjVal? kind).toOption.bind fun o => (o.getObjValAs? Nat (toString i)).toOption).getD 0
  let mut bad : Array String := #[]
  let mut explained : Nat := 0
  for (kind, what, ctors) in [("commands", "command", cmds), ("answers", "answer", answers)] do
    for (c, i) in ctors.zipIdx do
      if count kind i > 0 then continue
      if (trust.splitOn (ctorShort c)).length > 1 then explained := explained + 1
      else bad := bad.push s!"never reached by the generator: {what} `{ctorShort c}`. Make tests/gen_commands.py reach it, or explain in TRUST.md why no test can"
  if bad.isEmpty then
    logInfo m!"Coverage gate: OK ({cmds.length} command and {answers.length} answer constructors; {explained} unreached, explained in TRUST.md)"
  else throwError m!"Coverage gate FAILED:\n{"\n".intercalate bad.toList}"

end MakeItLean
