import Lean.Data.Json

/-!
One request per line on standard input, one answer per line on standard output, both JSON:

    {"fn": "maxOf", "a": 3, "b": 5}   ->   {"ok": 5}
    {"fn": "maxOf", "a": 3}           ->   {"error": "..."}

Whole numbers have no size limit. A number with a decimal point is refused, never rounded.
-/

namespace Serve
open Lean

/-- A named field of a request. -/
def field {α : Type} [FromJson α] (request : Json) (name : String) : Except String α :=
  (request.getObjValAs? α name).mapError fun e => s!"field {name}: {e}"

/-- Answer every line until the input ends. -/
partial def serve (answer : Json → Except String Json) : IO Unit := do
  let input ← IO.getStdin
  let output ← IO.getStdout
  let rec loop : IO Unit := do
    let line ← input.getLine
    if line.isEmpty then return
    let reply := match Json.parse line >>= answer with
      | .ok v => Json.mkObj [("ok", v)]
      | .error e => Json.mkObj [("error", e)]
    output.putStrLn reply.compress
    output.flush
    loop
  loop

/-- The checker's answer to `{"request": …, "reply": …}`. `rule` reads a request and returns the test a
correct result passes, or an error when the bridge must refuse the request. -/
def check (rule : Json → Except String (Json → Except String Bool)) (j : Json) : Except String Json := do
  let reply ← j.getObjVal? "reply"
  match rule (← j.getObjVal? "request"), reply.getObjVal? "ok" with
  | .error _, .error _ => return true
  | .error e, .ok _ => throw s!"answered a request the spec does not allow ({e})"
  | .ok _, .error _ => throw "refused a request the spec allows"
  | .ok correct, .ok v => if ← correct v then return true else throw "the answer does not meet the spec"

end Serve
