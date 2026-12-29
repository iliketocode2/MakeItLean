# Building a program with MakeItLean: a guide for developers

MakeItLean lets an AI coding agent build a program **spec-first in Lean 4**. You say what the program
must do; the agent writes a precise spec; you approve it; then the agent writes the code and proves
it meets that spec, and `mil` checks the proofs independently. Then the agents make it fast, and keep only
changes that are still right and measurably better. You do two things nobody else can: approve the
requirements, and sign off the spec and the goal. This guide is about doing both well.

- **Making it fast, step by step: [OPTIMIZE.md](OPTIMIZE.md).**
- What an audit guarantees and what it does not: [GUARANTEES.md](GUARANTEES.md).
- Calling a proven rule from your application, and checking it in CI: [INTEGRATION.md](INTEGRATION.md).
- The agent's own instructions: [agents/AGENTS.md](../agents/AGENTS.md) (you do not need to read them).

## 1. Install
**Linux or WSL (native):**
```bash
curl -sSfL https://raw.githubusercontent.com/leanprover/elan/master/elan-init.sh | sh -s -- -y --default-toolchain none
sudo apt-get install -y bubblewrap python3 git g++
git clone https://github.com/iliketocode2/MakeItLean.git ~/MakeItLean
cd ~/MakeItLean/cli && lake build
export PATH="$HOME/MakeItLean/cli/.lake/build/bin:$PATH"
mil doctor
```
On Ubuntu 24.04, `mil doctor` may report that bubblewrap cannot create a sandbox. The fix it prints
(`sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0`) changes a system-wide security
setting; if you would rather not, use the container.

**macOS, Windows, or Linux without changing the host: the container.**
```bash
git clone https://github.com/iliketocode2/MakeItLean.git && cd MakeItLean
docker build -t makeitlean .
cd /path/to/your/project
/path/to/MakeItLean/tools/mil-docker mil doctor     # any command; no arguments: a shell
```
Inside the container, `mil`, `lake` and everything the checks need are installed, and your current
directory is at `/work`. Run your agent's commands there too (for example, start the agent inside the
container's shell). The container is tested on Linux with Docker; Docker Desktop on macOS runs the
same Linux image, but has not been tested by us yet.

`mil doctor` checks every requirement and prints the fix for anything missing. Run it first whenever
something behaves oddly.

## 2. Start a program
Pick the template closest to your program:

| Your program | Command | What the spec looks like |
|---|---|---|
| A program that must be fast | `mil init --fast MyProg myprog` | the plain rule, and a goal that says what fast means. The design is proven, the C++ is tested against the rule ([OPTIMIZE.md](OPTIMIZE.md)) |
| A library of related functions | `mil init --lib MyLib mylib` | a simple reference implementation of each function; the code may be faster, but must be proven equal to it |
| One function | `mil init --pure MyFn myfn` | a precondition and a postcondition |
| A command-line program that keeps data on disk and survives crashes | `mil init MyApp myapp` | a model of the state, each command's effect, and how state is stored |

Add `--agent claude` (Claude Code, with hooks that stop agents editing frozen files) or `--agent codex`
(Codex, instructions only). Run `mil init` in your own repository, outside the MakeItLean checkout:
the app then pins the framework's exact commit, which must be pushed (`mil doctor` tells you).

Then start your agent in the new directory and describe what you want, in a paragraph. Other
kinds of program (in-memory services, file-processing tools, servers with several writes per
request) do not have templates yet.

## 3. Your first gate: the requirements (Stage 0)
The agent writes `REQUIREMENTS.md` and stops. It writes no Lean before you approve. Check:
- **Every behaviour you care about has an ID** (R1, R2…) and at least one worked example with exact
  inputs and outputs.
- **Every `[DECIDE]` item is answered.** These are the questions the agent could not settle from your
  description: answer each one explicitly.
- **Limits are stated:** sizes, maximum values, what happens at the limit (refused? capped?).
- **Errors are stated:** which errors exist, their exact text, and which one wins when several apply.
- **Non-goals are listed.** Anything not required is not proven.

Approve only when you would be happy if the program did exactly this and nothing more.

## 4. Your second gate: the spec (Stage 2)
The agent writes the Lean spec, proves its properties, tries to break it (the critic), runs
`mil review`, and shows you `SPEC_REVIEW.md`. You do not need to read Lean fluently: every definition
and theorem carries an English sentence next to it. Check:
- **Coverage:** each requirement in `REQUIREMENTS.md` has a definition, a theorem or a `#guard` example
  that states it. A requirement with nothing in the spec is not guaranteed.
