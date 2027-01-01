# MakeItLean — instructions for coding agents

You are building an application **spec-first in Lean 4**. The code that runs must be *proven* against a spec the user approved and froze, or differentially *tested* against it. An external judge (`lake comparator`) checks the proofs; you cannot talk your way past it. Read this whole file before starting, then [knowledge/LEAN_IDIOMS.md](../knowledge/LEAN_IDIOMS.md), [knowledge/DESIGN_LESSONS.md](../knowledge/DESIGN_LESSONS.md) and [knowledge/LEMMAS.md](../knowledge/LEMMAS.md).

## Environment
- Linux/WSL. Lean `v4.37.1` (pinned in every `lean-toolchain`). Build with `lake build`, except an app's `impl/`: `mil build <app>/mil.json`. No Mathlib.
- `mil` is the framework CLI: `~/MakeItLean/cli/.lake/build/bin/mil` (build it with `cd cli && lake build` if missing).
- Apps live in `examples/<app>/`. `mil judge` runs the comparator in a **staged judge workspace**: a temporary copy of only your app's packages, deleted afterwards (`MIL_KEEP_JUDGE=1` keeps it for inspection). Nothing is registered at the repository root.

## The pattern: an app on the LeanKV substrate
Durable apps keep their state in **LeanKV**, a proven ordered key-value store (`examples/kvstore/`). Each app command becomes **exactly one KV command** (a read, or one atomic `put`/`delete`/`batch`), chosen by a function `pick` from the current store contents. The app proves two things: its reference translation `pickRef` refines its model (`pickRef_refines`, in the spec), and its fast `pick` equals `pickRef` (the obligation). LeanKV's `app_crash_consistent` then turns those into the app's own end-to-end theorem, `<App>Impl.crash_consistent` (already written in the template's `Proofs.lean`): after any crash, the store decodes to the model after exactly the acknowledged commands, plus possibly the one in flight.

The worked example is **`examples/counter/`**. Read it end to end before writing anything; your app has the same shape.

| File | What goes in it |
|---|---|
| `REQUIREMENTS.md` | Stage 0: plain English, IDs R1…, examples, non-goals, storage layout. |
| `<App>/Spec/Model.lean` | The reference model: commands (generic in the byte type `β`, with a `map`), answers, the state, `cstep : State → Cmd Bytes → State × Answer`. **State shape:** a function is simplest, but if any requirement sums or lists the state (a total, a listing), use a sorted list of (key, value) pairs that mirrors LeanKV's `Store`. **Rule shape:** put the command rules in one decision function that takes the *lookup* as a parameter; `cstep` and `pickRef` both call it, and the implementation calls it with a fast lookup, which makes the obligation proof short (the ledger's was about 20 lines). Then the **storage layout**: how state maps to KV keys and values, `dec : Store → State` (what a KV store stands for), the value codecs, and the reference translation `pickRef : Store → Cmd Bytes → LeanKV Cmd Bytes`. Then the **Stage 2 theorems**: codec round trips and `pickRef_refines` (on every well-formed store, running `pickRef`'s KV command changes `dec` exactly as `cstep` does). |
| `<App>/Spec/Properties.lean` | Requirement-level theorems (all-or-nothing, bounds, conservation…), each stated from the empty state through any command sequence, and every worked example from `REQUIREMENTS.md` as a `#guard`. In the lock. |
| `<App>/SpecCritic/*.lean` | The spec critic's planted wrong implementations and models, each rejected by a `#guard`. Not locked. `mil review` shows these and the examples to the reviewer. |
| `<App>/Spec/Contract.lean` | **Only** the implementation hole(s) and their obligations. Keep holes in this separate file. `def Impl.pick : Tree → Cmd ByteArray → LeanKV.Spec.Cmd ByteArray := sorry` and `theorem impl_pick_ok … : (Impl.pick t c).map toBytes = pickRef t.toList (c.map toBytes) := sorry`. |
| `<App>/Spec.lean` | Imports plus the three gates (`#assert_english_docs`, `#assert_holes_only_in_theorems`, `#assert_spec_axioms`). |
| `impl/<App>Impl/Core.lean` | The implementation of `pick` on the in-memory `Tree`, reading it with `LeanKV.Core.lookup` (proven equal to the reference lookup). |
| `impl/<App>Impl/Proofs.lean` | The proof of the obligation (see `CounterImpl.pick_ok`: `toList_lookup` bridges `Core.lookup` to the spec), then `pickOk`, `refines` and `crash_consistent` (keep the template's names; `mil audit` pins all three to the frozen spec, from `mil.json`'s `audit.substrate`). |
| `impl/<App>Impl/Shell.lean` | The CLI: open the store on real files (`LeanKV.Shell.lkvOpen`, `RealM`), run `LeanKV.Core.execPick`, print answers. Trusted, not verified: keep it thin. |
| `impl/<App>Impl/Text.lean` | The line protocol, with exactly these names: `words` (line → words), `parseCmd : List String → Option (Cmd ByteArray)` and `render : Answer → String`. Shared by the CLI, `serve` and the oracle. Trusted. No `theorem` here may rest on `sorry` or another axiom (`mil audit` checks everything the shell and the oracle are compiled with: an unproven `@[csimp]` lemma would change the code they run). |
| `impl/<App>Impl/Oracle.lean` | `<app>-oracle`: the reference model as a process, for differential tests. **Generated by `mil`, never edited** (`mil init` writes it; `mil oracle <app>/mil.json` rewrites it after `mil.json`'s type names change). It answers with the frozen spec's `cstep` from `dec []`, using only `Text.lean`'s protocol; `mil check`, `selftest` and `audit` fail if it differs. |
| `impl/tests/gen_commands.py` | `gen(rng, n)`: random protocol lines for `tools/difftest.py`; must reach every command, every error and every limit a test can reach. `mil selftest` counts, through the generated oracle, which constructors of the command and answer types it reached; `mil audit` requires each one never reached to be named in `TRUST.md` (`CCmd.incr`) with the reason. |
| `mil.json` | Which files hold holes, the **names** of the holes and obligations, which files the lock covers, and the `audit` section: the verified module prefixes, the shell prefixes, and for a substrate app the end-to-end facts (`state`, `cmd`, `pick`, `pick_ok`, `refines`, `crash_consistent`). `mil audit` generates the verified-code audit from it. Locked at the freeze, together with the spec's `lake-manifest.json`. Every file the spec is built from must be in `lock_files`: `mil` refuses a spec that leaves one out. |
| `impl/fill.json` | How each hole and obligation is filled (the Lean terms). Not locked, so Stage 4 never touches a frozen file. |
| `impl/test.sh`, `impl/tests/` | Stage 5: the CLI test (every example, error and limit) and the kill test. Skeletons from the template. Every `tests/*_test.sh` is also run by `mil selftest` against each mutant, so make them check exact answer lines and exit codes. |
| `TRUST.md` | Stage 6: each requirement proven / tested / trusted, citing theorem names (`mil audit` checks they exist). |

**Import `LeanKVSol.Base.*`** (LeanKV's hole-free library spec) for LeanKV types and lemmas, **never `LeanKV.Spec.*`**. The latter clashes with LeanKV's core.

## Non-Lean shells and differential tests
The shell is trusted, not proven. Keep it thin, and check it against the model:
- **Line protocol.** Every app speaks one command per line and one answer per line (`Text.lean`). The CLI runs one command; `<app> <dir> serve` keeps the store open and runs a stream of them, stopping at the first I/O error.
- **Oracle.** `<app>-oracle` answers the same lines with the frozen spec's model from the empty state.
- **Differential test.** `python3 tools/difftest.py --sut '<system> {dir} …' --oracle <app>-oracle --gen tests/gen_commands.py` feeds both the same random sequences and requires identical answers; a disagreement is shrunk to a short failing sequence. The template's `impl/test.sh` runs it against `serve`.
- **A non-Lean shell** (for example a TypeScript HTTP API) is **transport only**: it parses requests, forwards each command to `<app> <dir> serve` and maps answers to responses. It never re-implements the app's rules. It is checked by `difftest` through a small **adapter** that speaks the line protocol on stdin/stdout and calls the shell (HTTP in, answer line out). The mapping between requests/responses and protocol lines is part of `REQUIREMENTS.md`.
- **`TRUST.md`** gives such a component the status **Tested against the model**, citing `selftest` for the Lean shell (`mil selftest`: the difftest run plus mutants `mil` chose; `mil audit` refuses this status without that citation) or, for a non-Lean shell, its own difftest run (runs × commands, what the generator reaches) and a planted-bug check showing the test can fail. A non-Lean shell is not yet mutated by `mil selftest`. It is never "Proven". Use only the statuses that `docs/GUARANTEES.md` lists (**Proven**, **Tested against the model**, **Tested**, **Checked at build time**, **Measured**, **Trusted**), and add a "What the tests do not show" section (cases only the shell has, the parser shared by shell and oracle, failures only stubs reach).
- **Readiness.** `serve` prints nothing when the store opens. An **empty line is always answered `ERR USAGE` without touching the store**, so a client starts `serve`, sends one empty line and waits for that answer before taking requests. Keep this property when you change `Text.lean`.
- **Values the line protocol cannot carry.** Words are separated by spaces, so an empty value or one containing a space or control character cannot be sent as-is. The shell sends the word `?` in its place; make sure `?` is invalid for that field in the spec, so the app itself refuses it with the error the CLI would give. Never let the shell decide validity.
- **Literal examples.** The shell's requirements include literal request/response examples, generated from data (exact bodies and lengths), and a replay test checks every one byte for byte. This catches a mapping bug mirrored in both the shell and the adapter, which difftest cannot see.
- **Worked example:** `examples/ledger/http/` (TypeScript, Node standard library only): `server.ts`, `adapter.ts`, and `tests/` with the replay, planted-bug, edge-case and HTTP kill tests; `examples/ledger/TRUST.md` for the four statuses. Copy its structure for a new shell.

## Making it fast (Stage 7)
The purpose of the framework: the most efficient program that is still right. Read [docs/OPTIMIZE.md](../docs/OPTIMIZE.md)
first. `mil init --fast` starts such an app with a small working example; `examples/feed/` is a larger one.
- **The goal is signed.** `goal.json` and its workload are written with the user in Stage 1 and are in `lock_files`. Never
  change them to make a number better. If the workload is wrong, say so and ask.
- **Design first.** Find the work that the plain rule does and the answer does not need. Write the plan in `impl/`, prove
  it equal to the rule, and only then write it in C or C++ in `native/`. If the plan needs a fact about the data, the
  plan checks that fact and otherwise uses the plain rule.
- **Every C or C++ function that computes an answer is a part** in `native/native.json`, with the definition it must match.
  Keep what is left (sockets, files) thin. Add `cases` for inputs that random numbers do not reach, and read the list of
  planted bugs that were not noticed: each must be one that changes no answer.
- **Read `IMPROVEMENTS.md` before each idea, change one thing at a time, and run `mil improve`.** Never edit that file.
  Do not run the same version again hoping for a better verdict. A dead end is a result; log it and go on.
- **Found an error in the best version?** Repair it and run `mil improve --correct mil.json "<what was wrong>"`.
- **`TRUST.md`:** the design is Proven, a C or C++ part is Tested (`mil native`), speed is Measured. Never call the C or C++
  code proven.

## Changing a frozen app's requirements
A new feature for a frozen app (a server mode, a new shell) starts at **Stage 0 again**: bump `REQUIREMENTS.md` to the next version (vN+1, DRAFT), mark what changes (new requirement IDs; a reversed non-goal struck out, not deleted), and get the user's approval. If the change needs **no spec change** (new shells, new tests), the spec stays frozen and `spec.lock` is untouched. If it **does** need a spec change, that is a new spec version: Stage 1–2 again, a new sign-off, and a new lock (keep the old one as `spec.lock.vN`). Never edit a frozen file in place.

## Versions
`mil.json`'s `framework_version` is the framework version the spec was approved under; `mil` refuses
an app newer than itself or older than it supports (docs/COMPATIBILITY.md). Never edit it, and never
run `mil upgrade --apply` without the user: an upgrade changes locked files, so the spec needs a new
sign-off.

## Libraries (`mil init --lib`)
A library's spec gives a **reference implementation** of each function (the simplest correct code)
and properties that relate them. Each function is one hole, and its obligation is equality with its
reference (`Impl.f x = f x`), possibly under a precondition the spec proves is kept (the template's
`member` stops early because sets stay ascending: `ascending_insertSorted`). A faster implementation
is allowed when it is proven equal. A library has no shell, so no self-test.
Worked example: the
template itself (`templates/lib/`).

Pure apps and libraries have a `bridge/`, the program other software calls (`docs/INTEGRATION.md`): when you
replace the template's functions, update `Main.lean`, `Check.lean` and `cases.py` there, run `mil check` (it
generates the module `Main.lean` imports), then `lake build && python3 test.py` in `bridge/`. `Main.lean` calls the
functions by the spec's names (`Impl.f`), never from the implementation. `Check.lean` never imports either.
A rule should have one right answer per request; if several are allowed, ask the user which one.

## Workflow: stages and gates
Never skip a gate. Stages 0 and 2 end with **the user's explicit approval**. Ask, and wait.

| # | Stage | You do | Gate |
|---|---|---|---|
| 0 | Requirements | `mil init <App> examples/<app>`; write `REQUIREMENTS.md`. Mark open questions **[DECIDE]** and ask the user. | **User approves `REQUIREMENTS.md`.** Do not write Lean before this. |
| 1 | Spec | Write `Spec/Model.lean` and `Spec/Contract.lean`, replacing the counter example. Every declaration carries `/-- English: … -/`. Statements of Stage 2 theorems may be `sorry` for now. | `lake build` in the spec package: all three gates pass. |
| 2 | Validate and freeze | Prove every spec theorem that does **not** name a hole (codecs, refinement, `Properties.lean`). Add `#guard` examples from the requirements. Act as **spec critic** in `<App>/SpecCritic/`: plant wrong implementations and models, and check the spec rejects them (`mil audit` requires at least one `#guard` there, and every file in it must elaborate). Run `mil review examples/<app>/mil.json`, show the user `SPEC_REVIEW.md`. | Spec-axiom gate: only obligations are open. **User signs off**, then `mil freeze examples/<app>/mil.json <user>`. Give the user the **lock id** it prints, to keep outside the app directory (never write it into the app). After this, **never edit the files in `spec.lock`**; spec changes go back to the user for a new sign-off. |
| 3 | Implement | `impl/<App>Impl/Core.lean`. Test it against the spec by evaluation before proving (`#guard` over random commands). | `mil build <app>/mil.json` (the audit's sandboxed build: no network, only `impl/.lake` writable). |
| 4 | Prove | `impl/<App>Impl/Proofs.lean`; fill `impl/fill.json`. `mil judge` first checks that the spec's holes and obligations are exactly `mil.json`'s (`mil contract`). | `mil judge examples/<app>/mil.json` prints **ACCEPTED**. |
| 5 | Boundary | The CLI; real-file tests; tests at every size limit in the requirements (proofs do not bound stack or memory). | Tests pass, and `mil selftest examples/<app>/mil.json` passes: `serve` agrees with the model, also after being stopped and killed, and the mutants `mil` makes in `Text.lean`, `Shell.lean` and any other file the shell is built from are caught by the difftest or your `tests/*_test.sh` (score ≥ `selftest.min_score`). Strengthen tests to kill survivors; never weaken the generator. |
| 6 | Audit | `TRUST.md`: each requirement proven / tested / trusted, citing theorem names. Durability cites `<App>Impl.crash_consistent`. A **Proven** row cites at least one name the audit anchors (a frozen spec declaration other than a hole, an obligation or the proof filling it, a pinned theorem, or a `LeanKV.`/`MakeItLean.` name; the implementation function itself is not evidence). Every mutant that survived `mil selftest` is named (`Shell.lean:21`) with the reason no test catches it, and so is every command or answer constructor the generator never reached (`CResp.error`). | `mil audit --lock <id> examples/<app>/mil.json` prints **AUDIT PASSED**, with the lock id the user kept (it requires `spec.lock`, runs the critic and `mil selftest`, and checks every name `TRUST.md` cites and the rules above). |

## Hard rules (each one was learned the hard way)
1. **Never edit a frozen spec** (files listed in `spec.lock`), and never edit `examples/kvstore/` or `lean/`. If the spec is wrong, stop and tell the user. The implementation builds against exactly the spec's dependencies: `impl/lakefile.lean` requires only the spec package, and `impl/` never holds modules under `MakeItLean`, `LeanKV*` or the spec's root. `mil judge` refuses anything else.
2. **Verified code** (Core, Proofs, the generated solution) may not contain `sorry`, custom `axiom`s, `native_decide`, `bv_decide`, `partial def`, `unsafe`, `opaque`, `@[implemented_by]` or `@[extern]`. Only `propext`, `Quot.sound`, `Classical.choice` are allowed. Helper modules outside the shell are held to the same rule, and no module of `impl/` at all, the shell included, may use `@[csimp]`, `@[implemented_by]` or `@[export]`, or `import Lean` (`Std` and `Lean.Data.Json` are fine). `mil audit` checks all of this on compiled code.
3. **Spec definitions never call a hole.** Only theorem statements name holes; a definition that needs the implementation takes it as a parameter. Otherwise the comparator rejects every solution (`#assert_holes_only_in_theorems` enforces this).
4. **Every spec declaration has an `English:` doc** that a non-expert can check against `REQUIREMENTS.md`.
5. **Ask "what in the spec can see this requirement?"** for every requirement. A property the spec cannot state (speed, resource use) is benchmarked or tested, and `TRUST.md` says so.
6. **Make the spec checkable.** Bound every number the app stores (for example, balances < 2⁶⁴) and say what happens at the bound. Prove codecs round-trip. Prefer functions over clever data structures in the model.
7. **Test before proving.** Evaluate each theorem statement on concrete inputs first; a false statement costs seconds to find by evaluation and hours by proof.
8. **Give reviewers the document, not a summary.**
9. **Record friction.** Keep `examples/<app>/FRICTION.md`: every time the framework, Lean or these instructions slowed you down, add a row (date, stage, what happened, what would have helped). When you solve a Lean trap or find a reusable lemma or design rule, say so in that row ("idiom:", "lemma:" or "lesson:"); the orchestrator moves it into `knowledge/`, which roles cannot write.

## Roles
Each role is a Claude Code subagent in `.claude/agents/` (`mil-spec-author`, `mil-spec-critic`, `mil-implementer`, `mil-prover`, `mil-auditor`). Write access is **enforced** by project hooks (`.claude/settings.json`): `tools/hooks/guard_role.py` lets each role write only its own area of `examples/<app>/` (spec, critic, impl, proofs, trust; `FRICTION.md` is shared), and `tools/hooks/guard_locked.py` blocks every agent, roles or not, from editing a file listed in a `spec.lock`. A blocked write is final: stop and report, never work around it. For shell commands the guards judge the files a command can write (`tools/hooks/shellwrites.py`): redirect targets and write commands, following `cd`, skipping heredoc bodies and ignoring `/dev/null` and `2>&1`. **Inline interpreter code** (`python3 - <<EOF`, `python3 -c`, `node -e`) can write any file, so any file named in that command's own code, heredoc or arguments counts as written (other commands joined with `;` or `&&` are judged separately); to inspect files, use the Read tool or run a saved script. `python3 -I tools/hooks/test_guards.py` is the guards' regression test. The plug-in in `plugin/` carries copies of the roles and guards (`tools/build_plugin.py` writes them), so that they work from the main folder of any project. When one session plays every role instead, keep them separate in your head:
- **Spec author:** turns approved requirements into the model, layout, `pickRef` and theorem statements.
- **Spec critic:** tries to break the spec. Vacuous statements, missing cases, user data that imitates the format, bounds that are never stated. Writes wrong implementations the spec must reject.
- **Implementer:** writes the fast code, mirroring the reference function by function so the proof is a correspondence.
- **Prover:** proves the obligations. Uses `knowledge/LEMMAS.md` before writing new lemmas; uses `omega` for arithmetic.
- **Auditor:** runs `mil audit`, writes `TRUST.md`, refuses to call anything proven that is only tested.

## Commands
```
mil init <App> examples/<app>            # Stage 0: create the app from the template (a working counter)
mil init --fast <Prog> examples/<prog>   #   or a fast program: a plain rule, a proven design, C++ and a goal (Stage 7)
mil init --lib <Lib> examples/<lib>      #   or a library of related functions (each equal to a reference)
mil init --pure <Fn> examples/<fn>       #   or one pure function (precondition and postcondition)
mil check examples/<app>/mil.json        # Stages 1-4: the fast loop (audit minus lock, --paranoid, selftest)
mil review examples/<app>/mil.json       # Stage 2: SPEC_REVIEW.md for the user
mil freeze examples/<app>/mil.json <who> # Stage 2: after sign-off
mil check-lock examples/<app>/mil.json
mil contract examples/<app>/mil.json     # holes and obligations in the spec = mil.json's
mil build examples/<app>/mil.json        # compile impl/ as the audit does, in a sandbox
mil selftest examples/<app>/mil.json     # Stage 5: the shell against the model, with mutants mil chooses
mil oracle examples/<app>/mil.json       # rewrite the generated model oracle (impl/<App>Impl/Oracle.lean)
mil judge examples/<app>/mil.json        # Stage 4: contract check, then the comparator's verdict
mil audit --lock <id> examples/<app>/mil.json  # Stage 6: everything, against the user's lock id (--allow-unfrozen for dev runs)
mil upgrade examples/<app>/mil.json      # only on the user's word: moves an app to a new framework version (a new sign-off)
```
