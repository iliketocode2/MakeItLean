import Lake
open Lake DSL

/-! AppName: a fast program (spec package): the plain rule. `impl/` holds the fast design with its
proof, `native/` the C++, and `goal.json` says what fast means. -/
package appname

require makeitlean from "MIL_ROOT/lean"

@[default_target]
lean_lib AppNameSpec where
  roots := #[`AppName.Spec]
