import Lean

/-!
# Proofs that a recursive function's compiled code is the function

For a recursive `f`, Lean compiles a second constant, `f._unsafe_rec`: the recursion as written. The
kernel never sees that the two agree, and anyone can declare a constant of that name. This program
proves, for each recursive function of the implementation, `f = <the code of f._unsafe_rec, calling
f>` from the unfolding theorem Lean derives for `f`, and saves the theorems as a module `MilRec`.

**Nothing here is trusted.** It loads the implementation the ordinary way, so its initializers run
(`mil` runs it in a sandbox). The audit's clean process states each theorem itself, and the kernel
replays its proof (`checkSwaps` in `AuditCore.lean`). A proof that is missing or about something else fails the audit.
-/

open Lean Meta

/-- `args = [request.json, output file]`; the request is the clean process's. -/
unsafe def main (args : List String) : IO Unit := do
  let [req, out] := args | throw (IO.userError "usage: <request.json> <out.olean>")
  let j ← IO.ofExcept (Json.parse (← IO.FS.readFile req))
  let strs (k : String) : IO (List String) := IO.ofExcept (j.getObjValAs? (List String) k)
  let impl : System.FilePath := ← IO.ofExcept (j.getObjValAs? String "impl")
  searchPathRef.set ((System.FilePath.mk (← IO.ofExcept (j.getObjValAs? String "core"))) ::
    (← strs "path").map System.FilePath.mk ++ [impl])
  enableInitializersExecution
  let env ← importModules ((← strs "modules").map ({ module := ·.toName })).toArray {} (loadExts := true)
  let env := env.setMainModule `MilRec
  -- the oracle's modules are held to the rule for proven code, even those the shell shares
  let strict ← IO.ofExcept (j.getObjValAs? Bool "strict")
  let shells := (← if strict then pure [] else strs "shell").map String.toName
  let mut todo := #[]
  for i in [0:env.header.moduleNames.size] do
    let m := env.header.moduleNames[i]!
    if shells.any (·.isPrefixOf m) then continue
    if ← (modToFilePath impl m "olean").pathExists then
      for u in env.header.moduleData[i]!.constNames do
        if let .str f "_unsafe_rec" := u then
          if (env.find? f) matches some (.defnInfo _) then todo := todo.push (f, u)
  if todo.isEmpty then return
  let prove (f u : Name) : MetaM Unit := do
    let some v := (← getConstInfo u).value? (allowOpaque := true) | throwError "no code"
    let v := v.replace fun
      | .const (.str g "_unsafe_rec") us => some (.const g us)
      | _ => none
    let some t ← getConstUnfoldEqnFor? f | throwError "Lean derives no unfolding theorem for it"
    let some (α, _, _) := (← getConstInfo t).type.eq? | throwError "unexpected unfolding theorem"
    let ps := (← getConstInfo f).levelParams
    let l ← getLevel α
    let type := mkApp3 (.const ``Eq [l]) α (.const f (ps.map .param)) v
    addDecl (.thmDecl { name := `MilRec ++ f, levelParams := ps, type, value := .const t (ps.map .param) })
  let act : MetaM Unit := for (f, u) in todo do
    let before ← getEnv
    tryCatchRuntimeEx (withCurrHeartbeats (prove f u)) fun e => do
      setEnv before  -- a rejected declaration would stay behind as an axiom
      IO.eprintln s!"note: no proof that {f}'s compiled recursion is {f}: {((← e.toMessageData.toString).take 300).toString}"
  let ctx : Core.Context := { fileName := "MilRec", fileMap := default }
  let (_, s) ← (act.run').toIO ctx { env }
  writeModule s.env out
