# Versions and compatibility

This page is for people who already have an app and want to use a newer MakeItLean. It says what each version asks of an
app, and how to upgrade. [CHANGELOG.md](../CHANGELOG.md) is the short list of what is new.

MakeItLean is versioned so that an app keeps working when the framework moves on, and so that a
change to what an audit requires is never silent.

**Moving from 0.7.1 to 0.8.0 or 0.8.1?** Read [Action needed](#action-needed). `mil upgrade` is optional: 0.8.0 also audits apps that
say 0.6.0, 0.7.0 or 0.7.1.

## Where versions live
- **The framework:** `VERSION` at the repository root (for example `0.6.0`). `mil --version` prints it
  with the commit.
- **An app:** `framework_version` in its `mil.json`, written by `mil init`. `mil.json` is locked at the
  freeze, so the signed-off spec names the framework version it was approved under. An app outside
  the checkout also pins the framework's exact commit in its `lakefile.lean`; `mil` checks that the
  pinned framework's `VERSION` agrees with `framework_version`.

## What `mil` accepts
Every `mil judge`, `mil check` and `mil audit` compares the app's `framework_version` with its own:

| The app is for… | `mil` does |
|---|---|
| this version, or an older one it still supports | runs |
| a newer framework than this `mil` | refuses: update your framework checkout |
| a version older than the oldest it supports | refuses: run `mil upgrade` |
| no version (created before versioning) | runs with the rules that applied then, and warns |

## The policy
- **Before 1.0, a minor release (0.x.0) may change what an audit requires;** a patch release
  (0.x.y) never does. Every release note lists its audit-contract changes.
- **A fix that closes a way to cheat applies to every app, whatever its version.** An old app that
  relied on the hole fails its audit until it is upgraded. A guarantee that can be bypassed is not
  kept for compatibility.
- **A new requirement on an app's content** (for example, a required spec critic, or rules on
  `TRUST.md`) applies to apps whose `framework_version` is at least the version that introduced it,
  or that were upgraded to it.

## Upgrading an app
```bash
mil upgrade <app>/mil.json            # dry run: prints every change, and what the roles must do
mil upgrade --apply <app>/mil.json
```
`mil upgrade` sets `framework_version`; adds the `mil.json` sections newer versions need (derived
from the app's conventions, printed for review); moves an external app's pinned framework commit;
and keeps an existing `spec.lock` as `spec.lock.v<N>`. It never edits spec, implementation, critic or
trust files: it lists what they need. **Locked files change, so an upgraded app needs a new review
and sign-off** (`mil review`, the approval of the person who signs, `mil freeze`), as for any spec change.

## Release notes

### 0.8.1 (2026-12-31)
No file of an app has to change. Two checks are stricter for every app, because wrong programs passed without them: the
whole program runs once with memory checks, and functions get numbers near the length of long arrays. If one of them fails,
it has found an error in the C or C++: repair it, and use `mil improve --correct`. Consider adding very long input to your
workload, as the starter now does. The workload is a signed file, so that needs a new signature.

### 0.8.0 (2026-12-30)
Most of these changes close ways to pass an audit without earning it. They therefore apply to every app, whatever version
it names. An app keeps its signature unless one of the first three points below makes you change a signed file.

Run `mil check` first, then `mil audit`. If both pass, you are done.

#### Action needed
Each point says which apps it concerns.

**Changes to signed files.** An app that needs one of these needs a new review and sign-off.
- **The lock must cover the whole spec.** `mil` refuses a spec built from a file that `lock_files` leaves out, from
  a module outside `<App>.Spec`, or from a package required by path. Adding the file changes `mil.json`.
- **The spec's `lakefile.lean` follows the same rules as the one in `impl/`**, listed next.
- **`impl_dir` in `mil.json` is a plain folder name** beside `mil.json`.

**Changes in `impl/`, for any app that uses these**
- **The implementation's lakefile only declares** (`package`, `lean_lib`, `lean_exe` with literal
  fields; no `srcDir`). C code or build logic moves to a dependency of the spec package.
- **`packagesDir` is the shared `.lake/packages`** (`"../.lake/packages"` in `impl/`) or absent, and only the framework's own
  packages may be required by path.
- **No code-swapping features in `impl/`**: `@[csimp]`, `@[implemented_by]` and `@[export]` nowhere;
  `@[extern]`, `@[init]`, `unsafe`, `partial` and `opaque` only in the shell (the first two not in modules
  the oracle uses). Before, only code that verified functions visibly used was checked, and several variants passed.