- **The English matches the Lean** for the definitions that matter most (the commands, the errors,
  the limits). The review shows each definition in full, with its numbers, and ends with the frozen files word
  for word: what those say is what you sign, whatever the English says. Ask the agent to explain any line you are unsure of.
- **The worked examples** appear as `#guard` lines with your exact numbers.
- **The critic's planted bugs** (at the end of the review): each is a plausible mistake the spec
  rejects. If a mistake you can imagine is missing, ask for it to be added.
- **Holes and obligations** (the `Contract` section): what the implementation must provide and the
  theorem it must prove. A weak obligation is the most expensive mistake to miss.

When you are satisfied, sign off. The agent (or you) runs `mil freeze mil.json <your name>`: the spec is
now locked, and any change to it needs your sign-off again. `mil freeze` prints a **lock id**: copy it
somewhere the agent cannot write (your notes, a CI setting). The lock is a file in the app directory,
and an agent that can write the directory can change the spec and re-hash the lock; the id you kept
is how the audit tells your lock from a forged one.

## 5. While the agent works
- `mil check mil.json` (about a minute): everything the audit checks except the lock, the paranoid
  checker and the shell self-test. The agent's development loop.
- `mil audit --lock <id> mil.json` (a few minutes): the release check, against the lock id you kept.
  Without `--lock` it still runs, and prints the id it passed against for you to compare. It works on a
  clean copy of the app and leaves the programs it built in `.lake/audited`. Ship those.
- When it prints **AUDIT PASSED**, read `TRUST.md`: each requirement with its status (Proven, Tested
  against the model, Tested, Trusted) and the evidence. See [GUARANTEES.md](GUARANTEES.md).

## 6. Changing your mind, and upgrading
- **A new feature** starts at Stage 0 again: a new version of the requirements, your approval, and if
  the spec changes, a new spec sign-off (the old lock is kept).
- **A new framework version:** `mil upgrade mil.json` shows what would change; `--apply` does it.
  Locked files change, so the spec needs a new sign-off. See [COMPATIBILITY.md](COMPATIBILITY.md).
- **A new Lean version** (maintainers of the framework checkout): `python3 -I tools/bump_toolchain.py
  v4.X.Y` shows every `lean-toolchain` that would change and every file naming the old version;
  `--apply` changes those not frozen, then run `tests/all.sh` and fix what the new Lean breaks. A
  frozen app's `lean-toolchain` is in its `spec.lock`, so moving it (`--frozen-too`) keeps the old
  lock as `spec.lock.v<N>` and needs your new sign-off and a new freeze. Stable releases only.

