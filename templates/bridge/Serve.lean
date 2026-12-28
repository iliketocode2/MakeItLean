import Lean.Data.Json

/-!
One request per line on standard input, one answer per line on standard output, both JSON:

    {"fn": "maxOf", "a": 3, "b": 5, "id": 1}   ->   {"id": 1, "ok": 5}
    {"fn": "maxOf", "a": 3, "id": 2}           ->   {"error": "maxOf: missing field b", "id": 2}
    {"fn": "functions"}                        ->   {"ok": [["maxOf", ["a", "b"]]]}

The answer repeats the request's `id`, so that a caller can tell whose answer it is. Whole numbers have no
size limit. A field that is missing, not declared or of the wrong type is refused, never guessed.
-/

namespace Serve
open Lean

/-- A function's name, its fields (exactly these must be present), and what to do with a request. -/
abbrev Function (α : Type) := String × List String × (Json → Except String α)

/-- A named field of a request. -/
def field {α : Type} [FromJson α] (request : Json) (name : String) : Except String α :=
  (request.getObjValAs? α name).mapError fun e => s!"field {name}: {e}"

/-- Give a request to the function it names. -/
def dispatch {α : Type} (functions : List (Function α)) (request : Json) : Except String α := do
  let fn : String ← field request "fn"
  let some (_, fields, run) := functions.find? (·.1 == fn) | throw s!"unknown function {fn}"
  let given := (← request.getObj?).toList.map (·.1)
  for f in fields do unless given.contains f do throw s!"{fn}: missing field {f}"
  for f in given do unless ("fn" :: "id" :: fields).contains f do throw s!"{fn}: unknown field {f}"
  run request

/-- Answer every line until the input ends. -/
partial def serve (functions : List (Function Json)) : IO Unit := do
  let input ← IO.getStdin
  let output ← IO.getStdout
  let list : Function Json := ("functions", [], fun _ => return toJson (functions.map fun (n, fs, _) => (toJson #[toJson n, toJson fs])))
  let rec loop : IO Unit := do
    let line ← input.getLine
    if line.isEmpty then return
    let request := Json.parse line
    let id := match request >>= (·.getObjVal? "id") with
      | .ok i => [("id", i)]
      | .error _ => []
    let reply := match request >>= dispatch (list :: functions) with
      | .ok v => Json.mkObj (("ok", v) :: id)
      | .error e => Json.mkObj (("error", e) :: id)
    output.putStrLn reply.compress
    output.flush
    loop
  loop

/-- The checker: judges `{"fn": "check", "request": …, "reply": …}`. Each rule reads a request and returns the
test a correct result passes, or an error when the bridge must refuse the request. -/
def check (rules : List (Function (Json → Except String Bool))) : IO Unit :=
  serve [("check", ["request", "reply"], fun r => do
    let reply ← r.getObjVal? "reply"
    match dispatch rules (← r.getObjVal? "request"), reply.getObjVal? "ok" with
    | .error _, .error _ => return true
    | .error e, .ok _ => throw s!"answered a request the spec does not allow ({e})"
    | .ok _, .error _ => throw "refused a request the spec allows"
    | .ok correct, .ok v => if ← correct v then return true else throw "the answer does not meet the spec")]

end Serve