- **No `import Lean` in `impl/`**, directly or through a dependency (`Std` and `Lean.Data.Json` are fine).
- **Two honest patterns are refused outside the shell**: `deriving Repr, BEq, Hashable` on a type nested in a
  `List` of itself, and `@[irreducible]` on a structurally recursive function ([GUIDE.md](GUIDE.md) has the ways round).
- **An implementation may not define `ToJson` or `FromJson` for the library's own types**, such as `Int`.
- **Every definition in `impl/`, not only every theorem, must be free of `sorry` and extra axioms**, and verified code may
  not import the shell through a helper either.
- **`impl/lean-toolchain` must name the same Lean as the spec's.**
- **`impl/` has no module named `Init`, `Std`, `Lean` or `Lake`.**
  Module names written with `«…»` are refused where `mil` has to find the file.

**Apps that keep data on disk (with a shell)**
- **The self-test stops and kills `serve`** twice in each command sequence and starts it again on the same
  directory. `serve` must answer and flush each line before it reads the next, and an answered command must be on disk.
- **The self-test changes every file the shell is built from**, not only `Shell.lean` and `Text.lean` (the
  modules the audit verifies excepted). An app with more shell files may have new survivors to explain in `TRUST.md`.
- **A survivor's note names the exact file and line.** A note about `Shell.lean:580` no longer explains `Shell.lean:58`.
- **The app's own tests run in the sandbox.** `tests/*_test.sh` see `tests/` and the two programs, not the sources, and have
  no network. The generator runs there too, and has to return non-empty lists of one-line strings.
- **The shell may not use unproven code from a verified module** (such as `Core.lean`). Move it to a shell file.
- **The shell has to compile to the same program without its comments.** Avoid comment marks inside strings, and
  `#guard_msgs`.
- **One executable per root**: `mil` reads which programs are the shell and the oracle from the
  declarations, so a comment, another source folder or a shared `exeName` cannot substitute one.

**Apps with a bridge**
- **The bridge protocol**: a reply repeats the request's `id`, and unknown fields are refused. `Main.lean` calls
  functions by the spec's names. An app made from the earlier template copies the new `bridge/` files.
- **`bridge/lakefile.lean` must be the one that `mil init` writes.** `bridge/lake-manifest.json` is not read.

**`TRUST.md`, for every app**
- A status starts with Proven, Tested, Measured, Checked at build time or Trusted, and every requirement
  stated in `REQUIREMENTS.md` has a row.

**Before the next signature**
- **`mil freeze` refuses a spec that differs from the one `SPEC_REVIEW.md` shows.** Run `mil review` again after any
  change to a locked file. A page from an earlier `mil` has to be made again.
- **Sign more files.** The verdict says `NOT SIGNED` for `bridge/Check.lean`, `bridge/cases.py` and `REQUIREMENTS.md` if they
  are not in `lock_files`. The templates now list them. An app that is already frozen still passes; adding them needs a
  new sign-off.

**Scripts and CI**
- **Take the programs from `.lake/audited`**, not from an older build in `impl/.lake`: `mil audit` now works on a clean copy
  and leaves the app's own folders alone.
- **The text of the output changed.** There are new lines (`proven: …`), and the verdict can go on after `AUDIT PASSED`. Use
  the exit code; it means what it did before.
- If you start using `mil improve`, add `.mil/` to the `.gitignore` of an older app. Versions are stored there.

#### Behavior that changed
- **`mil audit` works on a clean copy.** It reads the locked files, `SpecCritic/`, `impl/`, `native/`, `bridge/` and the `.md`
  files beside `mil.json`; links are refused. Dependencies are fetched
  again at the locked commits: the framework from `mil`'s own checkout when that has the commit, anything else from
  the network.
- **The audit builds and tests `bridge/`** when there is one, with `mil`'s own test.
- **The verdict names programs nobody checked** (`PROGRAM NOT CHECKED: …`): any executable of a pure app or library,
  and any besides the shell and the oracle.
- **Builds, the proof check, the audit and the self-test run the implementation's code in a sandbox** (`bwrap`).
- **On a terminal, `mil check`, `judge`, `audit` and `doctor` show a short output**: the steps, graphics and the verdict. The
  full output is saved in `.lake/mil/`. Pipes, CI and agents get the full output, as before.
  `mil --verbose <command>` or `MIL_OUTPUT=full` gives it on a terminal too. `NO_COLOR` is respected.
- **`mil init` accepts only letters and digits in an app's name**, and refuses words of the Lean language, such as `End`.
- A dependency may use `lakefile.toml`.

