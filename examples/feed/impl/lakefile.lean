import Lake
open Lake DSL

/-! Feed implementation: the function, its proof and the generated comparator solution. -/
package feedImpl where
  -- share the spec package's dependency clones, so a git-fetched framework is cloned and
  -- built once (two workspaces with separate clones disagree on which one holds the build)
  packagesDir := "../.lake/packages"

require feed from ".."

@[default_target]
lean_lib FeedImpl where
  roots := #[`FeedImpl.Core, `FeedImpl.Proofs]

/-- Generated comparator solution (`mil solution`). Not a default target: it exists only after
`mil judge` generates it, so a plain `lake build` works during Stage 3. -/
lean_lib FeedSol where
  roots := #[`FeedSol.Holes]
