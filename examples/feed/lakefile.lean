import Lake
open Lake DSL

/-! Feed: a pure-function app (spec package). No storage substrate and no shell: one function,
its precondition and postcondition, proven by the implementation. -/
package feed

require makeitlean from "../../lean"

@[default_target]
lean_lib FeedSpec where
  roots := #[`Feed.Spec]
