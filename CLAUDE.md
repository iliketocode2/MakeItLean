# MakeItLean

A framework in which AI coding agents build **the most efficient program that is still right**: designed and proven in Lean 4 first, then written in C, C++ or Lean and tested against that design, then improved by measurement. This is the main purpose (decided 2026-12-28); the web server in `examples/feed/` is only an example. Correctness comes from **proof-licensed optimization**: a fast path is allowed when it is proven equal to a simple definition, or tested against it at a C boundary.

- The workflow: `docs/OPTIMIZE.md`. Tools: `tools/native.py` (C/C++ parts against the spec), `tools/bench.py` (`mil bench`, `mil improve`), `cli/Mil/Stage.lean` (the clean copy that `mil audit` works in).
- Plan and decisions: `docs/PLAN.md`. Research and sources: `docs/RESEARCH.md`. Read both before making design changes.
- Current status (2026-12-30): **framework 0.8.0 (fast programs: `mil init --fast`, `mil improve`, `docs/OPTIMIZE.md`); Phase 6 in progress (`docs/PHASE6.md`).** Done: W0 (mil generates the verified-code audit; spec dependencies locked; `tests/cheats/`), W1 (`mil selftest`, required spec critic, TRUST.md rules), W-U (versions, `mil doctor`/`check`/`upgrade`, `init --lib`, container, `docs/GUIDE.md`, `docs/GUARANTEES.md`), and the 2026-12-21 review's step 1 (generated model oracle, generator coverage, unproven-theorem gate), Lean v4.37.1, and W2 run 1 (a Claude red team found the re-signed lock in 14 minutes; closed by the lock id, `mil audit --lock <id>`; 17 cheats). Next: W2 run 2 against the gates past the lock; W3 (generality briefs, D4) waits on the user. Results so far: `docs/RESULTS.md` (VERINA at the ceiling, framework ≈6× cost, wins only on spec fidelity; Codex reached AUDIT PASSED through AGENTS.md without hooks). Earlier phases: `docs/PHASE2.md`–`PHASE5.md`. Framework pieces: `lean/` (gates, review, oracle loop), `cli/` (`mil`), `templates/` (app, pure, lib), `agents/AGENTS.md`, `knowledge/`, the LeanKV substrate (`examples/kvstore/`). Worked examples: `examples/feed/` (the fast web server), `examples/counter/`, `examples/ledger/` (frozen, legacy rules).
- **Building an app with the framework? Follow `agents/AGENTS.md`.**

## Environment
- Work happens in WSL Ubuntu-24.04 at `~/MakeItLean`. Native Windows Lean is blocked by Smart App Control.
- Lean `v4.37.1` via elan. Every Lean project pins it in `lean-toolchain` (bump procedure: `tools/bump_toolchain.py`, docs/GUIDE.md §6). Build with `lake build`.
- The lean-beam MCP server (`~/.elan/bin/lean-beam-mcp`) is registered at user scope. Pass the absolute project root as the workspace on each call.
- `lake comparator` needs `bubblewrap`, which is installed.

## Rules
- Specs follow the workflow stages in `docs/PLAN.md`. Once a spec is frozen (Stage 2 sign-off), never edit it. Spec changes go back to the user.
- Verified modules must not contain `sorry`, custom `axiom`s, `native_decide`, or unlisted `partial`/`unsafe`/`implemented_by`. Permitted axioms: `propext`, `Quot.sound`, `Classical.choice`.
- Every Lean spec definition and theorem carries a `/-- English: … -/` doc comment.
- Anti-cheating regression test: `tests/comparator-smoke/run.sh` must pass (5/5).
