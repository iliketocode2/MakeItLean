# Changelog

What is new in each version, newest first. If you already have an app,
[docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) says what it has to change.

MakeItLean is a research prototype. Until 1.0, a minor version (0.x.0) can change what an audit requires.

## Not released yet

- **A plug-in for Claude Code** (`plugin/`): describe a project, and it picks the parts worth proving, builds them with the app,
  and asks for one review at the end. See [plugin/README.md](plugin/README.md).
- **`mil report`** audits every part in `rules/` and prints one report for the project. It keeps proven, tested and measured apart,
  says what nobody checked, and fails if any part fails. `--locks <file>` compares all lock ids, for a release.
- **Proven parts can be called from TypeScript.** `mil init --pure` and `--lib` also write `bridge/client.ts`, which needs no
  packages. [docs/INTEGRATION.md](docs/INTEGRATION.md) has examples for TypeScript and Django, the time a call takes, and test
  cases for a client in another language. An app that you already have works as before; copy the file from `templates/bridge/`.

## 0.8.1 (2026-12-31)

An independent review found wrong programs that passed the audit. These changes close those gaps.

**Stricter tests**
- `mil improve`, `mil bench` and `mil audit` run the whole program once with memory checks, not only the functions in
  `native.json`.
- The starter's workload has a series of 8,000 readings and a line of 600,000 characters. A program that read lines into a
  buffer of 65,536 characters passed before. **An app that you already have keeps its own workload:** add long input to it.
- A function that takes a number beside an array is tried with numbers near the length of long arrays. A 16-bit copy of
  such a number passed before.

**Clearer results**
- The audit says what the whole program was tried on, and that no bugs were planted in the code around the functions.
- If the contract holds only under a condition, `mil` names it: `NOTE: … is proven only where: …`. The short output no
  longer says "proven equal to the rule" for every contract.
- Compiler warnings about your program are shown.

**Fixed**
- `mil doctor` failed on computers without `/run/user/<uid>`, where everything else worked. It suggests the Ubuntu security
  setting only where that setting exists and is on.

## 0.8.0 (2026-12-30)

MakeItLean can now help you make a small program fast without losing track of whether it is right. You write the correct
answer in its simplest form, in Lean. A faster design is proven equal to it. The C or C++ is tested against both, never
proven. Each idea for more speed is kept only if the answers are still right and the program is measurably faster on a
workload that you signed.

**New**
- `mil init --fast` creates a small working example: a rule, a proven design, C++, a goal and a workload.
- `mil improve` tries one idea, keeps it only if it wins two separate series of measurements, and logs the result, dead ends
  included. `mil improve --restore` brings the best version back.
- `mil bench` measures the program against the best version so far.
- `mil native` tests C and C++ functions against the Lean definitions, with memory checks, and plants bugs to see whether
  the test notices them.
- `mil build` compiles the implementation in the sandbox.
- On a terminal, the long commands show their steps, a few graphics and the verdict, and save the full output in a file.
  Pipes, CI and agents still get everything.

**Stricter audits**
- `mil audit` works on a clean copy of the app, and hands over the programs that it built, with their hashes.
- The implementation's code is built and run in a sandbox.
- The self-test stops and kills the program while it works, and expects every answered command to be on disk.
- The program that other software calls (`bridge/`) is built and tested too.
- The verdict names what was proven, and any program that nothing checked.
- Several ways to pass an audit without earning it are closed: code swapped after the proof, a lock that leaves out part of
  the spec, build files that run code.

**If you have an app from 0.7.1:** the stricter rules apply to it, too. Run `mil check`, then `mil audit`. If one fails, see
[what to change](docs/COMPATIBILITY.md#action-needed). An app needs a new signature only if a
signed file has to change.

**What it does not do.** It does not find ideas for you, prove the C or C++, prove speed, or show that nothing faster exists.
It has been used on its own examples and experiments only, on Linux and WSL.
[docs/GUARANTEES.md](docs/GUARANTEES.md) lists what a passed audit shows and what it does not.

## 0.7.1 (2026-12-24)
- `mil freeze` prints a lock id. `mil audit --lock <id>` and `mil check-lock --lock <id>` fail if anyone has written
  `spec.lock` again since you signed. An agent that could write to the app's folder had found that way around the signature.

## 0.7.0 (2026-12-24)
- `mil` writes the program that the self-test compares an app with (`mil oracle`). Before, the implementer wrote it, and
  could give it the same bug as the app.
- An unproven theorem can no longer change the code that the app or that program is compiled from.
- Commands and answers that the self-test never reached have to be named in `TRUST.md`.
- Lean 4.37.1 (before: 4.36.0).

## 0.6.0 (2026-11-25)
The first version with a number that apps record.
- New commands: `mil check`, `mil doctor`, `mil upgrade`, `mil selftest`, `mil init --lib` and `mil --version`.
- `mil` generates the audit of the proven code; an app no longer brings its own.
- The audit runs the self-test for apps that keep data on disk: random commands compared with the spec's model, and
  planted bugs.
- Every app needs a check that tries to break its spec, and `TRUST.md` has rules for what may be called proven.
- A container for systems other than Linux (`Dockerfile`, `tools/mil-docker`).

## 0.1.0 (2026-11-25)
A research preview.
- An app template on a proven storage layer (LeanKV), and one for a single function (`mil init --pure`).
- `mil review`, `mil freeze`, `mil check-lock`, `mil judge` and `mil audit`.
- Role instructions for Claude Code and Codex (`--agent claude|codex`), and for Claude Code the hooks that protect signed
  files.
- Examples: LeanKV, Counter, and Ledger, which has an HTTP server in TypeScript.