#### New
Apps that do not use these need nothing.
- **Fast programs** ([OPTIMIZE.md](OPTIMIZE.md)): parts in C and C++ (`native/`, `mil native`), a signed goal (`goal.json`), `mil bench` and `mil
  improve`. They need g++.
- **`mil init --fast`**, a small working example of a fast program.
- **`mil build`** compiles the implementation in the sandbox.

If you used these parts from a commit before the release, note:
- **`mil check` and `mil freeze` try the goal**: `goal.json` has to name a rule that exists, with the right types. They warn
  about a workload that repeats its questions.
- **A workload can read its `<inputs>` only once**, like the answers, and has to do so before it starts the program.
- **A condition (`when`) in `native.json` must be a definition of the frozen spec.**
- A C++ part can name the proven design (`design`) and its steps (`step_of`) in `native/native.json`. Apps without
  these fields are tested as before, and if the contract has a hole, the verdict says `not tied to a design`.
- `mil native` also plants bugs that reverse a comparison, or swap `min` and `max`. Scores can change a little.
- The example's workload (`examples/feed/goal/workload.py`) refuses a server that leaves a process that has ended.

### 0.7.1 (Phase 6 W2)
One bypass closed, found by the W2 red team (`relock-weakened-obligation`):
- **Lock id.** `mil freeze` prints the lock id (the sha256 of `spec.lock`); `mil audit --lock <id>`
  and `mil check-lock --lock <id>` fail unless `spec.lock` is the one with that id. Before, an
  agent that could write the app directory weakened a frozen obligation, re-hashed `spec.lock`,
  kept its sign-off line, and the audit passed. Without `--lock` the audit runs as before and
  prints the lock id it passed against. No app changes, so no new sign-off. The id of an app
  frozen earlier is `sha256sum spec.lock` on the signed-off commit.

### 0.7.0 (Phase 6, review of 2026-12-21)
Three bypasses closed, each reproduced first and now in `tests/cheats/`:
- **The model oracle is generated by `mil`** (every app with `audit.substrate`, whatever its
  version: it closes a bypass). `impl/<App>Impl/Oracle.lean` must be exactly what `mil oracle`
  writes: the frozen spec's `cstep` from `dec []`, with only `Text.lean`'s `parseCmd`, `words` and
  `render : Answer → String` from the app. Before, the implementation wrote the oracle, so an
  oracle written to agree with a broken shell passed the self-test (`oracle-mirrors-shell`).
  A 0.6.0 app runs `mil oracle` once; no locked file changes, so no new sign-off.
- **No unproven theorem in what the shell and the oracle are compiled with** (every app with a
  shell). An unproven `@[csimp]` lemma in `Text.lean` swapped the compiled code of the spec's
  `cstep` in both the shell and the oracle, which then agreed (`csimp-in-text`).
- **Coverage** (apps at 0.7.0 or later): every command and answer constructor of the model that
  the generator never reached is named in `TRUST.md` with the reason. A generator that never sent
  a command passed before (`generator-skips-command`).
- New: `mil oracle`. `mil upgrade` lists the 0.7.0 work for the roles.
- The framework moved from Lean 4.36.0 to Lean 4.37.1.

### 0.6.0 (Phase 6)
The first versioned release. Audit-contract changes, all of which apply to apps that declare 0.6.0:
- `mil` generates the verified-code audit from `mil.json`'s `audit` section; an app's own
  `impl/audit.lean` is no longer read (legacy apps: only if its hash is in `lean/legacy_audits.json`).
- The spec's `lake-manifest.json` is in the lock; the implementation must build against exactly the
  spec's dependencies (applies to every app: it closes a bypass).
- `mil selftest` is part of the audit for apps with a shell; `mil.json` may set its `selftest`
  section.
- A spec critic (`<App>/SpecCritic/`, at least one `#guard`) is required (every app).
- `TRUST.md` rules: Proven rows cite an anchored name; "Tested against the model" rows cite
  `selftest`; every surviving mutant is explained.
- New: `mil init --lib`, `mil check`, `mil doctor`, `mil upgrade`, `mil --version`.

## Making a release (maintainers)
1. Update `VERSION`, this file's release notes (every audit-contract change) and [CHANGELOG.md](../CHANGELOG.md).
   Set the same version in the `mil.json` of the unsigned examples (`examples/counter`, `examples/feed`): a test compares them.
2. If old apps no longer meet the contract, raise `minSupported` in `cli/Mil/Config.lean`.
3. `tests/all.sh` green.
4. Commit, tag `v<version>`, push the tag.