## 7. When `mil` fails
| `mil` says | What it means | What to do |
|---|---|---|
| `spec.lock MISMATCH` | a frozen file changed after sign-off | restore it from git; a real change needs a new sign-off |
| `spec lock id … differs from the signed-off id` | `spec.lock` was rewritten after sign-off: a frozen file was changed and the lock re-hashed | restore the spec and `spec.lock` from the signed-off commit; a real change needs a new sign-off (and a new lock id) |
| `spec lock: the spec is built from files that mil.json's `lock_files` leaves out` | part of the spec is in a file the sign-off would not cover | add the file to `lock_files`. In a frozen app that changes `mil.json`, so it needs a new sign-off: read the file first |
| `spec lock: … outside …` / `… depends on … by path` | part of the spec is where the review does not show it, or in a package the lock cannot cover | move it into `<App>/Spec/`, or require the package by git at a commit |
| `REJECTED: … sorryAx` / `statement do not match` | a proof is missing, or a theorem was changed | the agent finishes or fixes the proof; it must not change the frozen statement |
| `REJECTED (no error lines: check the environment …)` | the checker's sandbox could not start | `mil doctor`; inside another agent's sandbox, run `mil` outside it |
| `build script check: …` | a `lakefile.lean` holds something other than plain declarations, which could run code, or `srcDir`, which could give a module two sources | keep to `package`, `lean_lib` and `lean_exe` with literal `roots`, `globs`, `root`, `exeName`, `supportInterpreter`, `packagesDir`, `leanOptions`, `version`, `description` or `keywords`; put C code or build logic in a dependency of the spec package |
| `… failed in the implementation's sandbox` | the build failed; the lines above say why. `read-only file system` or `network`: the code tries to do more than compile | fix the code; `mil doctor` if the sandbox itself cannot start |
| `dependency check: …` | the implementation's build setup differs from the spec's | restore `impl/lakefile.lean` (it requires only the spec package) and run `lake update` in `impl/` |
| `Verified-code audit FAILED: implemented_by / extern / partial …` | verified code would run something other than what was proven | remove the construct from verified code |
| `Compiled-code check FAILED: csimp / implemented_by / extern / opaque …` | a module of the implementation uses a feature that can make the program run other code than the code that was proven, even if nothing seems to use it | write the function so that it is proven as it runs; I/O and `partial` loops belong in the shell; C code belongs in a dependency of the spec |
| `recursion: no proof that the compiled code of f is f` | Lean could not show that a recursive function equals its compiled form (the note above it says why) | simplify the recursion, or split the function; drop `@[irreducible]` from a structurally recursive one |
| `opaque/partial: …instBEq….beq` | `deriving Repr, BEq, Hashable` on a type nested in a `List` or `Array` of itself makes `partial` functions | write that instance by hand, or derive it in the shell |
| `Lean's own library: module …` | the module, or one it imports, loads `Lean.Environment` | import the part you need (`Std`, `Lean.Data.Json`); custom elaborators and tactics belong in a dependency that `impl/` does not import |
| `must declare exactly one lean_exe with root …` / `same exeName` | the self-test cannot tell which program is the shell or the oracle | one `lean_exe` for `<App>Impl.Shell` and one for `<App>Impl.Oracle`, each with its own `exeName` |
| `Contract gate FAILED` | the spec's holes or obligations differ from `mil.json` | fix the spec before the freeze |
| `spec critic: … is missing` / `no #guard` | nobody tried to break the spec | the critic adds planted bugs in `<App>/SpecCritic/` |
| `Trust rules FAILED: row …` | `TRUST.md` claims more than its evidence, or uses a status that is not in [GUARANTEES.md](GUARANTEES.md) | cite the theorem that proves it, or lower the status |
| `REQUIREMENTS.md states R7, but no row says what it rests on` | the trust table leaves a requirement out | add the row, with an honest status |
| `NOT SIGNED: …` | the audit passed, but that file is not in `lock_files` | read it yourself, or add it and sign again |
| `Shell-helper gate FAILED: the shell runs […]` | a function in a verified module (such as `Core.lean`) is used by the shell and by no proven code, so nothing checks it | move it to the shell: `Text.lean`, `Shell.lean` or a new file |
| `selftest: FAILED (the shell disagrees with the model)` | the shell's answer differs from the spec's, on the shrunk sequence shown | fix the shell (`Text.lean`, `Shell.lean`). If the sequence says `restarted here`, an answered command was not on disk, or `serve` waits for more input before it answers |
| `AUDIT PASSED … PROGRAM NOT CHECKED: …` | the proofs hold, but no step looked at that program (every program of a pure app or a library) | ship the program in `bridge/` instead and run its test ([INTEGRATION.md](INTEGRATION.md)); an app from before `bridge/` existed can copy it from a new `mil init` |
| `selftest: FAILED (the differential test could not run)` | the generator or the sandbox failed, not the shell | read the error shown; `mil doctor` checks the sandbox |
| `selftest: FAILED (mutation score below the minimum …)` | the tests miss changes to the shell (listed as survivors) | strengthen the tests in `impl/tests/`; never weaken the generator |
| `Surviving mutants not explained in TRUST.md` | a change no test catches is not explained | add the survivor (`Shell.lean:21`) and the reason to `TRUST.md` |
| `Oracle.lean is generated by mil … differs` | the model oracle was edited, or `mil.json`'s type names changed | `mil oracle <app>/mil.json` (never edit the oracle by hand) |
| `Coverage gate FAILED: never reached by the generator: …` | the random test never sends that command, or never sees that answer | extend `impl/tests/gen_commands.py`, or explain in `TRUST.md` why no test can reach it |
| `Unproven-theorem gate FAILED` | a theorem the shell or the oracle is built with, or any definition in `impl/`, rests on `sorry` or another axiom | prove it or remove it (the shell needs no theorems) |
| `selftest: an earlier run was interrupted` | a `.mil-orig` backup is left over | copy it back over the file it names, then rerun |
| `this app is for framework X, but this mil is Y` | your framework checkout is older than the app | update the checkout (`git pull`, rebuild `mil`) |
| `… audits apps for framework … or later. Run mil upgrade` | the app predates what this `mil` supports | `mil upgrade` (then a new sign-off) |
| `not a known legacy audit` | an app from before 0.6.0 | `mil upgrade` |
| `commit … is on no remote branch` | the app pins a framework commit nobody can fetch | push the framework checkout, or set `MIL_GIT_URL` |
