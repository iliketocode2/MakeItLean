import MODULE

/-! Written by `tools/native.py`: answers each line of arguments with the frozen definition. -/

namespace Mil

/-- How a value is written on a line. `read` refuses what is not a value of the type. -/
class Wire (α : Type) where
  read : String → Option α
  write : α → String

def small (n : Nat) (s : String) : Option Nat := s.toNat?.filter (· < n)

instance : Wire Nat := ⟨String.toNat?, toString⟩
instance : Wire Int := ⟨String.toInt?, toString⟩
instance : Wire Bool := ⟨fun s => (small 2 s).map (· == 1), fun b => if b then "1" else "0"⟩
instance : Wire UInt8 := ⟨fun s => (small (2 ^ 8) s).map UInt8.ofNat, fun n => toString n.toNat⟩
instance : Wire UInt16 := ⟨fun s => (small (2 ^ 16) s).map UInt16.ofNat, fun n => toString n.toNat⟩
instance : Wire UInt32 := ⟨fun s => (small (2 ^ 32) s).map UInt32.ofNat, fun n => toString n.toNat⟩
instance : Wire UInt64 := ⟨fun s => (small (2 ^ 64) s).map UInt64.ofNat, fun n => toString n.toNat⟩
instance : Wire Int64 := ⟨fun s => (s.toInt?.filter fun n => -(2 : Int) ^ 63 ≤ n && n < (2 : Int) ^ 63).map Int64.ofInt, fun n => toString n.toInt⟩
instance {n : Nat} : Wire (Fin n) := ⟨fun s => s.toNat?.bind fun k => if h : k < n then some ⟨k, h⟩ else none, fun k => toString k.val⟩
instance {n : Nat} : Wire (BitVec n) := ⟨fun s => (small (2 ^ n) s).map (BitVec.ofNat n), fun k => toString k.toNat⟩
instance {α : Type} [Wire α] : Wire (List α) where
  read s := if s == "[]" then some []
    else if s.startsWith "[" && s.endsWith "]" then (((s.drop 1).dropEnd 1).toString.splitOn ",").mapM Wire.read else none
  write l := "[" ++ ",".intercalate (l.map Wire.write) ++ "]"
instance {α : Type} [Wire α] : Wire (Array α) := ⟨fun s => (Wire.read s : Option (List α)).map List.toArray, fun a => Wire.write a.toList⟩
instance : Wire ByteArray := ⟨fun s => (Wire.read s : Option (List UInt8)).map fun l => ⟨l.toArray⟩, fun a => Wire.write a.data.toList⟩

/-- What a result is made of. A pair, or a pair of pairs, is one row of numbers, as it is for the C function.
There is none for a list in a pair: C++ could not say where it ends. -/
class Row (α : Type) where
  row : α → List String

instance : Row Nat := ⟨fun a => [Wire.write a]⟩
instance : Row Int := ⟨fun a => [Wire.write a]⟩
instance : Row Bool := ⟨fun a => [Wire.write a]⟩
instance : Row UInt8 := ⟨fun a => [Wire.write a]⟩
instance : Row UInt16 := ⟨fun a => [Wire.write a]⟩
instance : Row UInt32 := ⟨fun a => [Wire.write a]⟩
instance : Row UInt64 := ⟨fun a => [Wire.write a]⟩
instance : Row Int64 := ⟨fun a => [Wire.write a]⟩
instance {n : Nat} : Row (Fin n) := ⟨fun a => [Wire.write a]⟩
instance {n : Nat} : Row (BitVec n) := ⟨fun a => [Wire.write a]⟩
instance {α β : Type} [Row α] [Row β] : Row (α × β) := ⟨fun p => Row.row p.1 ++ Row.row p.2⟩

/-- Apply a function to the words of a line. -/
class Run (α : Type) where
  run : α → List String → Option String

instance (priority := low) {α : Type} [Wire α] : Run α := ⟨fun a ws => if ws.isEmpty then some (Wire.write a) else none⟩
instance {α β : Type} [Wire α] [Run β] : Run (α → β) where
  run f
    | w :: ws => (Wire.read w).bind fun a => Run.run (f a) ws
    | [] => none

instance {α β : Type} [Row α] [Row β] : Run (α × β) :=
  ⟨fun p ws => if ws.isEmpty then some ("[" ++ ",".intercalate (Row.row p) ++ "]") else none⟩
instance (priority := high) {α β γ : Type} [Run (α → β → γ)] : Run (α × β → γ) := ⟨fun f => Run.run fun a b => f (a, b)⟩

end Mil

def main (args : List String) : IO Unit := do
  let run := Mil.Run.run MATCHES
  let whenOk : Option (List String → Option String) := WHEN
  let out ← IO.FS.Handle.mk args[1]! .write
  for l in ← IO.FS.lines args[0]! do
    let ws := l.splitOn " "
    let ok := match whenOk with
      | some f => f ws == some "1"
      | none => true
    out.putStrLn (if ok then (run ws).getD "?" else "-")
