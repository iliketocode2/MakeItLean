import Lake
open Lake DSL

/-! AppName's bridge: the program other software talks to, and the checker that tests it. Outside
`impl/`, so nothing here is proven: `mil audit` tests it with `mil`'s own `test.py`, and a person reviews it.
Of these files only `Main.lean`, `Check.lean` and `cases.py` are the app's. -/
package appnameBridge where
  packagesDir := "../.lake/packages"

require appnameImpl from "../impl"

lean_lib AppNameServe where
  roots := #[`Serve]

/-- The program to ship: it runs the proven functions. -/
@[default_target]
lean_exe bridge where
  root := `Main
  exeName := "appname-bridge"

/-- For tests only: it judges the bridge's answers by the frozen spec, without the implementation. -/
@[default_target]
lean_exe checker where
  root := `Check
  exeName := "appname-checker"
