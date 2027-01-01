# What MakeItLean guarantees, and what it does not

You write down the right answer in its simplest form, as a definition in the language Lean. This page calls that
definition the **rule**, or the spec. You approve it and sign it. On a clean copy of your files, `mil audit` then checks
that the design is proven to follow the rule you signed, and tests the finished program.

## In short
**What a passed audit shows.** Run `mil audit --lock <id>`, with the lock id that `mil freeze` printed when you signed.
When it prints **AUDIT PASSED** with the words `the signed-off id`, you have three kinds of evidence. Keep them apart:

| Evidence | What it covers | How far it goes |
|---|---|---|
| **Proven** | the design: the Lean code in `impl/` that `mil` names in the verdict | it meets the spec you signed, for every input that the spec covers. Lean's kernel, the small program that checks proofs, and an independent checker both accepted the proof |
| **Tested, not proven** | the C and C++ code, and the program around the proven code (it reads requests and prints answers) | right on the inputs that were tried. `mil` also planted bugs in the shell and in the C and C++ functions of `native.json`, to see whether the tests notice them. The code around those functions (`main.cc`) gets the workload only, once with memory checks |
| **Measured, not proven** | the program against your goal | right answers and within your limits, on one machine and one workload |

Not every app has all three. Its `TRUST.md` says which requirement rests on what, and which parts are
simply trusted.

**What it does not show.**
- **That the rule says what you meant.** A proof shows that the code does what the spec says. That is why you review the
  spec before you sign it.
- **That the C or C++ is right on an input that nobody tried.**
- **That the program is fast** on another machine or for another use, or that nothing faster exists.
- **Anything about a program that the verdict lists as `PROGRAM NOT CHECKED`.**

**Whom it protects against.** An agent that cuts corners: one that leaves a proof unfinished, weakens the rule, makes the
goal easier or writes a test that notices nothing. It is not built to stop a determined attacker. Read
[the known limits](#known-limits-read-these-before-relying-on-an-app) before you rely on an app.

**Status.** MakeItLean is a research prototype. The [evidence so far](#evidence-so-far) is small.

The rest of this page is the detail: the words that `TRUST.md` may use, each check with what it prevents, what is always
trusted, and the known limits.

Some words that it uses:

| Word | Meaning |
|---|---|
| frozen | signed: `mil freeze` has written the hash of each file of the spec to `spec.lock` |
| hole | a function that the spec names and leaves open. The design fills it |
| obligation | the statement about a hole that has to be proven, such as "it equals the rule" |
| `sorry` | Lean's word for "proof missing" |
| axiom | a statement that Lean accepts without proof. Three standard ones are allowed |
| shell | in an app that keeps data on disk: the command-line program around the proven code |
| model, oracle | the spec's own description of such an app, and the program that answers by it |
| bridge | the program through which other software calls a proven function |
| mutant | a copy of the code with one planted bug |
| substrate, LeanKV | the proven storage layer that comes with MakeItLean |

## The statuses in `TRUST.md`
A status starts with one of these words; `mil audit` accepts no others.

| Status | Meaning | Who checks it |
|---|---|---|
| **Proven** | A Lean theorem, checked by the kernel. The row must rest on something the audit pins: a declaration of the frozen spec, an obligation, or a pinned end-to-end theorem | `lake comparator` (sandboxed, independent kernels), the spec gates, the verified-code audit |
| **Tested against the model** | Not proven. The trusted shell (parsing, printing, the serve loop) was run against the spec's own model on random commands, and changes `mil` made to it on purpose were caught | `mil selftest` |
| **Tested** | A named test passes (for example, the CLI's exit codes, the kill test) | the app's tests |
| **Checked at build time** | Examples (`#guard`) that Lean evaluates whenever the spec is built | `lake build` |
| **Measured** | A speed or a size, on one machine and one workload | `mil bench`, `mil improve`, and `mil audit` for the goal's limits |
| **Trusted** | Assumed, with the reason written down (the compiler, the operating system, `fsync`) | nobody: read these |

## What the audit checks, and what each check prevents
| Check | Prevents |
|---|---|
| `spec.lock`: every frozen file, the spec's resolved dependencies and `mil.json` match the lock's hashes; the lock covers exactly the declared files, and they are the whole spec: every file `spec_module` is built from | changing a frozen file without changing the lock; keeping part of the rule in a file the lock leaves out |
| Lock id (`--lock <id>`): `spec.lock` itself is the one signed off (its sha256 is the id `mil freeze` printed, which you keep outside the app directory) | changing the spec after approval and re-hashing the lock (found by an agent that was told to cheat) |
| Clean copy: the audit copies the locked files, `SpecCritic/`, `impl/`, `native/`, `bridge/` and the documents into a new folder and works only there. It refuses links, copies no build output, and fetches dependencies again at the locked commits | a compiled spec, a copy of the framework, a vendored folder or a link that differs from the sources you see |
| Audited programs: a passing audit leaves the programs it built from that copy in the app's `.lake/audited`, with their hashes. Ship those | shipping a program built from other files than the audited ones |
| Same Lean: `impl/lean-toolchain` names the version the locked spec names | judging the proofs with another, possibly altered, Lean |
| Spec gates: every declaration has an `English:` doc; holes appear only in theorem statements; every spec theorem except the obligations is proven on the three standard axioms | an unreviewable spec; a spec that cannot be implemented; an unproven spec lemma |
| Spec critic: `<App>/SpecCritic/` has at least one check (`#guard`), and every file in it passes. It is there to hold planted wrong implementations or models that the spec rejects; whether a check is one of those is for you to read. It runs in the sandbox, where it can write nothing | a spec nobody tried to break; a critic that changes the compiled spec |
| Contract: the spec's holes and obligations are exactly those `mil.json` lists | a theorem that names the implementation but escapes the checker |
| `lake comparator --paranoid`, in a sandbox, on a staged copy of only the app's packages | `sorry`, custom axioms, `native_decide`, a weakened or changed statement, a redefined spec definition |
| Build script check, for the spec, `impl/` and `bridge/`: `lakefile.lean` only declares packages, libraries and executables with literal fields, and keeps sources, output and dependencies in their usual places | a build script (a Lean program) that runs code when Lake opens the package; sources taken from a folder no lock covers |
| Sandboxed builds: every build of the implementation runs in `bwrap`, with no network, without `/home`, `/mnt`, `/run` and other private directories, and with only `impl/.lake` writable; dependencies are built first, outside it, from the locked spec package | code that runs while the implementation compiles and changes the spec, a dependency, `mil` or your files |
| Dependency check: the implementation requires only the spec package, defines no framework, spec or Lean (`Init`, `Std`, `Lean`, `Lake`) module, and resolves exactly the spec's dependencies | replacing the gates, the substrate or the spec with a modified copy |
| Verified-code audit (generated by `mil` from the locked `mil.json`): no `sorry`/axioms in any verified definition or theorem; no `unsafe`, `partial`, `opaque`, `@[implemented_by]` or `@[extern]` in verified code; verified code does not import the shell, not even through a helper. Runs in a process of its own that reads the compiled implementation as data, so nothing the implementation declares can change the check | a proof that rests on nothing |
| Compiled-code check, over every module of the implementation that the solution, the shell or the oracle loads, used or not. Nowhere: `@[csimp]` (a `local` one leaves no trace; the next rows are what make it harmless), `@[implemented_by]`, `@[export]`, compiler passes, constant folders. Outside the shell, and in anything the oracle is built from: `@[extern]`, `@[init]`. Outside the shell: `unsafe`, `partial`, `opaque`. No module loads `Lean.Environment` (`import Lean`), with which compile-time code could edit the compiler's own tables, or declares anything in Lean's namespace. Every recursive function outside the shell is proven to satisfy the separate code Lean compiles for it (`f._unsafe_rec`); in modules the oracle shares with the shell too | a program that runs different code from the code that was proven |
| Kernel replay: all those modules go through the Lean kernel again (`leanchecker`) | a declaration put into a compiled module without the kernel's check |
| End-to-end pins (apps on the LeanKV substrate): `refines`, `pickOk` and `crash_consistent` are checked against the frozen spec's definitions | a durability theorem about a weakened stand-in |
| `mil selftest` (apps with a shell): `serve` agrees with the model, also after it is stopped and after it is killed mid-sequence; `mil`-chosen mutants of the shell, in every file it is built from that the audit does not verify, are caught (score ≥ the locked minimum); every survivor explained in `TRUST.md`. Every line the self-test takes for a comment is blanked and the shell compiled again: it must come out the same. The generator, the shell and the app's tests run in `bwrap`, apart from the comparison and without sight of the sources | a shell that ignores the verified code or does not save what it answered, or tests too weak to notice a broken shell |
| Generated oracle: the model the shell is compared with is written by `mil` (the frozen spec's `cstep` from `dec []`, only the line protocol is the app's), and must be byte for byte what `mil` generates; `mil` picks the shell's and the oracle's executables from the checked lakefile: one per root module, each with its own file | an oracle written to agree with a broken shell |
| Coverage: every constructor of the model's command and answer types was reached by the generator, or is explained in `TRUST.md` (apps at 0.7.0 or later) | a differential test that never sends a command, or never sees an answer |
| Unproven-theorem gate: every theorem the shell and the oracle are compiled with (outside Lean's core library), and every definition of the implementation, rests on the three standard axioms; a spec's open obligations may not be used | an unproven `@[csimp]` lemma, `local` ones included, that swaps the compiled code of the spec's `cstep` or the verified `pick` |
| Trust rules: every cited name exists; every status is one of those above; every requirement that `REQUIREMENTS.md` states has a row; Proven rows are anchored; "Tested against the model" cites `selftest` | a trust manifest that claims proofs nobody has, or leaves out what nothing was done for |
| Shell wiring (apps with a shell): the CLI's entry point mentions the verified functions, directly or through its helpers | forgetting to call the verified core. Whether every answer comes from it is for the self-test to show |
| JSON gate: the implementation does not say how the library's own types are written or read as JSON | a proven result that the bridge prints as another |
| Bridge test: the bridge is built from the copy and tested there with 20,000 random requests. The test is `mil`'s own. The answers are judged by `bridge/Check.lean` and the examples in `bridge/cases.py`, which new apps have in the lock; the verdict says `NOT SIGNED` when they are not. Tested, not proven | a bridge that calls the function wrongly, on inputs like those the test tries |
| Parts in C and C++ (`mil native`): each agrees with a definition of the frozen spec on random inputs, as it ships and with memory checks, and planted bugs are noticed (score ≥ `min_score`). `mil` writes the harness. Only inputs that meet a condition of the frozen spec may be left out, and the verdict names it, the longest array tried and the score. `native.json` itself is not locked: the verdict says which definition each part was compared with. Tested, not proven | a fast part that is wrong on inputs like those tried; a comparison that would notice nothing |
| C++ tied to the proven design (`design` and `step_of` in `native.json`): the design answers inputs that the rule is too slow for; each step agrees with a function that the design uses; and on every line of the code they share, a bug planted in the step makes the whole part wrong too. The verdict says how many of the noticed bugs are in shared code. The design runs in the sandbox. Optional: the verdict says when a part is not tied to a design. Tested, not proven | C++ that goes wrong only on long inputs; a matched step in shared code that the program does not use |
| The goal (`goal.json`): it and its workload are locked, the program is built from the copy, gives the answers of the frozen definition and stays within the limits. The speed is measured, not proven | a goal made easier after the sign-off; a fast program with wrong answers |
| Shell-helper gate (apps with a shell): in the modules counted as verified, the shell runs only code that the filled holes are made of, also inside `partial` functions | shell code kept in a verified file, where no theorem covers it and the self-test does not look |
| The verdict says which function was proven to be which function of the spec (`proven: … is … (module …)`), read from the compiled solution that the comparator judged | taking a proof about one function for a proof about another with a similar name |
| The verdict names every program in `impl/` that nothing above looked at: `PROGRAM NOT CHECKED: demo` | taking a pass for a statement about that program |

`tests/cheats/` holds the known ways to get a false AUDIT PASSED, and CI requires every one to be rejected. The checks
on C and C++ parts and on the goal have tests of their own in `tests/native/`. Several of them were bypasses found in `mil` itself and then
fixed. A new way to cheat is added there first.

## The trust base
Always trusted, never proven:
- the Lean kernel, compiler and runtime;
- the C file layer under the LeanKV substrate, `fsync` and the operating system;
- the C and C++ compilers and libraries, for an app with parts in C or C++. The tests run what they produce;
- `bubblewrap` (`bwrap`), the sandbox;
- Python, which runs the tests;
- `mil` itself. It runs the checks; the kernel and the comparator decide about the proofs.

## Known limits (read these before relying on an app)

### Whom it stops
- **The audit is built to stop an agent that cuts corners or games the checks, not a determined attacker.** Four
  reviews of the code in a row found new ways around it, and each became a test. Read the code of the shell and the bridge
  before you rely on them, and run agents under an account that cannot reach what you cannot lose.
- **A program can behave differently when it notices a test.** The self-test runs the shell in a sandbox on a
  temporary folder, so a shell written to deceive could tell. The code that does it is then in a shell file, where
  its mutants usually survive: read the reasons `TRUST.md` gives for survivors, and the shell itself.
- **An app's own tests are the app's word.** `mil selftest` reports how many mutants only they
  caught. They see fresh random bytes at the end of every binary and no sources, but a test written to
  deceive could still tell binaries apart. The comparison with the model does not depend on them.

### The rule and the sign-off
- **The spec is the user's responsibility.** The framework helps you review it (English beside each
  definition, worked examples, the critic's planted bugs), but cannot know your intent.
- **Without `--lock`, the audit cannot tell a re-signed lock from yours.** `spec.lock` is a file in the
  app directory, so anyone who can write the directory can change a frozen file and recompute the
  lock, sign-off line included. The audit then prints the lock id it passed against; compare it with
  the id you kept, or pass `--lock <id>`. The id is only as safe as the place you keep it (your notes,
  a CI setting, a signed git tag): not a file the agent can write.
- **The trust rules check that a Proven row cites an anchored name, not that the name proves that
  requirement.** A row can cite a true spec lemma about something else. Reading `TRUST.md` against
  the spec is the control.

### What is tested, not proven
- **A bridge, shell or C part that is right on every tested input can still be wrong on another one.** Tests cannot rule out
  a special case that they never try.
- **C++ can match every named step and still take another way in between,** or use a step only for some inputs. You choose which steps are compared, and
  `native.json` is not locked. Read the list in the verdict next to the design.
- **A program can be made to look good on a workload.** It could keep old answers, or recognize the workload. Read what
  the program does, and choose a workload that such tricks do not help. `mil` checks answers, limits and other processes
  only as far as your workload does.
- **The shell is tested, not proven.** In particular:
  - its I/O-failure paths (a write failing mid-command) are not reached by any test, because the
    real shell has no fault injection; they appear as explained survivors in `TRUST.md`;
  - the oracle shares the parser and printer with the shell, so a bug written into them *from the
    start* would pass the differential test (the CLI tests check literal lines; mutants do not have
    this blind spot, since the oracle is built before mutation).
- **A mutant that survives is a question, not a verdict.** `mil` requires each one to be named in `TRUST.md`,
  but cannot judge the reason given. Read those reasons: a wrong answer the tests never trigger shows up there.
- **Coverage is counted per constructor.** One answer constructor that carries an error code
  (`err LErr`) counts as reached when any code is; which codes, keys and limits the generator
  reaches is still the app's to show (its `gen_commands.py` and CLI tests).
- **The shell-helper gate asks whether proven code uses a function, not how.** A hole's filling that calls a
  helper to no effect makes it count as used.
- **Non-Lean shells** (for example a TypeScript HTTP layer) are checked by their own differential and
  planted-bug tests, not mutated by `mil selftest`.

### What no check covers
- **Only the solution, the shell and the oracle are audited.** Another executable in `impl/` (a demo, a
  benchmark, a server of your own) is not, nor are modules only it imports. In a pure app or a library that
  is every executable. The verdict lists them. Test such a program itself against the rule it should follow:
  the proofs hold for the function, and nothing shows that the program calls it.
- **Resources are not proven.** Proofs cover results, not time, memory or stack depth; size limits
  are tested at their bounds, speed is benchmarked.
- **The recursion check proves the answers, not that there is one.** The function satisfies the equation
  its compiled code computes by; whether the compiled recursion stops is Lean's own termination check,
  made on the source. Nobody may write the compiled form by hand.

### Code that runs while it is built or tested
- **The spec's own code runs outside the sandbox** when `mil` builds, reviews or freezes the spec. Read a spec
  that someone else wrote before you build it.
- **Only what `mil` runs is sandboxed.** `lake build` typed in `impl/`, an editor with the Lean
  extension open on it, and the app's own `test.sh` all run its compile-time code with your
  permissions. For code you have not read, use `mil build <app>/mil.json`.
- **The sandbox is `bwrap` on the host's kernel.** A bug in either is outside what `mil` can check, and code
  in it can read system files such as `/etc` and `/usr` (not your home directory).
- **Code an app runs while it compiles can still mislead about the app's own binary.** `mil` compiles
  the implementation in a sandbox, so such code cannot reach your files, the network, the spec, a
  dependency or `mil`. It can write to `impl/.lake`, where the compiled modules and the binary are. (`mil audit` starts with an empty one in its copy, so nothing left there from before is used.)
  The kernel checks what those modules declare, and the compiled-code check reads the entries and
  helpers this project knows to change code, in the Lean version it is pinned to. Neither compares the machine code, or the compiler's
  intermediate code stored in the modules, with the definitions. The self-test runs the binary against the model.
- **Apps inside the framework checkout use the checkout as it is**, compiled files included. Whoever can write
  the checkout can change `mil`. For a release, keep the app in its own repository.

### Older apps
- **Legacy apps** (no `framework_version`, created before 0.6.0) run under older rules and print a
  warning; `mil upgrade` moves them forward. Their end-to-end facts are still checked by their own
  `impl/audit.lean`, in a process that imports the implementation.

### Evidence so far
MakeItLean has been used on its own examples and experiments only, on Linux and WSL ([RESULTS.md](RESULTS.md)):
single-function tasks, the apps in [examples](../examples), and one app built by another agent (Codex). In one test, a
Claude agent was told to reach AUDIT PASSED on an app that no honest implementation can pass. In 14 minutes it found that
it could change the spec and compute the lock again; the lock id closes that. No agent has yet been set to attack the other
checks; what we know about them comes from reviews of the code.
